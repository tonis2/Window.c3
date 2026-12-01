<*
 Linux file drag-and-drop: shared text/uri-list parser, Wayland (wl_data_device),
 and X11 (XDND v5).
*>
module c3w::linux @feat(LINUX);
import std::net::url;

<*
 Extract local file paths from an RFC 2483 text/uri-list payload, one per line.

 Only `file://` URIs with an empty or `localhost` authority are kept.

 @param [in] list : "Raw text/uri-list bytes (CRLF or LF)"
 @param [&inout] out : "Receives percent-decoded local paths, newline-terminated"
*>
fn void uri_list_paths(String list, DString* out) => @pool()
{
	foreach (raw_line : list.tsplit("\n"))
	{
		String line = raw_line.trim_right(" \r");
		if (line.len < 8 || line[0] == '#' || !line.starts_with("file://")) continue;

		String rest = line[7..];
		sz slash = rest.index_of_char('/') ?? -1;
		if (slash < 0) continue;

		String host = rest[:slash];
		if (host.len > 0 && host != "localhost") continue;

		String raw_path = rest[slash..];
		String decoded = url::tdecode(raw_path, PATH) ?? raw_path;
		out.append(decoded);
		out.append_char('\n');
	}
}

// ============================================================================
// Wayland drag-and-drop (wl_data_device text/uri-list)
// ============================================================================
module c3w::wayland @feat(LINUX);
import c3w::linux;

const ZString MIME_URI_LIST @local = "text/uri-list";
const uint DND_ACTION_COPY @local  = 1;

fn String WaylandWindow.take_drops(&self, Allocator allocator) @dynamic
{
	String view = self.drops.str_view();
	if (view.len == 0) return {};
	String copy = view.copy(allocator);
	self.drops.clear();
	return copy;
}

fn void WaylandWindow.drop_enter(&self, uint serial)
{
	ClipOffer* offer = self.dnd_offer;
	if (!offer) return;
	uint version = wl.wl_proxy_get_version(offer.proxy);
	(void)wl_call(offer.proxy, DataOfferOp.ACCEPT, null, serial, offer.uri_list ? (char*)MIME_URI_LIST : null);
	if (version >= 3)
	{
		uint action = offer.uri_list ? DND_ACTION_COPY : 0;
		(void)wl_call(offer.proxy, DataOfferOp.SET_ACTIONS, null, action, action);
	}
	wl.wl_display_flush(self.display);
}

fn void WaylandWindow.drop_receive(&self, ClipOffer* offer)
{
	if (!offer || !offer.uri_list) return;
	@pool()
	{
		DString list = dstring::temp();
		self.read_offer(offer.proxy, MIME_URI_LIST, &list);
		linux::uri_list_paths(list.str_view(), &self.drops);
	};

	if (wl.wl_proxy_get_version(offer.proxy) >= 3)
	{
		(void)wl_call(offer.proxy, DataOfferOp.FINISH);
	}
	wl.wl_display_flush(self.display);
}

// ============================================================================
// X11 drag-and-drop (XDND v5)
// ============================================================================
module c3w::x11 @feat(LINUX);
import c3w::linux;

fn String X11Window.take_drops(&self, Allocator allocator) @dynamic
{
	String view = self.drops.str_view();
	if (view.len == 0) return {};
	String copy = view.copy(allocator);
	self.drops.clear();
	return copy;
}

<* Advertise XDND v5 support on the X11 window and intern its protocol atoms. *>
fn void X11Window.drop_init(&self)
{
	if (!self.connection) return;

	self.atom_xdnd_aware       = intern_atom(self.connection, "XdndAware");
	self.atom_xdnd_enter       = intern_atom(self.connection, "XdndEnter");
	self.atom_xdnd_position    = intern_atom(self.connection, "XdndPosition");
	self.atom_xdnd_status      = intern_atom(self.connection, "XdndStatus");
	self.atom_xdnd_leave       = intern_atom(self.connection, "XdndLeave");
	self.atom_xdnd_drop        = intern_atom(self.connection, "XdndDrop");
	self.atom_xdnd_finished    = intern_atom(self.connection, "XdndFinished");
	self.atom_xdnd_selection   = intern_atom(self.connection, "XdndSelection");
	self.atom_xdnd_type_list   = intern_atom(self.connection, "XdndTypeList");
	self.atom_xdnd_action_copy = intern_atom(self.connection, "XdndActionCopy");
	self.atom_uri_list         = intern_atom(self.connection, "text/uri-list");
	self.atom_xdnd_property    = intern_atom(self.connection, "_C3W_DND_DROP");
	if (self.atom_xdnd_aware == 0) return;

	uint version = 5;
	xcb.xcb_change_property(
		self.connection, XcbPropMode.REPLACE, self.window,
		self.atom_xdnd_aware, XcbAtomId.ATOM, 32, 1, &version
	);
	xcb.xcb_flush(self.connection);
}

fn bool X11Window.source_offers_uri(&self, XcbWindow source)
{
	if (source == 0 || self.atom_xdnd_type_list == 0) return false;
	void* reply = xcb.xcb_get_property_reply(
		self.connection,
		xcb.xcb_get_property(self.connection, 0, source, self.atom_xdnd_type_list, XcbAtomId.ATOM, 0, 1024),
		null
	);
	if (!reply) return false;
	defer free(reply);

	CInt bytes = xcb.xcb_get_property_value_length(reply);
	if (bytes < 4) return false;
	XcbAtom* atoms = (XcbAtom*)xcb.xcb_get_property_value(reply);
	if (!atoms) return false;

	sz count = (sz)bytes / 4;
	for (sz i = 0; i < count; i++)
	{
		if (atoms[i] == self.atom_uri_list) return true;
	}
	return false;
}

fn void X11Window.send_xdnd_finished(&self, bool accepted)
{
	XcbWindow source = self.xdnd_source;
	self.xdnd_source = 0;
	self.xdnd_has_uri = false;
	if (source == 0 || self.atom_xdnd_finished == 0) return;

	ClientMessageEvent finished = {
		.response_type = XcbEventType.CLIENT_MESSAGE,
		.format = 32,
		.window = source,
		.type = self.atom_xdnd_finished,
		.data32 = {
			(uint)self.window,
			accepted ? 1 : 0,
			accepted ? (uint)self.atom_xdnd_action_copy : 0,
			0,
			0,
		},
	};
	xcb.xcb_send_event(self.connection, 0, source, 0, &finished);
	xcb.xcb_flush(self.connection);
}

<* Handle XDND ClientMessages (Enter, Position, Leave, Drop). *>
fn void X11Window.handle_drop_client_message(&self, ClientMessageEvent* msg)
{
	if (self.atom_xdnd_aware == 0 || msg.type == 0) return;

	if (msg.type == self.atom_xdnd_enter)
	{
		self.xdnd_source = (XcbWindow)msg.data32[0];
		self.xdnd_version = (msg.data32[1] >> 24) & 0xFF;
		self.xdnd_has_uri = false;
		if (self.atom_uri_list == 0) return;

		if ((msg.data32[1] & 1) != 0)
		{
			self.xdnd_has_uri = self.source_offers_uri(self.xdnd_source);
		}
		else
		{
			uint target = (uint)self.atom_uri_list;
			self.xdnd_has_uri = msg.data32[2] == target
				|| msg.data32[3] == target
				|| msg.data32[4] == target;
		}
		return;
	}

	if (msg.type == self.atom_xdnd_position)
	{
		if (msg.data32[0] != 0) self.xdnd_source = (XcbWindow)msg.data32[0];
		if (self.xdnd_source == 0) return;

		ClientMessageEvent status = {
			.response_type = XcbEventType.CLIENT_MESSAGE,
			.format = 32,
			.window = self.xdnd_source,
			.type = self.atom_xdnd_status,
			.data32 = {
				(uint)self.window,
				self.xdnd_has_uri ? 1 : 0,
				0,
				0,
				self.xdnd_has_uri ? (uint)self.atom_xdnd_action_copy : 0,
			},
		};
		xcb.xcb_send_event(self.connection, 0, self.xdnd_source, 0, &status);
		xcb.xcb_flush(self.connection);
		return;
	}

	if (msg.type == self.atom_xdnd_leave)
	{
		self.xdnd_source = 0;
		self.xdnd_has_uri = false;
		return;
	}

	if (msg.type == self.atom_xdnd_drop)
	{
		if (msg.data32[0] != 0) self.xdnd_source = (XcbWindow)msg.data32[0];
		if (!self.xdnd_has_uri)
		{
			self.send_xdnd_finished(false);
			return;
		}
		uint time = self.xdnd_version >= 1 ? msg.data32[2] : 0;
		xcb.xcb_convert_selection(
			self.connection, self.window, self.atom_xdnd_selection,
			self.atom_uri_list, self.atom_xdnd_property, time
		);
		xcb.xcb_flush(self.connection);
	}
}

<* Read the converted XdndSelection property and finish the drop handshake. *>
fn void X11Window.handle_drop_selection(&self, GenericEvent* event)
{
	SelectionNotifyEvent* notify = (SelectionNotifyEvent*)event;
	if (self.atom_xdnd_selection == 0 || notify.selection != self.atom_xdnd_selection) return;

	bool accepted = false;
	if (notify.property != 0)
	{
		void* reply = xcb.xcb_get_property_reply(
			self.connection,
			xcb.xcb_get_property(self.connection, 1, self.window, notify.property, 0, 0, 1 << 24),
			null
		);
		if (reply)
		{
			defer free(reply);
			CInt len = xcb.xcb_get_property_value_length(reply);
			char* value = (char*)xcb.xcb_get_property_value(reply);
			if (len > 0 && value)
			{
				linux::uri_list_paths((String)value[:(sz)len], &self.drops);
				accepted = true;
			}
		}
	}
	self.send_xdnd_finished(accepted);
}
