module c3w @feat(LINUX);

<*
 Files dropped on the window, from a file manager or a browser's download bar.

 `take_drops` answers with the local paths dropped since it was last asked, one
 per line, and forgets them: a drop is an event, and one that nobody took by the
 next ask is still waiting rather than lost. Only `file://` URIs are kept; a
 dragged link or a remote file has no path to give.

 While a drag is over the window the cursor follows it (`getMousePos`), so what
 is under the cursor when the paths arrive is where they were dropped.

 **Wayland**: `wl_data_device`, the same device the clipboard reads through. The
 drag's offer is accepted as `text/uri-list` with the copy action; without an
 action the compositor treats the drop as refused and never sends it.

 **X11**: XDND v5 via `XdndAware` and `XdndSelection`. `XdndEnter` checks for
 `text/uri-list` (inline or in `XdndTypeList`), `XdndPosition` replies with
 `XdndStatus` accepting copy, and `XdndDrop` converts `XdndSelection` into a
 property whose `SelectionNotify` feeds `uri_list_paths` and sends `XdndFinished`.
*>
fn String Window.take_drops(&self, Allocator alloc)
{
	switch (self.src.backend)
	{
		case WAYLAND:
			WaylandWindow* wl = (WaylandWindow*)self.src.backend_data;
			String paths = wl.drops.str_view().copy(alloc);
			wl.drops.clear();
			return paths;
		case X11:
			X11Window* x11 = (X11Window*)self.src.backend_data;
			String paths = x11.drops.str_view().copy(alloc);
			x11.drops.clear();
			return paths;
		default:
			return "".copy(alloc);
	}
}

const ZString MIME_URI_LIST = "text/uri-list";
const uint DND_ACTION_COPY = 1;

<*
 Say whether the drag that just entered can be dropped here: yes for a list of
 files, no for anything else.
*>
fn void wayland_drop_enter(WaylandWindow* self, uint serial)
{
	ClipOffer* offer = self.dnd_offer;
	if (offer == null) return;
	uint version = proxy_get_version(offer.proxy);
	// wl_data_offer.accept(serial, mime), opcode 0: a null type refuses.
	proxy_marshal_flags(offer.proxy, 0, null, version, 0, serial, offer.uri_list ? (char*)MIME_URI_LIST : null);
	if (version >= 3)
	{
		// wl_data_offer.set_actions(actions, preferred), opcode 4.
		uint action = offer.uri_list ? DND_ACTION_COPY : 0;
		proxy_marshal_flags(offer.proxy, 4, null, version, 0, action, action);
	}
	display_flush(self.display);
}

<*
 Read the dropped list and keep its local paths. Waits for the source to write
 it, up to about a second, the same as a paste.
*>
fn void wayland_drop_receive(WaylandWindow* self, ClipOffer* offer)
{
	if (offer == null || !offer.uri_list) return;
	int[2] fds = { -1, -1 };
	if (pipe2(&fds[0], O_CLOEXEC) != 0) return;
	uint version = proxy_get_version(offer.proxy);
	// wl_data_offer.receive(mime, fd), opcode 1.
	proxy_marshal_flags(offer.proxy, 1, null, version, 0, (char*)MIME_URI_LIST, fds[1]);
	display_flush(self.display);
	close_fd(fds[1]);

	@pool()
	{
		DString list = dstring::new(tmem);
		char[4096] chunk;
		for (int waited = 0; waited < CLIPBOARD_WAIT_POLLS;)
		{
			PollFd[1] watch = { { .fd = fds[0], .events = POLLIN, .revents = 0 } };
			if (poll(&watch[0], 1, 50) <= 0)
			{
				waited++;
				continue;
			}
			sz got = read_fd(fds[0], &chunk[0], chunk.len);
			if (got <= 0) break;
			list.append(chunk[:got]);
		}
		close_fd(fds[0]);
		uri_list_paths(list.str_view(), &self.drops);
	};

	// wl_data_offer.finish, opcode 3: the drop is done with, so the source
	// may let go of its data.
	if (version >= 3) proxy_marshal_flags(offer.proxy, 3, null, version, 0);
	display_flush(self.display);
}

<*
 The local paths in a `text/uri-list`, appended to `out` a line each. Lines are
 CRLF by the RFC and LF by some senders; `#` lines are comments.
*>
fn void uri_list_paths(String list, DString* out)
{
	usz at = 0;
	while (at < list.len)
	{
		usz end = at;
		while (end < list.len && list[end] != '\n') end++;
		String line = list[at:end - at];
		at = end + 1;
		while (line.len > 0 && (line[^1] == '\r' || line[^1] == ' ')) line = line[:line.len - 1];
		if (line.len < 8 || line[0] == '#') continue;
		if (line[:7] != "file://") continue;
		// file://host/path: the host is empty or localhost, and the path is
		// what follows it.
		String rest = line[7..];
		usz slash = 0;
		while (slash < rest.len && rest[slash] != '/') slash++;
		if (slash == rest.len) continue;
		percent_decode(rest[slash..], out);
		out.append_char('\n');
	}
}

fn void percent_decode(String text, DString* out) @private
{
	for (usz i = 0; i < text.len; i++)
	{
		char c = text[i];
		if (c == '%' && i + 2 < text.len)
		{
			int hi = hex_value(text[i + 1]);
			int lo = hex_value(text[i + 2]);
			if (hi >= 0 && lo >= 0)
			{
				out.append_char((char)(hi * 16 + lo));
				i += 2;
				continue;
			}
		}
		out.append_char(c);
	}
}

fn int hex_value(char c) @private
{
	if (c >= '0' && c <= '9') return c - '0';
	if (c >= 'a' && c <= 'f') return c - 'a' + 10;
	if (c >= 'A' && c <= 'F') return c - 'A' + 10;
	return -1;
}

// --- X11 (XDND v5) -----------------------------------------------------------

<* Advertise XDND v5 support on the X11 window and intern its protocol atoms. *>
fn void x11_drop_init(X11Window* self)
{
	self.atom_xdnd_aware = x11_intern_atom(self.connection, "XdndAware");
	self.atom_xdnd_enter = x11_intern_atom(self.connection, "XdndEnter");
	self.atom_xdnd_position = x11_intern_atom(self.connection, "XdndPosition");
	self.atom_xdnd_status = x11_intern_atom(self.connection, "XdndStatus");
	self.atom_xdnd_leave = x11_intern_atom(self.connection, "XdndLeave");
	self.atom_xdnd_drop = x11_intern_atom(self.connection, "XdndDrop");
	self.atom_xdnd_finished = x11_intern_atom(self.connection, "XdndFinished");
	self.atom_xdnd_selection = x11_intern_atom(self.connection, "XdndSelection");
	self.atom_xdnd_type_list = x11_intern_atom(self.connection, "XdndTypeList");
	self.atom_xdnd_action_copy = x11_intern_atom(self.connection, "XdndActionCopy");
	self.atom_uri_list = x11_intern_atom(self.connection, "text/uri-list");
	self.atom_xdnd_property = x11_intern_atom(self.connection, "_C3W_DND_DROP");
	if (self.atom_xdnd_aware == 0) return;

	uint version = 5;
	xcbChangeProperty(
		self.connection,
		XcbProp.PROP_MODE_REPLACE,
		self.window,
		self.atom_xdnd_aware,
		X_ATOM_ATOM,
		32,
		1,
		(char*)&version
	);
	xcbFlush(self.connection);
}

fn bool x11_source_offers_uri(X11Window* self, uint source) @local
{
	if (source == 0 || self.atom_xdnd_type_list == 0 || !x11_clipboard_load(self)) return false;
	void* reply = xcbGetPropertyReply(
		self.connection,
		xcbGetProperty(self.connection, 0, source, self.atom_xdnd_type_list, X_ATOM_ATOM, 0, 1024),
		null
	);
	if (reply == null) return false;
	defer free(reply);
	int bytes = xcbGetPropertyValueLength(reply);
	if (bytes < 4) return false;
	uint* atoms = (uint*)xcbGetPropertyValue(reply);
	if (atoms == null) return false;
	int count = bytes / 4;
	for (int i = 0; i < count; i++)
	{
		if (atoms[i] == self.atom_uri_list) return true;
	}
	return false;
}

fn void x11_send_xdnd_finished(X11Window* self, bool accepted) @local
{
	uint source = self.xdnd_source;
	self.xdnd_source = 0;
	self.xdnd_has_uri = false;
	if (source == 0 || self.atom_xdnd_finished == 0 || !x11_clipboard_load(self)) return;
	WmStateEvent finished = {
		.response_type = 33,
		.format = 32,
		.window = source,
		.type = self.atom_xdnd_finished,
		.data0 = (uint)(uptr)self.window,
		.data1 = accepted ? 1 : 0,
		.data2 = accepted ? self.atom_xdnd_action_copy : 0,
	};
	xcbSendEventRaw(self.connection, 0, source, 0, &finished);
	xcbFlush(self.connection);
}

<* Handle XDND ClientMessages (Enter, Position, Leave, Drop). *>
fn void x11_drop_client_message(X11Window* self, WmStateEvent* msg)
{
	if (self.atom_xdnd_aware == 0 || msg.type == 0) return;

	if (msg.type == self.atom_xdnd_enter)
	{
		self.xdnd_source = msg.data0;
		self.xdnd_version = (msg.data1 >> 24) & 0xFF;
		self.xdnd_has_uri = false;
		if (self.atom_uri_list == 0) return;
		if ((msg.data1 & 1) != 0)
		{
			self.xdnd_has_uri = x11_source_offers_uri(self, self.xdnd_source);
		}
		else
		{
			self.xdnd_has_uri = msg.data2 == self.atom_uri_list
				|| msg.data3 == self.atom_uri_list
				|| msg.data4 == self.atom_uri_list;
		}
		return;
	}

	if (msg.type == self.atom_xdnd_position)
	{
		if (!x11_clipboard_load(self)) return;
		if (msg.data0 != 0) self.xdnd_source = msg.data0;
		if (self.xdnd_source == 0) return;
		WmStateEvent status = {
			.response_type = 33,
			.format = 32,
			.window = self.xdnd_source,
			.type = self.atom_xdnd_status,
			.data0 = (uint)(uptr)self.window,
			.data1 = self.xdnd_has_uri ? 1 : 0,
			.data2 = 0,
			.data3 = 0,
			.data4 = self.xdnd_has_uri ? self.atom_xdnd_action_copy : 0,
		};
		xcbSendEventRaw(self.connection, 0, self.xdnd_source, 0, &status);
		xcbFlush(self.connection);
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
		if (msg.data0 != 0) self.xdnd_source = msg.data0;
		if (!self.xdnd_has_uri || !x11_clipboard_load(self))
		{
			x11_send_xdnd_finished(self, false);
			return;
		}
		uint time = self.xdnd_version >= 1 ? msg.data2 : 0;
		xcbConvertSelection(
			self.connection,
			(uint)(uptr)self.window,
			self.atom_xdnd_selection,
			self.atom_uri_list,
			self.atom_xdnd_property,
			time
		);
		xcbFlush(self.connection);
	}
}

<* Read the converted XdndSelection property and finish the drop handshake. *>
fn void x11_drop_selection(X11Window* self, KeyPressEvent* event)
{
	SelectionNotifyEvent* notify = (SelectionNotifyEvent*)event;
	if (self.atom_xdnd_selection == 0 || notify.selection != self.atom_xdnd_selection) return;
	bool accepted = false;
	if (notify.property != 0 && x11_clipboard_load(self))
	{
		void* reply = xcbGetPropertyReply(
			self.connection,
			xcbGetProperty(self.connection, 1, (uint)(uptr)self.window, notify.property, 0, 0, 1 << 24),
			null
		);
		if (reply != null)
		{
			int len = xcbGetPropertyValueLength(reply);
			char* value = (char*)xcbGetPropertyValue(reply);
			if (len > 0 && value != null)
			{
				uri_list_paths((String)value[:len], &self.drops);
				accepted = true;
			}
			free(reply);
		}
	}
	x11_send_xdnd_finished(self, accepted);
}
