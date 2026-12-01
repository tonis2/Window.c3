<*
 Wayland clipboard (wl_data_device) and shared offer-pipe reader.
*>
module c3w::wayland @feat(LINUX);
import c3w, c3w::linux, libc;

const int CLIPBOARD_WAIT_POLLS = 20; // 20 x 50 ms = ~1 second timeout

constset DataDeviceMgrOp : inline uint { CREATE_DATA_SOURCE = 0, GET_DATA_DEVICE = 1 }
constset DataDeviceOp : inline uint    { SET_SELECTION = 1, RELEASE = 2 }
constset DataOfferOp : inline uint     { ACCEPT = 0, RECEIVE = 1, DESTROY = 2, FINISH = 3, SET_ACTIONS = 4 }
constset DataSourceOp : inline uint    { OFFER = 0, DESTROY = 1 }

const ZString MIME_UTF8 @local = "text/plain;charset=utf-8";
const ZString[5] MIME_OFFERED @local = {
	"text/plain;charset=utf-8", "text/plain", "UTF8_STRING", "TEXT", "STRING",
};

<* MIME capabilities advertised by one wl_data_offer. Owned by WaylandWindow.offers. *>
struct ClipOffer
{
	Proxy proxy;
	bool utf8;
	bool plain;
	bool uri_list;
}

struct DataDeviceListener @local
{
	void* data_offer;
	void* enter;
	void* leave;
	void* motion;
	void* drop;
	void* selection;
}

struct DataOfferListener @local
{
	void* offer;
	void* source_actions;
	void* action;
}

struct DataSourceListener @local
{
	void* target;
	void* send;
	void* cancelled;
	void* dnd_drop_performed;
	void* dnd_finished;
	void* action;
}

DataDeviceListener data_device_listener @local = { &on_dd_offer, &on_dd_enter, &on_dd_leave, &on_dd_motion, &on_dd_drop, &on_dd_selection };
DataOfferListener data_offer_listener @local   = { &on_offer_mime, &noop_callback, &noop_callback };
DataSourceListener data_source_listener @local = { &noop_callback, &on_source_send, &on_source_cancelled, &noop_callback, &noop_callback, &noop_callback };

fn void WaylandWindow.free_offer(&self, ClipOffer* offer)
{
	if (!offer) return;
	if (self.selection_offer == offer) self.selection_offer = null;
	if (self.dnd_offer == offer) self.dnd_offer = null;
	self.offers.remove_item(offer);
	wl_destroy(&offer.proxy, DataOfferOp.DESTROY);
	mem::free(offer);
}

fn void on_dd_offer(WaylandWindow* self, Proxy device, Proxy offer) @local
{
	ClipOffer* state = mem::new(ClipOffer);
	*state = { .proxy = offer };
	self.offers.push(state);
	wl.wl_proxy_add_listener(offer, &data_offer_listener, state);
}

fn void on_offer_mime(ClipOffer* state, Proxy offer, ZString mime) @local
{
	String name = mime.str_view();
	if (name == "text/plain;charset=utf-8" || name == "UTF8_STRING") state.utf8 = true;
	if (name == "text/plain" || name == "TEXT" || name == "STRING") state.plain = true;
	if (name == "text/uri-list") state.uri_list = true;
}

fn void on_dd_enter(WaylandWindow* self, Proxy device, uint serial, Surface surface, CInt x, CInt y, Proxy offer) @local
{
	self.free_offer(self.dnd_offer);
	self.dnd_offer = offer ? (ClipOffer*)wl.wl_proxy_get_user_data(offer) : null;
	self.mouse_pos = { (float)fixed_to_double(x), (float)fixed_to_double(y) };
	self.drop_enter(serial);
}

fn void on_dd_motion(WaylandWindow* self, Proxy device, uint time, CInt x, CInt y) @local
{
	self.mouse_pos = { (float)fixed_to_double(x), (float)fixed_to_double(y) };
}

fn void on_dd_leave(WaylandWindow* self, Proxy device) @local
{
	self.free_offer(self.dnd_offer);
}

fn void on_dd_drop(WaylandWindow* self, Proxy device) @local
{
	self.drop_receive(self.dnd_offer);
	self.free_offer(self.dnd_offer);
}

fn void on_dd_selection(WaylandWindow* self, Proxy device, Proxy offer) @local
{
	ClipOffer* next = offer ? (ClipOffer*)wl.wl_proxy_get_user_data(offer) : null;
	if (next == self.selection_offer) return;
	self.free_offer(self.selection_offer);
	self.selection_offer = next;
}

fn void on_source_send(WaylandWindow* self, Proxy source, ZString mime, CInt fd) @local
{
	defer libc::close(fd);
	String text = self.clip_text.str_view();
	sz done = 0;
	while (done < text.len)
	{
		sz wrote = libc::write(fd, &text[done], (usz)(text.len - done));
		if (wrote <= 0) break;
		done += wrote;
	}
}

fn void on_source_cancelled(WaylandWindow* self, Proxy source) @local
{
	if (source == self.clip_source) self.clip_source = null;
	Proxy s = source;
	wl_destroy(&s, DataSourceOp.DESTROY);
}

<* Request a MIME payload from a wl_data_offer over a pipe and append it to out. *>
fn void WaylandWindow.read_offer(&self, Proxy offer, ZString mime, DString* out)
{
	CInt[2] fds = { -1, -1 };
	if (linux::pipe2(&fds, linux::O_CLOEXEC) != 0) return;

	(void)wl_call(offer, DataOfferOp.RECEIVE, null, mime, fds[1]);
	wl.wl_display_flush(self.display);
	libc::close(fds[1]);
	defer libc::close(fds[0]);

	char[4096] chunk;
	for (int waited = 0; waited < CLIPBOARD_WAIT_POLLS;)
	{
		PollFd watch = { .fd = fds[0], .events = PollEvent.IN };
		if (linux::poll(&watch, 1, 50) <= 0)
		{
			waited++;
			continue;
		}
		sz got = libc::read(fds[0], &chunk[0], chunk.len);
		if (got <= 0) break;
		out.append(chunk[:got]);
	}
}

fn void WaylandWindow.clipboard_init(&self)
{
	if (self.data_device || !self.data_device_manager || !self.seat) return;
	self.data_device = wl_call(
		self.data_device_manager, DataDeviceMgrOp.GET_DATA_DEVICE,
		wl.wl_data_device_interface, null, self.seat
	);
	if (self.data_device) wl.wl_proxy_add_listener(self.data_device, &data_device_listener, self);
}

fn void WaylandWindow.set_clipboard(&self, String text) @dynamic
{
	self.clipboard_init();
	if (!self.data_device) return;

	self.clip_text.clear();
	self.clip_text.append(text);

	Proxy source = wl_call(
		self.data_device_manager, DataDeviceMgrOp.CREATE_DATA_SOURCE,
		wl.wl_data_source_interface, null
	);
	if (!source) return;
	wl.wl_proxy_add_listener(source, &data_source_listener, self);
	foreach (mime : MIME_OFFERED) (void)wl_call(source, DataSourceOp.OFFER, null, mime);

	(void)wl_call(self.data_device, DataDeviceOp.SET_SELECTION, null, source, self.input_serial);
	self.clip_source = source;
	wl.wl_display_flush(self.display);
}

fn String WaylandWindow.clipboard(&self, Allocator allocator) @dynamic
{
	if (self.clip_source)
	{
		String view = self.clip_text.str_view();
		return view.len > 0 ? view.copy(allocator) : {};
	}

	wl.wl_display_dispatch_pending(self.display);
	ClipOffer* offer = self.selection_offer;
	if (!offer || (!offer.utf8 && !offer.plain)) return {};

	@pool()
	{
		DString text = dstring::temp();
		self.read_offer(offer.proxy, offer.utf8 ? MIME_UTF8 : "text/plain", &text);
		String view = text.str_view();
		return view.len > 0 ? view.copy(allocator) : {};
	};
}

fn void WaylandWindow.clipboard_free(&self)
{
	foreach (offer : self.offers)
	{
		wl_destroy(&offer.proxy, DataOfferOp.DESTROY);
		mem::free(offer);
	}
	self.offers.free();
	self.selection_offer = null;
	self.dnd_offer = null;

	wl_destroy(&self.clip_source, DataSourceOp.DESTROY);
	if (self.data_device)
	{
		if (wl.wl_proxy_get_version(self.data_device) >= 2) { wl_destroy(&self.data_device, DataDeviceOp.RELEASE); }
		else { wl_proxy_drop(&self.data_device); }
	}
	wl_proxy_drop(&self.data_device_manager);
	self.clip_text.free();
	self.drops.free();
}

// ============================================================================
// X11 CLIPBOARD selection
// ============================================================================
module c3w::x11 @feat(LINUX);
import c3w, c3w::linux;

const int X11_CLIPBOARD_WAIT_POLLS @local = 20;

struct SelectionClearEvent @local
{
	char response_type;
	char pad0;
	ushort sequence;
	uint time;
	XcbWindow owner;
	XcbAtom selection;
}

struct SelectionRequestEvent @local
{
	char response_type;
	char pad0;
	ushort sequence;
	uint time;
	XcbWindow owner;
	XcbWindow requestor;
	XcbAtom selection;
	XcbAtom target;
	XcbAtom property;
}

// xcb_selection_notify_event_t (32 bytes on the wire).
struct SelectionNotifyEvent
{
	char response_type;
	char pad0;
	ushort sequence;
	uint time;
	XcbWindow requestor;
	XcbAtom selection;
	XcbAtom target;
	XcbAtom property;
	char[12] pad1;
}

fn bool X11Window.ensure_clipboard_atoms(&self)
{
	if (!self.connection) return false;
	if (self.atom_clipboard == 0)
	{
		self.atom_clipboard     = intern_atom(self.connection, "CLIPBOARD");
		self.atom_utf8          = intern_atom(self.connection, "UTF8_STRING");
		self.atom_targets       = intern_atom(self.connection, "TARGETS");
		self.atom_clip_property = intern_atom(self.connection, "_C3W_CLIPBOARD");
	}
	return self.atom_clipboard != 0;
}

fn void X11Window.set_clipboard(&self, String text) @dynamic
{
	if (!self.ensure_clipboard_atoms()) return;
	self.clip_text.clear();
	self.clip_text.append(text);
	self.clip_owned = true;
	xcb.xcb_set_selection_owner(self.connection, self.window, self.atom_clipboard, 0);
	xcb.xcb_flush(self.connection);
}

fn String X11Window.clipboard(&self, Allocator allocator) @dynamic
{
	if (!self.ensure_clipboard_atoms()) return {};
	if (self.clip_owned)
	{
		String view = self.clip_text.str_view();
		return view.len > 0 ? view.copy(allocator) : {};
	}

	XcbAtom[2] targets = { self.atom_utf8, (XcbAtom)XcbAtomId.STRING };
	foreach (target : targets)
	{
		if (target == 0) continue;
		xcb.xcb_convert_selection(self.connection, self.window, self.atom_clipboard, target, self.atom_clip_property, 0);
		xcb.xcb_flush(self.connection);

		XcbAtom property = 0;
		if (!self.await_selection(&property)) return {};
		if (property == 0) continue;

		void* reply = xcb.xcb_get_property_reply(
			self.connection,
			xcb.xcb_get_property(self.connection, 1, self.window, property, 0, 0, 1 << 24),
			null
		);
		if (!reply) return {};
		defer free(reply);

		CInt len = xcb.xcb_get_property_value_length(reply);
		if (len <= 0) return {};
		char* value = (char*)xcb.xcb_get_property_value(reply);
		return ((String)value[:len]).copy(allocator);
	}
	return {};
}

fn bool X11Window.await_selection(&self, XcbAtom* property)
{
	CInt fd = xcb.xcb_get_file_descriptor(self.connection);
	for (int waited = 0; waited < X11_CLIPBOARD_WAIT_POLLS;)
	{
		GenericEvent* event = xcb.xcb_poll_for_event(self.connection);
		if (!event)
		{
			PollFd watch = { .fd = fd, .events = PollEvent.IN };
			if (linux::poll(&watch, 1, 50) <= 0) waited++;
			continue;
		}
		XcbEventType type = (XcbEventType)(event.response_type & 0x7f);
		if (type == SELECTION_NOTIFY && ((SelectionNotifyEvent*)event).requestor == self.window)
		{
			*property = ((SelectionNotifyEvent*)event).property;
			free(event);
			return true;
		}
		if (type == SELECTION_CLEAR || type == SELECTION_REQUEST || self.stash_count >= self.stash.len)
		{
			self.handle_event(null, event);
			free(event);
			continue;
		}
		self.stash[self.stash_count++] = event;
	}
	return false;
}

fn void X11Window.drain_stash(&self, InputState* input)
{
	for (sz i = 0; i < self.stash_count; i++)
	{
		self.handle_event(input, self.stash[i]);
		free(self.stash[i]);
	}
	self.stash_count = 0;
}

fn void X11Window.handle_selection_clear(&self, GenericEvent* event)
{
	if (((SelectionClearEvent*)event).selection == self.atom_clipboard) self.clip_owned = false;
}

fn void X11Window.handle_selection_request(&self, GenericEvent* event)
{
	SelectionRequestEvent* req = (SelectionRequestEvent*)event;
	XcbAtom property = req.property != 0 ? req.property : req.target;
	String text = self.clip_text.str_view();

	if (!self.clip_owned || req.selection != self.atom_clipboard)
	{
		property = 0;
	}
	else if (req.target == self.atom_targets)
	{
		XcbAtom[3] supported = { self.atom_targets, self.atom_utf8, (XcbAtom)XcbAtomId.STRING };
		xcb.xcb_change_property(
			self.connection, XcbPropMode.REPLACE, req.requestor,
			property, XcbAtomId.ATOM, 32, supported.len, &supported[0]
		);
	}
	else if (req.target == self.atom_utf8 || req.target == (XcbAtom)XcbAtomId.STRING)
	{
		xcb.xcb_change_property(
			self.connection, XcbPropMode.REPLACE, req.requestor,
			property, req.target, 8, (uint)text.len, text.ptr
		);
	}
	else
	{
		property = 0;
	}

	SelectionNotifyEvent notify = {
		.response_type = XcbEventType.SELECTION_NOTIFY,
		.time = req.time,
		.requestor = req.requestor,
		.selection = req.selection,
		.target = req.target,
		.property = property,
	};
	xcb.xcb_send_event(self.connection, 0, req.requestor, 0, &notify);
	xcb.xcb_flush(self.connection);
}
