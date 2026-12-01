<*
 Linux X11/XCB window backend implementing LinuxBackend.

 Dynamically loads libX11.so.6 and libxcb.so.1 at runtime via std::os::dlopen.
*>
module c3w::x11 @feat(LINUX);
import c3w, c3w::linux, c3w::xkb, std::io, std::os;

alias X11Display = void*;
alias Connection = void*;
alias XcbSetup = void*;
typedef XcbWindow @constinit = uint;
typedef XcbAtom @constinit = uint;

constset XcbPropMode : inline char
{
	REPLACE = 0,
	PREPEND = 1,
	APPEND  = 2,
}

constset XcbCw : inline uint
{
	BACK_PIXEL = 1 << 1,
	EVENT_MASK = 1 << 11,
	CURSOR     = 1 << 14,
}

constset XcbEventMask : inline uint
{
	NO_EVENT              = 0,
	KEY_PRESS             = 1 << 0,
	KEY_RELEASE           = 1 << 1,
	BUTTON_PRESS          = 1 << 2,
	BUTTON_RELEASE        = 1 << 3,
	POINTER_MOTION        = 1 << 6,
	EXPOSURE              = 1 << 15,
	STRUCTURE_NOTIFY      = 1 << 17,
	SUBSTRUCTURE_NOTIFY   = 1 << 19,
	SUBSTRUCTURE_REDIRECT = 1 << 20,
	FOCUS_CHANGE          = 1 << 21,
}

constset XcbEventType : inline char
{
	KEY_PRESS         = 2,
	KEY_RELEASE       = 3,
	BUTTON_PRESS      = 4,
	BUTTON_RELEASE    = 5,
	FOCUS_IN          = 9,
	FOCUS_OUT         = 10,
	CONFIGURE_NOTIFY  = 22,
	SELECTION_CLEAR   = 29,
	SELECTION_REQUEST = 30,
	SELECTION_NOTIFY  = 31,
	CLIENT_MESSAGE    = 33,
}

constset XcbAtomId : inline uint
{
	NONE    = 0,
	ATOM    = 4,
	STRING  = 31,
	WM_NAME = 39,
}

constset XcbConfigWindow : inline ushort
{
	WIDTH  = 1 << 2,
	HEIGHT = 1 << 3,
}

constset NetWmStateAction : inline uint
{
	REMOVE = 0,
	ADD    = 1,
}

// X11 cursorfont.h glyph IDs, indexed by CursorShape.ordinal.
const uint[CursorShape::len] X11_CURSORS @local = {
	[CursorShape.ARROW.ordinal]         = 68,  // XC_left_ptr
	[CursorShape.POINTING_HAND.ordinal] = 60,  // XC_hand2
	[CursorShape.IBEAM.ordinal]         = 152, // XC_xterm
	[CursorShape.CROSSHAIR.ordinal]     = 34,  // XC_crosshair
	[CursorShape.OPEN_HAND.ordinal]     = 58,  // XC_hand1
	[CursorShape.CLOSED_HAND.ordinal]   = 60,  // XC_hand2
	[CursorShape.RESIZE_H.ordinal]      = 108, // XC_sb_h_double_arrow
	[CursorShape.RESIZE_V.ordinal]      = 116, // XC_sb_v_double_arrow
};

struct XcbScreen
{
	XcbWindow root;
	uint default_colormap;
	uint white_pixel;
	uint black_pixel;
	uint current_input_masks;
	ushort width_in_pixels;
	ushort height_in_pixels;
	ushort width_in_millimeters;
	ushort height_in_millimeters;
	ushort min_installed_maps;
	ushort max_installed_maps;
	uint root_visual;
	char backing_stores;
	char save_unders;
	char root_depth;
	char allowed_depths_len;
}

// xcb_screen_iterator_t (returned by value from xcb_setup_roots_iterator).
struct XcbScreenIterator
{
	XcbScreen* data;
	CInt rem;
	CInt index;
}

// Wire layout shared by KeyPress/KeyRelease/ButtonPress/ButtonRelease events.
struct GenericEvent
{
	char response_type;
	char detail;
	ushort sequence;
	uint time;
	XcbWindow root;
	XcbWindow event;
	XcbWindow child;
	short root_x;
	short root_y;
	short event_x;
	short event_y;
	ushort state;
	char same_screen;
	char pad0;
}

struct InternAtomReply
{
	char response_type;
	char pad0;
	ushort sequence;
	uint length;
	XcbAtom atom;
}

// xcb_client_message_event_t (32 bytes on the wire).
struct ClientMessageEvent
{
	char response_type;
	char format;
	ushort sequence;
	XcbWindow window;
	XcbAtom type;
	uint[5] data32;
}

struct ConfigureNotifyEvent
{
	char response_type;
	char pad0;
	ushort sequence;
	XcbWindow event;
	XcbWindow window;
	XcbWindow above_sibling;
	short x;
	short y;
	ushort width;
	ushort height;
	ushort border_width;
	char override_redirect;
	char pad1;
}

struct QueryPointerReply
{
	char response_type;
	char same_screen;
	ushort sequence;
	uint length;
	XcbWindow root;
	XcbWindow child;
	short root_x;
	short root_y;
	short win_x;
	short win_y;
	ushort mask;
}

struct XColor
{
	ulong pixel;
	ushort red;
	ushort green;
	ushort blue;
	char flags;
	char pad;
}

struct VkXcbSurfaceCreateInfo @local
{
	uint s_type;
	void* p_next;
	uint flags;
	Connection connection;
	XcbWindow window;
}

// Xlib function pointer types
alias FnXOpenDisplay = fn X11Display(ZString name);
alias FnXCloseDisplay = fn CInt(X11Display);
alias FnXCreateFontCursor = fn ulong(X11Display, uint shape);
alias FnXDefineCursor = fn CInt(X11Display, ulong window, ulong cursor);
alias FnXFreeCursor = fn CInt(X11Display, ulong cursor);
alias FnXFlush = fn CInt(X11Display);
alias FnXIconifyWindow = fn CInt(X11Display, ulong window, CInt screen);
alias FnXCreateBitmapFromData = fn ulong(X11Display, ulong drawable, char* data, uint width, uint height);
alias FnXCreatePixmapCursor = fn ulong(X11Display, ulong source, ulong mask, XColor* fg, XColor* bg, uint x, uint y);
alias FnXFreePixmap = fn CInt(X11Display, ulong pixmap);
alias FnXWarpPointer = fn CInt(X11Display, ulong src, ulong dest, CInt src_x, CInt src_y, uint src_w, uint src_h, CInt dest_x, CInt dest_y);

struct XlibApi
{
	FnXOpenDisplay open_display;
	FnXCloseDisplay close_display;
	FnXCreateFontCursor create_font_cursor;
	FnXDefineCursor define_cursor;
	FnXFreeCursor free_cursor;
	FnXFlush flush;
	FnXIconifyWindow iconify_window;
	FnXCreateBitmapFromData create_bitmap_from_data;
	FnXCreatePixmapCursor create_pixmap_cursor;
	FnXFreePixmap free_pixmap;
	FnXWarpPointer warp_pointer;
}

// XCB function pointer types (field names match exported C symbols for load_symbols).
alias FnXcbConnect = fn Connection(ZString display_name, CInt* screenp);
alias FnXcbDisconnect = fn void(Connection);
alias FnXcbConnectionHasError = fn CInt(Connection);
alias FnXcbGetSetup = fn XcbSetup(Connection);
alias FnXcbSetupRootsIterator = fn XcbScreenIterator(XcbSetup);
alias FnXcbGenerateId = fn XcbWindow(Connection);
alias FnXcbCreateWindow = fn uint(Connection, char depth, XcbWindow wid, XcbWindow parent, short x, short y, ushort w, ushort h, ushort border, ushort cls, uint visual, uint mask, void* values);
alias FnXcbDestroyWindow = fn uint(Connection, XcbWindow);
alias FnXcbMapWindow = fn uint(Connection, XcbWindow);
alias FnXcbConfigureWindow = fn uint(Connection, XcbWindow, ushort mask, void* values);
alias FnXcbFlush = fn CInt(Connection);
alias FnXcbPollForEvent = fn GenericEvent*(Connection);
alias FnXcbWaitForEvent = fn GenericEvent*(Connection);
alias FnXcbChangeProperty = fn uint(Connection, char mode, XcbWindow window, XcbAtom prop, XcbAtom type, char format, uint len, void* data);
alias FnXcbSendEvent = fn uint(Connection, char propagate, XcbWindow dest, uint event_mask, void* event);
alias FnXcbQueryPointer = fn uint(Connection, XcbWindow);
alias FnXcbQueryPointerReply = fn QueryPointerReply*(Connection, uint cookie, void** err);
alias FnXcbInternAtom = fn uint(Connection, char only_if_exists, ushort name_len, char* name);
alias FnXcbInternAtomReply = fn InternAtomReply*(Connection, uint cookie, void** err);
alias FnXcbSetSelectionOwner = fn uint(Connection, XcbWindow owner, XcbAtom selection, uint time);
alias FnXcbConvertSelection = fn uint(Connection, XcbWindow requestor, XcbAtom selection, XcbAtom target, XcbAtom property, uint time);
alias FnXcbGetProperty = fn uint(Connection, char delete, XcbWindow window, XcbAtom property, XcbAtom type, uint offset, uint length);
alias FnXcbGetPropertyReply = fn void*(Connection, uint cookie, void** err);
alias FnXcbGetPropertyValue = fn void*(void* reply);
alias FnXcbGetPropertyValueLength = fn CInt(void* reply);
alias FnXcbGetFileDescriptor = fn CInt(Connection);

struct XcbApi
{
	FnXcbConnect xcb_connect;
	FnXcbDisconnect xcb_disconnect;
	FnXcbConnectionHasError xcb_connection_has_error;
	FnXcbGetSetup xcb_get_setup;
	FnXcbSetupRootsIterator xcb_setup_roots_iterator;
	FnXcbGenerateId xcb_generate_id;
	FnXcbCreateWindow xcb_create_window;
	FnXcbDestroyWindow xcb_destroy_window;
	FnXcbMapWindow xcb_map_window;
	FnXcbConfigureWindow xcb_configure_window;
	FnXcbFlush xcb_flush;
	FnXcbPollForEvent xcb_poll_for_event;
	FnXcbWaitForEvent xcb_wait_for_event;
	FnXcbChangeProperty xcb_change_property;
	FnXcbSendEvent xcb_send_event;
	FnXcbQueryPointer xcb_query_pointer;
	FnXcbQueryPointerReply xcb_query_pointer_reply;
	FnXcbInternAtom xcb_intern_atom;
	FnXcbInternAtomReply xcb_intern_atom_reply;
	FnXcbSetSelectionOwner xcb_set_selection_owner;
	FnXcbConvertSelection xcb_convert_selection;
	FnXcbGetProperty xcb_get_property;
	FnXcbGetPropertyReply xcb_get_property_reply;
	FnXcbGetPropertyValue xcb_get_property_value;
	FnXcbGetPropertyValueLength xcb_get_property_value_length;
	FnXcbGetFileDescriptor xcb_get_file_descriptor;
}

XlibApi xlib;
XcbApi xcb;
DylibHandle x11_lib @local;
DylibHandle xcb_lib @local;

fn bool load()
{
	if (x11_lib && xcb_lib) return true;

	DylibHandle xl = os::dlopen("libX11.so.6");
	if (!xl) return false;
	DylibHandle xc = os::dlopen("libxcb.so.1");
	if (!xc)
	{
		xl.close();
		return false;
	}

	bool xlib_ok = c3w::@load_sym(xlib.open_display, xl, "XOpenDisplay")
		&& c3w::@load_sym(xlib.close_display, xl, "XCloseDisplay")
		&& c3w::@load_sym(xlib.create_font_cursor, xl, "XCreateFontCursor")
		&& c3w::@load_sym(xlib.define_cursor, xl, "XDefineCursor")
		&& c3w::@load_sym(xlib.free_cursor, xl, "XFreeCursor")
		&& c3w::@load_sym(xlib.flush, xl, "XFlush")
		&& c3w::@load_sym(xlib.iconify_window, xl, "XIconifyWindow")
		&& c3w::@load_sym(xlib.create_bitmap_from_data, xl, "XCreateBitmapFromData")
		&& c3w::@load_sym(xlib.create_pixmap_cursor, xl, "XCreatePixmapCursor")
		&& c3w::@load_sym(xlib.free_pixmap, xl, "XFreePixmap")
		&& c3w::@load_sym(xlib.warp_pointer, xl, "XWarpPointer");

	if (!xlib_ok || !c3w::load_symbols(&xcb, xc))
	{
		xl.close();
		xc.close();
		return false;
	}

	x11_lib = xl;
	xcb_lib = xc;
	return true;
}

<* Return true when libX11/libxcb load and a connection to an X server succeeds. *>
fn bool available()
{
	if (!load()) return false;
	X11Display dpy = xlib.open_display(null);
	if (!dpy) return false;
	xlib.close_display(dpy);
	return true;
}

<* X11/XCB window state implementing LinuxBackend. *>
struct X11Window (LinuxBackend)
{
	X11Display display;
	Connection connection;
	XcbWindow window;
	XcbWindow root;
	int width;
	int height;
	XcbAtom wm_delete_window;
	XcbAtom wake_atom;
	// Clipboard atoms (interned lazily) and owned selection buffer.
	XcbAtom atom_clipboard;
	XcbAtom atom_utf8;
	XcbAtom atom_targets;
	XcbAtom atom_clip_property;
	DString clip_text;
	bool clip_owned;
	GenericEvent*[64] stash;
	sz stash_count;
	// Drag-and-drop (XDND v5, see drop.c3).
	XcbAtom atom_xdnd_aware;
	XcbAtom atom_xdnd_enter;
	XcbAtom atom_xdnd_position;
	XcbAtom atom_xdnd_status;
	XcbAtom atom_xdnd_leave;
	XcbAtom atom_xdnd_drop;
	XcbAtom atom_xdnd_finished;
	XcbAtom atom_xdnd_selection;
	XcbAtom atom_xdnd_type_list;
	XcbAtom atom_xdnd_action_copy;
	XcbAtom atom_uri_list;
	XcbAtom atom_xdnd_property;
	XcbWindow xdnd_source;
	uint xdnd_version;
	bool xdnd_has_uri;
	DString drops;
	// Cursor and pointer lock resources.
	bool pointer_locked;
	ulong current_cursor;
	ulong blank_cursor;
	CursorShape shape_cursor;
	XkbInput xkb;
}

<* Intern an X atom by name, returning 0 on failure. *>
fn XcbAtom intern_atom(Connection connection, String name)
{
	uint cookie = xcb.xcb_intern_atom(connection, 0, (ushort)name.len, name.ptr);
	InternAtomReply* reply = xcb.xcb_intern_atom_reply(connection, cookie, null);
	if (!reply) return 0;
	XcbAtom atom = reply.atom;
	free(reply);
	return atom;
}

<*
 Open an XCB window and attach Xlib/XKB state.

 @param params : "Initial geometry in pixels"
 @param [in] name : "Initial window title"

 @return? c3w::FAILED_OPENING_WINDOW
*>
fn void? X11Window.create(&self, Params params, String name)
{
	if (!load()) return c3w::FAILED_OPENING_WINDOW~;

	defer (catch err) self.free();

	self.display = xlib.open_display(null);
	if (!self.display) return c3w::FAILED_OPENING_WINDOW~;

	self.connection = xcb.xcb_connect(null, null);
	if (!self.connection || xcb.xcb_connection_has_error(self.connection) != 0)
	{
		return c3w::FAILED_OPENING_WINDOW~;
	}

	XcbSetup setup = xcb.xcb_get_setup(self.connection);
	XcbScreenIterator iter = xcb.xcb_setup_roots_iterator(setup);
	if (!iter.data) return c3w::FAILED_OPENING_WINDOW~;
	XcbScreen* screen = iter.data;

	self.root = screen.root;
	self.window = xcb.xcb_generate_id(self.connection);
	self.width = params.width;
	self.height = params.height;
	self.shape_cursor = ARROW;
	self.clip_text.init(mem);
	self.drops.init(mem);

	uint mask = XcbCw.BACK_PIXEL | XcbCw.EVENT_MASK;
	uint[2] values = {
		screen.black_pixel,
		XcbEventMask.EXPOSURE | XcbEventMask.KEY_PRESS | XcbEventMask.KEY_RELEASE
			| XcbEventMask.BUTTON_PRESS | XcbEventMask.BUTTON_RELEASE
			| XcbEventMask.POINTER_MOTION | XcbEventMask.FOCUS_CHANGE
			| XcbEventMask.STRUCTURE_NOTIFY,
	};

	xcb.xcb_create_window(
		self.connection,
		0,
		self.window,
		self.root,
		(short)params.x,
		(short)params.y,
		(ushort)params.width,
		(ushort)params.height,
		1,
		1, // InputOutput
		screen.root_visual,
		mask,
		&values[0]
	);

	xcb.xcb_map_window(self.connection, self.window);

	// Opt into WM_DELETE_WINDOW so closing sets should_close instead of killing the connection.
	XcbAtom wm_protocols = intern_atom(self.connection, "WM_PROTOCOLS");
	self.wm_delete_window = intern_atom(self.connection, "WM_DELETE_WINDOW");
	self.wake_atom = intern_atom(self.connection, "_C3W_WAKE");
	if (wm_protocols != 0 && self.wm_delete_window != 0)
	{
		xcb.xcb_change_property(
			self.connection, XcbPropMode.REPLACE, self.window,
			wm_protocols, XcbAtomId.ATOM, 32, 1, &self.wm_delete_window
		);
	}

	self.set_title(name);
	self.drop_init();
	self.xkb.init_x11(self.connection);
}

fn float[<2>] X11Window.raw_mouse_pos(&self) @dynamic
{
	void* err = null;
	QueryPointerReply* reply = xcb.xcb_query_pointer_reply(
		self.connection,
		xcb.xcb_query_pointer(self.connection, self.window),
		&err
	);
	defer free(err);
	if (!reply) return { 0, 0 };
	defer free(reply);
	return { (float)reply.win_x, (float)reply.win_y };
}

fn int[<2>] X11Window.size(&self) @dynamic => { self.width, self.height };
fn float X11Window.scale(&self) @dynamic => 1.0;

fn void X11Window.poll(&self, InputState* input, bool wait) @dynamic
{
	self.drain_stash(input);
	xcb.xcb_flush(self.connection);

	bool first = true;
	while (true)
	{
		GenericEvent* event = (first && wait)
			? xcb.xcb_wait_for_event(self.connection)
			: xcb.xcb_poll_for_event(self.connection);
		first = false;
		if (!event) break;

		self.handle_event(input, event);
		free(event);
	}

	if (!input.close_requested && xcb.xcb_connection_has_error(self.connection) != 0)
	{
		io::eprintn("c3w: lost the connection to the X server");
		input.close_requested = true;
	}
}

fn void X11Window.handle_event(&self, InputState* input, GenericEvent* event)
{
	// High bit marks synthetic SendEvent events.
	XcbEventType type = (XcbEventType)(event.response_type & 0x7f);
	switch (type)
	{
		case KEY_PRESS:
			uint keycode = (uint)event.detail;
			if (input)
			{
				input.record_key(linux::scancode_to_key(keycode), true);
				if (self.xkb.is_active())
				{
					self.xkb.append_text(keycode, input);
				}
				else
				{
					char c = linux::scancode_to_text(keycode, (event.state & 1) != 0);
					if (c != 0) input.append_char(c);
				}
			}
			self.xkb.update_key(keycode, true);

		case KEY_RELEASE:
			uint keycode = (uint)event.detail;
			if (input) input.record_key(linux::scancode_to_key(keycode), false);
			self.xkb.update_key(keycode, false);

		case FOCUS_IN:
			self.xkb.resync_x11(self.connection);

		case FOCUS_OUT:
			if (input) input.release_keys();

		case BUTTON_PRESS:
			if (input) self.handle_button(input, (uint)event.detail, true);

		case BUTTON_RELEASE:
			if (input) self.handle_button(input, (uint)event.detail, false);

		case CONFIGURE_NOTIFY:
			ConfigureNotifyEvent* cfg = (ConfigureNotifyEvent*)event;
			if (cfg.window == self.window)
			{
				self.width = (int)cfg.width;
				self.height = (int)cfg.height;
			}

		case SELECTION_CLEAR:
			self.handle_selection_clear(event);

		case SELECTION_REQUEST:
			self.handle_selection_request(event);

		case SELECTION_NOTIFY:
			self.handle_drop_selection(event);

		case CLIENT_MESSAGE:
			ClientMessageEvent* msg = (ClientMessageEvent*)event;
			if (self.wake_atom != 0 && msg.type == self.wake_atom) return;
			if (self.wm_delete_window != 0 && msg.data32[0] == (uint)self.wm_delete_window)
			{
				if (input) input.close_requested = true;
				return;
			}
			self.handle_drop_client_message(msg);

		default:
			break;
	}
}

fn void X11Window.handle_button(&self, InputState* input, uint button, bool pressed)
{
	switch (button)
	{
		case 1: input.record_button(LEFT_MOUSE, pressed);
		case 2: input.record_button(MIDDLE_MOUSE, pressed);
		case 3: input.record_button(RIGHT_MOUSE, pressed);
		case 4: if (pressed) input.record_scroll(0, 1.0);
		case 5: if (pressed) input.record_scroll(0, -1.0);
		case 6: if (pressed) input.record_scroll(-1.0, 0);
		case 7: if (pressed) input.record_scroll(1.0, 0);
		case 8: input.record_button(MOUSE_4, pressed);
		case 9: input.record_button(MOUSE_5, pressed);
		default: break;
	}
}

fn void X11Window.wake(&self) @dynamic
{
	if (!self.connection || self.wake_atom == 0) return;
	ClientMessageEvent msg = {
		.response_type = XcbEventType.CLIENT_MESSAGE,
		.format = 32,
		.window = self.window,
		.type = self.wake_atom,
	};
	xcb.xcb_send_event(self.connection, 0, self.window, 0, &msg);
	xcb.xcb_flush(self.connection);
}

fn void X11Window.set_size(&self, int width, int height) @dynamic
{
	if (!self.connection || width <= 0 || height <= 0) return;
	uint[2] values = { (uint)width, (uint)height };
	xcb.xcb_configure_window(
		self.connection, self.window,
		XcbConfigWindow.WIDTH | XcbConfigWindow.HEIGHT, &values[0]
	);
	xcb.xcb_flush(self.connection);
}

fn void X11Window.set_title(&self, String title) @dynamic
{
	if (!self.connection) return;
	XcbAtom net_wm_name = intern_atom(self.connection, "_NET_WM_NAME");
	XcbAtom utf8_string = intern_atom(self.connection, "UTF8_STRING");
	if (net_wm_name != 0 && utf8_string != 0)
	{
		xcb.xcb_change_property(
			self.connection, XcbPropMode.REPLACE, self.window,
			net_wm_name, utf8_string, 8, (uint)title.len, title.ptr
		);
	}
	xcb.xcb_change_property(
		self.connection, XcbPropMode.REPLACE, self.window,
		XcbAtomId.WM_NAME, XcbAtomId.STRING, 8, (uint)title.len, title.ptr
	);
	xcb.xcb_flush(self.connection);
}

fn void X11Window.send_wm_state(&self, NetWmStateAction action, String prop1, String prop2 = "")
{
	if (!self.connection || self.root == 0) return;
	XcbAtom state = intern_atom(self.connection, "_NET_WM_STATE");
	XcbAtom a1 = intern_atom(self.connection, prop1);
	XcbAtom a2 = prop2.len > 0 ? intern_atom(self.connection, prop2) : 0;
	if (state == 0 || a1 == 0 || (prop2.len > 0 && a2 == 0)) return;

	ClientMessageEvent msg = {
		.response_type = XcbEventType.CLIENT_MESSAGE,
		.format = 32,
		.window = self.window,
		.type = state,
		.data32 = { action, (uint)a1, (uint)a2, 1, 0 }, // source indication 1 = normal application
	};
	xcb.xcb_send_event(
		self.connection, 0, self.root,
		XcbEventMask.SUBSTRUCTURE_REDIRECT | XcbEventMask.SUBSTRUCTURE_NOTIFY,
		&msg
	);
	xcb.xcb_flush(self.connection);
}

fn void X11Window.set_fullscreen(&self, InputState* input, bool on) @dynamic
{
	self.send_wm_state(on ? ADD : REMOVE, "_NET_WM_STATE_FULLSCREEN");
	input.is_fullscreen = on;
}

fn void X11Window.maximize(&self) @dynamic
{
	self.send_wm_state(ADD, "_NET_WM_STATE_MAXIMIZED_VERT", "_NET_WM_STATE_MAXIMIZED_HORZ");
}

fn void X11Window.set_minimized(&self, bool minimized) @dynamic
{
	if (!self.connection) return;
	if (minimized)
	{
		if (!self.display) return;
		xlib.iconify_window(self.display, (ulong)self.window, 0);
		xlib.flush(self.display);
		return;
	}
	xcb.xcb_map_window(self.connection, self.window);
	xcb.xcb_flush(self.connection);
}

fn void X11Window.set_cursor(&self, CursorShape shape) @dynamic
{
	self.shape_cursor = shape;
	if (self.pointer_locked || !self.display) return;

	ulong cursor = xlib.create_font_cursor(self.display, X11_CURSORS[shape.ordinal]);
	xlib.define_cursor(self.display, (ulong)self.window, cursor);
	xlib.flush(self.display);

	if (self.current_cursor != 0) xlib.free_cursor(self.display, self.current_cursor);
	self.current_cursor = cursor;
}

fn ulong X11Window.ensure_blank_cursor(&self)
{
	if (self.blank_cursor != 0) return self.blank_cursor;
	if (!self.display) return 0;

	char[1] zero = { 0 };
	ulong pixmap = xlib.create_bitmap_from_data(self.display, (ulong)self.window, &zero[0], 1, 1);
	if (pixmap == 0) return 0;
	defer xlib.free_pixmap(self.display, pixmap);

	XColor unused;
	self.blank_cursor = xlib.create_pixmap_cursor(self.display, pixmap, pixmap, &unused, &unused, 0, 0);
	return self.blank_cursor;
}

fn void X11Window.warp_to_centre(&self)
{
	if (!self.pointer_locked || !self.display || self.width <= 0 || self.height <= 0) return;
	xlib.warp_pointer(self.display, 0, (ulong)self.window, 0, 0, 0, 0, (CInt)(self.width / 2), (CInt)(self.height / 2));
	xlib.flush(self.display);
}

fn void X11Window.set_pointer_lock(&self, InputState* input, bool locked) @dynamic
{
	if (locked == self.pointer_locked) return;

	if (!locked)
	{
		self.pointer_locked = false;
		if (input) input.pointer_locked = false;
		self.set_cursor(self.shape_cursor);
		return;
	}

	ulong blank = self.ensure_blank_cursor();
	if (blank == 0) return;

	xlib.define_cursor(self.display, (ulong)self.window, blank);
	xlib.flush(self.display);
	self.pointer_locked = true;
	if (input) input.pointer_locked = true;
	self.warp_to_centre();
}

fn float[<2>] X11Window.locked_delta(&self, float[<2>] window_size) @dynamic
{
	float[<2>] raw = self.raw_mouse_pos();
	float[<2>] centre = window_size * 0.5f;
	self.warp_to_centre();
	// Convert top-left raw reading to bottom-left delta (+x right, +y up).
	return { raw.x - centre.x, (window_size.y - raw.y) - centre.y };
}

fn VkSurface? X11Window.create_vk_surface(&self, void* vk_instance, VkGetInstanceProcAddrFn get_proc) @dynamic
{
	VkXcbSurfaceCreateInfo info = {
		.s_type = 1000005000,
		.connection = self.connection,
		.window = self.window,
	};
	return c3w::vk_create_surface(vk_instance, get_proc, "libvulkan.so.1", "vkCreateXcbSurfaceKHR", &info);
}

fn void X11Window.free(&self) @dynamic
{
	self.set_pointer_lock(null, false);
	if (self.display)
	{
		if (self.current_cursor != 0) xlib.free_cursor(self.display, self.current_cursor);
		if (self.blank_cursor != 0) xlib.free_cursor(self.display, self.blank_cursor);
	}
	self.current_cursor = 0;
	self.blank_cursor = 0;

	self.clip_text.free();
	self.drops.free();
	for (sz i = 0; i < self.stash_count; i++) free(self.stash[i]);
	self.stash_count = 0;
	self.xkb.free();

	if (self.connection)
	{
		if (self.window != 0) xcb.xcb_destroy_window(self.connection, self.window);
		xcb.xcb_disconnect(self.connection);
		self.connection = null;
	}
	if (self.display)
	{
		xlib.close_display(self.display);
		self.display = null;
	}
	self.window = 0;
}
