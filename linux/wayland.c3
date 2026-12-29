<*
 Linux Wayland window backend implementing LinuxBackend.

 Dynamically loads libwayland-client.so.0 at runtime via std::os::dlopen.
*>
module c3w::wayland @feat(LINUX);
import c3w, c3w::linux, c3w::xkb, libc, std::collections::list, std::io, std::os, std::os::posix;

alias Proxy = void*;
alias Display = void*;
alias Registry = void*;
alias Compositor = void*;
alias Shell = void*;
alias Surface = void*;
alias Seat = void*;
alias Keyboard = void*;
alias Pointer = void*;
alias Shm = void*;
alias ShmPool = void*;
alias Buffer = void*;

const uint WL_MARSHAL_FLAG_DESTROY = 1 << 0;
const uint WL_SHM_FORMAT_ARGB8888  = 0;

<* Standard Wayland surface points per detented wheel notch when neither axis_value120 nor axis_discrete arrives. *>
const double WAYLAND_POINTS_PER_NOTCH = 15.0;

<* Wayland wl_pointer.axis_source codes. *>
constset WlAxisSource : inline uint
{
	WHEEL      = 0,
	FINGER     = 1,
	CONTINUOUS = 2,
	WHEEL_TILT = 3,
}

<* Pending wl_pointer axis events buffered until wl_pointer.frame commits them. *>
struct WaylandScrollFrame
{
	double[2] axis;
	CInt[2] discrete;
	CInt[2] value120;
	bool[2] has_axis;
	bool[2] has_discrete;
	bool[2] has_value120;
	bool precise;
}

<*
 Buffer a wl_pointer.axis delta in surface points until frame commit.

 @param axis : "0 = vertical, 1 = horizontal"
 @param amount : "Surface points (positive = down / right)"
*>
fn void WaylandScrollFrame.add_axis(&self, uint axis, double amount)
{
	if (axis >= 2 || amount == 0.0) return;
	self.axis[axis] += amount;
	self.has_axis[axis] = true;
}

<*
 Buffer a wl_pointer.axis_discrete detent count until frame commit.

 @param axis : "0 = vertical, 1 = horizontal"
 @param steps : "Discrete wheel detents (positive = down / right)"
*>
fn void WaylandScrollFrame.add_discrete(&self, uint axis, CInt steps)
{
	if (axis >= 2 || steps == 0) return;
	self.discrete[axis] += steps;
	self.has_discrete[axis] = true;
}

<*
 Buffer a wl_pointer.axis_value120 high-resolution step until frame commit.

 @param axis : "0 = vertical, 1 = horizontal"
 @param value120 : "1/120th wheel detents (positive = down / right)"
*>
fn void WaylandScrollFrame.add_value120(&self, uint axis, CInt value120)
{
	if (axis >= 2 || value120 == 0) return;
	self.value120[axis] += value120;
	self.has_value120[axis] = true;
}

<*
 Record the wl_pointer.axis_source for this scroll frame.

 @param source : "wl_pointer.axis_source value"
*>
fn void WaylandScrollFrame.set_source(&self, uint source)
{
	if (source == WlAxisSource.FINGER || source == WlAxisSource.CONTINUOUS)
	{
		self.precise = true;
	}
}

<*
 Commit buffered axis events into input and reset this frame.

 Prefers axis_value120 (fractional notches), then axis_discrete (integer notches),
 and finally axis (surface points when precise, else divided by WAYLAND_POINTS_PER_NOTCH).

 @param [&inout] input : "Per-frame input accumulator"
*>
fn void WaylandScrollFrame.flush(&self, InputState* input)
{
	double[2] deltas;
	bool has_delta = false;
	bool precise = false;

	for (sz i = 0; i < 2; i++)
	{
		if (self.has_value120[i])
		{
			deltas[i] = (double)self.value120[i] / 120.0;
			has_delta = true;
		}
		else if (self.has_discrete[i])
		{
			deltas[i] = (double)self.discrete[i];
			has_delta = true;
		}
		else if (self.has_axis[i])
		{
			deltas[i] = self.precise ? self.axis[i] : self.axis[i] / WAYLAND_POINTS_PER_NOTCH;
			if (self.precise) precise = true;
			has_delta = true;
		}
	}

	*self = {};
	if (!has_delta) return;
	// Vertical Wayland axis is positive downward; negate for + = up, keeping +x = right.
	input.record_scroll(deltas[1], -deltas[0], precise);
}

// Protocol opcodes grouped by Wayland interface.
constset WlDisplayOp : inline uint   { GET_REGISTRY = 1 }
constset WlRegistryOp : inline uint  { BIND = 0 }
constset WlCompositorOp : inline uint { CREATE_SURFACE = 0 }
constset WlSurfaceOp : inline uint   { DESTROY = 0, ATTACH = 1, DAMAGE = 2, COMMIT = 6, SET_BUFFER_SCALE = 8 }
constset WlSeatOp : inline uint      { GET_POINTER = 0, GET_KEYBOARD = 1, RELEASE = 3 }
constset WlPointerOp : inline uint   { RELEASE = 1 }
constset WlKeyboardOp : inline uint  { RELEASE = 0 }
constset WlShmOp : inline uint       { CREATE_POOL = 0 }
constset WlShmPoolOp : inline uint   { CREATE_BUFFER = 0, DESTROY = 1 }
constset WlBufferOp : inline uint    { DESTROY = 0 }
constset XdgWmBaseOp : inline uint   { DESTROY = 0, GET_XDG_SURFACE = 2, PONG = 3 }
constset XdgSurfaceOp : inline uint  { DESTROY = 0, GET_TOPLEVEL = 1, SET_WINDOW_GEOMETRY = 3, ACK_CONFIGURE = 4 }
constset XdgToplevelOp : inline uint { DESTROY = 0, SET_TITLE = 2, SET_APP_ID = 3, SET_MAXIMIZED = 9, SET_FULLSCREEN = 11, UNSET_FULLSCREEN = 12, SET_MINIMIZED = 13 }
constset ViewportOp : inline uint    { DESTROY = 0, SET_DESTINATION = 2 }

constset SeatCapability : inline uint
{
	POINTER  = 1 << 0,
	KEYBOARD = 1 << 1,
	TOUCH    = 1 << 2,
}

// wp_cursor_shape_device_v1.shape values (CSS cursor names), indexed by CursorShape.ordinal.
const uint[CursorShape::len] WL_CURSORS @local = {
	[CursorShape.ARROW.ordinal]         = 1,  // default
	[CursorShape.POINTING_HAND.ordinal] = 4,  // pointer
	[CursorShape.IBEAM.ordinal]         = 9,  // text
	[CursorShape.CROSSHAIR.ordinal]     = 8,  // crosshair
	[CursorShape.OPEN_HAND.ordinal]     = 16, // grab
	[CursorShape.CLOSED_HAND.ordinal]   = 17, // grabbing
	[CursorShape.RESIZE_H.ordinal]      = 26, // ew_resize
	[CursorShape.RESIZE_V.ordinal]      = 27, // ns_resize
};

struct WlArray
{
	sz size;
	sz alloc;
	void* data;
}

// Function pointer types (field names in WlApi match exported C symbols for load_symbols).
alias FnWlDisplayConnect = fn Display(ZString name);
alias FnWlDisplayDisconnect = fn void(Display);
alias FnWlProxyMarshalFlags = fn Proxy(Proxy, uint opcode, Interface* iface, uint version, uint flags, ...);
alias FnWlProxyAddListener = fn CInt(Proxy, void* listener, void* data);
alias FnWlProxyDestroy = fn void(Proxy);
alias FnWlProxyGetVersion = fn uint(Proxy);
alias FnWlProxyGetUserData = fn void*(Proxy);
alias FnWlDisplayGetError = fn CInt(Display);
alias FnWlDisplayRoundtrip = fn CInt(Display);
alias FnWlDisplayDispatchPending = fn CInt(Display);
alias FnWlDisplayFlush = fn CInt(Display);
alias FnWlDisplayPrepareRead = fn CInt(Display);
alias FnWlDisplayReadEvents = fn CInt(Display);
alias FnWlDisplayCancelRead = fn void(Display);
alias FnWlDisplayGetFd = fn CInt(Display);

struct WlApi
{
	FnWlDisplayConnect wl_display_connect;
	FnWlDisplayDisconnect wl_display_disconnect;
	FnWlProxyMarshalFlags wl_proxy_marshal_flags;
	FnWlProxyAddListener wl_proxy_add_listener;
	FnWlProxyDestroy wl_proxy_destroy;
	FnWlProxyGetVersion wl_proxy_get_version;
	FnWlProxyGetUserData wl_proxy_get_user_data;
	FnWlDisplayGetError wl_display_get_error;
	FnWlDisplayRoundtrip wl_display_roundtrip;
	FnWlDisplayDispatchPending wl_display_dispatch_pending;
	FnWlDisplayFlush wl_display_flush;
	FnWlDisplayPrepareRead wl_display_prepare_read;
	FnWlDisplayReadEvents wl_display_read_events;
	FnWlDisplayCancelRead wl_display_cancel_read;
	FnWlDisplayGetFd wl_display_get_fd;

	Interface* wl_registry_interface;
	Interface* wl_compositor_interface;
	Interface* wl_surface_interface;
	Interface* wl_output_interface;
	Interface* wl_seat_interface;
	Interface* wl_keyboard_interface;
	Interface* wl_pointer_interface;
	Interface* wl_shm_interface;
	Interface* wl_shm_pool_interface;
	Interface* wl_buffer_interface;
	Interface* wl_data_device_manager_interface;
	Interface* wl_data_device_interface;
	Interface* wl_data_source_interface;
	Interface* wl_data_offer_interface;
}

WlApi wl;
DylibHandle wl_lib @local;

fn bool load()
{
	if (wl_lib) return true;

	DylibHandle lib = os::dlopen("libwayland-client.so.0");
	if (!lib) return false;
	if (!c3w::load_symbols(&wl, lib))
	{
		lib.close();
		return false;
	}
	patch_protocol_interfaces(&wl);
	wl_lib = lib;
	return true;
}

<* Return true when libwayland-client loads and connects to a compositor. *>
fn bool available()
{
	if (!load()) return false;
	Display dpy = wl.wl_display_connect(null);
	if (!dpy) return false;
	wl.wl_display_disconnect(dpy);
	return true;
}

// --- Wayland proxy helpers ---

macro Proxy wl_call(Proxy proxy, uint opcode, Interface* iface = null, ...)
{
	return wl.wl_proxy_marshal_flags(proxy, opcode, iface, wl.wl_proxy_get_version(proxy), 0, ...$vaarg);
}

<* Send a destructor request (or destroy client proxy) and clear *proxy to null. *>
fn void wl_destroy(Proxy* proxy, uint opcode = 0)
{
	if (!*proxy) return;
	wl.wl_proxy_marshal_flags(*proxy, opcode, null, wl.wl_proxy_get_version(*proxy), WL_MARSHAL_FLAG_DESTROY);
	*proxy = null;
}

<* Destroy a client-side proxy that has no protocol destructor request, clearing *proxy. *>
fn void wl_proxy_drop(Proxy* proxy)
{
	if (!*proxy) return;
	wl.wl_proxy_destroy(*proxy);
	*proxy = null;
}

fn void surface_commit(Surface surface) => (void)wl_call(surface, WlSurfaceOp.COMMIT);

fn Proxy registry_bind(Registry registry, Interface* iface, uint name, uint version)
{
	return wl.wl_proxy_marshal_flags(registry, WlRegistryOp.BIND, iface, version, 0, name, iface.name, version, null);
}

fn double fixed_to_double(CInt fixed) => (double)fixed / 256.0;

fn void noop_callback(void* a, void* b, void* c, void* d, void* e, void* f) {}

// --- Listener structs ---

alias FnRegistryGlobal = fn void(WaylandWindow*, Registry, uint name, ZString iface, uint ver);
alias FnRegistryRemove = fn void(WaylandWindow*, Registry, uint name);
alias FnShellPing = fn void(WaylandWindow*, Shell, uint serial);
alias FnXdgSurfaceConfigure = fn void(WaylandWindow*, XdgSurface, uint serial);
alias FnXdgToplevelConfigure = fn void(WaylandWindow*, XdgToplevel, CInt w, CInt h, WlArray* states);
alias FnXdgToplevelClose = fn void(WaylandWindow*, XdgToplevel);
alias FnXdgToplevelBounds = fn void(WaylandWindow*, XdgToplevel, CInt w, CInt h);
alias FnXdgToplevelCaps = fn void(WaylandWindow*, XdgToplevel, WlArray* caps);
alias FnSeatCaps = fn void(WaylandWindow*, Seat, uint capabilities);
alias FnSeatName = fn void(WaylandWindow*, Seat, ZString name);
alias FnKbKeymap = fn void(WaylandWindow*, Keyboard, uint format, CInt fd, uint size);
alias FnKbEnter = fn void(WaylandWindow*, Keyboard, uint serial, Surface, WlArray* keys);
alias FnKbLeave = fn void(WaylandWindow*, Keyboard, uint serial, Surface);
alias FnKbKey = fn void(WaylandWindow*, Keyboard, uint serial, uint time, uint key, uint state);
alias FnKbMods = fn void(WaylandWindow*, Keyboard, uint serial, uint dep, uint lat, uint lock, uint group);
alias FnKbRepeat = fn void(WaylandWindow*, Keyboard, CInt rate, CInt delay);
alias FnPtrEnter = fn void(WaylandWindow*, Pointer, uint serial, Surface, CInt x, CInt y);
alias FnPtrLeave = fn void(WaylandWindow*, Pointer, uint serial, Surface);
alias FnPtrMotion = fn void(WaylandWindow*, Pointer, uint time, CInt x, CInt y);
alias FnPtrButton = fn void(WaylandWindow*, Pointer, uint serial, uint time, uint button, uint state);
alias FnPtrAxis = fn void(WaylandWindow*, Pointer, uint time, uint axis, CInt value);
alias FnPtrFrame = fn void(WaylandWindow*, Pointer);
alias FnPtrAxisSource = fn void(WaylandWindow*, Pointer, uint source);
alias FnPtrAxisStep = fn void(WaylandWindow*, Pointer, uint axis, CInt value);
alias FnOutputScale = fn void(WaylandWindow*, Proxy output, CInt factor);
alias FnLockedPointerEvent = fn void(WaylandWindow*, Proxy locked);
alias FnRelativeMotion = fn void(WaylandWindow*, Proxy rel, uint hi, uint lo, CInt dx, CInt dy, CInt dx_raw, CInt dy_raw);

struct RegistryListener @local    { FnRegistryGlobal global; FnRegistryRemove global_remove; }
struct ShellListener @local       { FnShellPing ping; }
struct XdgSurfaceListener @local  { FnXdgSurfaceConfigure configure; }
struct XdgToplevelListener @local { FnXdgToplevelConfigure configure; FnXdgToplevelClose close; FnXdgToplevelBounds bounds; FnXdgToplevelCaps caps; }
struct SeatListener @local        { FnSeatCaps capabilities; FnSeatName name; }
struct KeyboardListener @local    { FnKbKeymap keymap; FnKbEnter enter; FnKbLeave leave; FnKbKey key; FnKbMods modifiers; FnKbRepeat repeat_info; }
struct OutputListener @local      { void* geometry; void* mode; void* done; FnOutputScale scale; void* name; void* description; }
struct LockedPointerListener @local   { FnLockedPointerEvent locked; FnLockedPointerEvent unlocked; }
struct RelativePointerListener @local { FnRelativeMotion relative_motion; }

// Covers wl_pointer up to v8 (wl_seat is capped at v8 in registry_bind).
struct PointerListener @local
{
	FnPtrEnter enter;
	FnPtrLeave leave;
	FnPtrMotion motion;
	FnPtrButton button;
	FnPtrAxis axis;
	FnPtrFrame frame;
	FnPtrAxisSource axis_source;
	void* axis_stop;
	FnPtrAxisStep axis_discrete;
	FnPtrAxisStep axis_value120;
}

struct VkWaylandSurfaceCreateInfo @local
{
	uint s_type;
	void* p_next;
	uint flags;
	Display display;
	Surface surface;
}

<* Wayland window state implementing LinuxBackend. *>
struct WaylandWindow (LinuxBackend)
{
	Display display;
	Registry registry;
	Compositor compositor;
	Surface surface;
	Shell shell;
	Seat seat;
	Keyboard keyboard;
	Pointer pointer;
	Shm shm;
	XdgSurface xdg_surface;
	XdgToplevel top_level;
	Buffer buffer;

	// Borrowed InputState pointer active only during poll(); null otherwise.
	InputState* active_input;
	WaylandScrollFrame pending_scroll;
	float[<2>] mouse_pos;
	bool close_requested;

	uint pointer_serial;
	uint input_serial;
	Proxy cursor_shape_manager;
	Proxy cursor_shape_device;
	XkbInput xkb;

	int buffer_scale;
	Proxy[8] outputs;
	sz output_count;

	Proxy decoration_manager;
	Proxy toplevel_decoration;
	Proxy viewporter;
	Proxy viewport;
	bool resize_preview;
	int surface_width;
	int surface_height;
	int width;
	int height;

	// Self-pipe for waking poll() from another thread (-1 when unopened).
	CInt wake_read;
	CInt wake_write;

	// Pointer lock (pointer-constraints-v1 + relative-pointer-v1).
	Proxy pointer_constraints;
	Proxy relative_pointer_manager;
	Proxy locked_pointer;
	Proxy relative_pointer;
	bool pointer_locked;
	double[<2>] relative_motion;

	// Clipboard and drag-and-drop (wl_data_device).
	Proxy data_device_manager;
	Proxy data_device;
	List {ClipOffer*} offers;
	ClipOffer* selection_offer;
	ClipOffer* dnd_offer;
	Proxy clip_source;
	DString clip_text;
	DString drops;
}

// --- Protocol callbacks ---

fn void on_registry_remove(WaylandWindow* self, Registry registry, uint name) @local {}

fn void on_shell_ping(WaylandWindow* self, Shell shell, uint serial) @local
{
	(void)wl_call(shell, XdgWmBaseOp.PONG, null, serial);
}

fn void on_xdg_surface_configure(WaylandWindow* self, XdgSurface surface, uint serial) @local
{
	(void)wl_call(surface, XdgSurfaceOp.ACK_CONFIGURE, null, serial);
	if (self.resize_preview) surface_commit(self.surface);
}

fn void on_toplevel_close(WaylandWindow* self, XdgToplevel top_level) @local
{
	self.close_requested = true;
	if (self.active_input) self.active_input.close_requested = true;
}

fn void on_toplevel_configure(WaylandWindow* self, XdgToplevel top_level, CInt width, CInt height, WlArray* states)
{
	bool dragging = false;
	if (states && states.data)
	{
		uint[] entries = ((uint*)states.data)[:states.size / uint::size];
		foreach (state : entries)
		{
			if (state == 3) dragging = true; // xdg_toplevel.state.resizing
		}
	}

	if (width > 0) self.surface_width = width;
	if (height > 0) self.surface_height = height;
	self.resize_preview = dragging && self.viewport != null;
	if (!self.resize_preview)
	{
		self.width = self.surface_width;
		self.height = self.surface_height;
	}
	if (self.viewport && self.surface_width > 0 && self.surface_height > 0)
	{
		(void)wl_call(self.viewport, ViewportOp.SET_DESTINATION, null, (CInt)self.surface_width, (CInt)self.surface_height);
	}
	if (self.xdg_surface && self.surface_width > 0 && self.surface_height > 0)
	{
		(void)wl_call(
			self.xdg_surface, XdgSurfaceOp.SET_WINDOW_GEOMETRY, null,
			(CInt)0, (CInt)0, (CInt)self.surface_width, (CInt)self.surface_height
		);
	}
}

fn void on_toplevel_bounds(WaylandWindow* self, XdgToplevel top, CInt w, CInt h) @local {}
fn void on_toplevel_caps(WaylandWindow* self, XdgToplevel top, WlArray* caps) @local {}

fn void on_seat_capabilities(WaylandWindow* self, Seat seat, uint capabilities) @local
{
	uint seat_ver = wl.wl_proxy_get_version(seat);

	if (capabilities & SeatCapability.KEYBOARD)
	{
		if (!self.keyboard)
		{
			self.keyboard = wl.wl_proxy_marshal_flags(seat, WlSeatOp.GET_KEYBOARD, wl.wl_keyboard_interface, seat_ver, 0, null);
			if (self.keyboard) wl.wl_proxy_add_listener(self.keyboard, &keyboard_listener, self);
		}
	}
	else if (self.keyboard)
	{
		if (wl.wl_proxy_get_version(self.keyboard) >= 3) { wl_destroy(&self.keyboard, WlKeyboardOp.RELEASE); }
		else { wl_proxy_drop(&self.keyboard); }
	}

	if (capabilities & SeatCapability.POINTER)
	{
		if (!self.pointer)
		{
			self.pointer = wl.wl_proxy_marshal_flags(seat, WlSeatOp.GET_POINTER, wl.wl_pointer_interface, seat_ver, 0, null);
			if (self.pointer) wl.wl_proxy_add_listener(self.pointer, &pointer_listener, self);
		}
	}
	else if (self.pointer)
	{
		wl_destroy(&self.cursor_shape_device);
		if (wl.wl_proxy_get_version(self.pointer) >= 3) { wl_destroy(&self.pointer, WlPointerOp.RELEASE); }
		else { wl_proxy_drop(&self.pointer); }
	}
}

fn void on_seat_name(WaylandWindow* self, Seat seat, ZString name) @local {}

fn void on_kb_keymap(WaylandWindow* self, Keyboard kb, uint format, CInt fd, uint size) @local
{
	self.xkb.load_keymap_fd(format, fd, size);
}

fn void on_kb_enter(WaylandWindow* self, Keyboard kb, uint serial, Surface surface, WlArray* keys) @local
{
	self.input_serial = serial;
}

fn void on_kb_leave(WaylandWindow* self, Keyboard kb, uint serial, Surface surface) @local
{
	if (self.active_input) self.active_input.release_keys();
}

fn void on_kb_key(WaylandWindow* self, Keyboard kb, uint serial, uint time, uint key, uint state) @local
{
	self.input_serial = serial;
	InputState* input = self.active_input;
	if (!input) return;

	uint scancode = key + 8; // Wayland evdev keycode -> X11 keycode
	bool down = state != 0;
	input.record_key(linux::scancode_to_key(scancode), down);

	if (state == 1)
	{
		if (self.xkb.is_active())
		{
			self.xkb.append_text(scancode, input);
		}
		else
		{
			bool shift = input.keys.is_pressed(LEFT_SHIFT) || input.keys.is_pressed(RIGHT_SHIFT);
			char c = linux::scancode_to_text(scancode, shift);
			if (c != 0) input.append_char(c);
		}
	}
}

fn void on_kb_mods(WaylandWindow* self, Keyboard kb, uint serial, uint dep, uint lat, uint lock, uint group) @local
{
	self.xkb.update_mask(dep, lat, lock, group);
}

fn void on_kb_repeat(WaylandWindow* self, Keyboard kb, CInt rate, CInt delay) @local {}

fn void on_pointer_enter(WaylandWindow* self, Pointer pointer, uint serial, Surface surface, CInt x, CInt y) @local
{
	self.pointer_serial = serial;
}

fn void on_pointer_leave(WaylandWindow* self, Pointer pointer, uint serial, Surface surface) @local {}

fn void on_pointer_motion(WaylandWindow* self, Pointer pointer, uint time, CInt x, CInt y) @local
{
	self.mouse_pos = { (float)fixed_to_double(x), (float)fixed_to_double(y) };
}

fn void on_pointer_button(WaylandWindow* self, Pointer pointer, uint serial, uint time, uint button, uint state) @local
{
	self.input_serial = serial;
	InputState* input = self.active_input;
	if (!input) return;

	bool down = state != 0;
	switch (button)
	{
		case 272: input.record_button(LEFT_MOUSE, down);   // BTN_LEFT
		case 273: input.record_button(RIGHT_MOUSE, down);  // BTN_RIGHT
		case 274: input.record_button(MIDDLE_MOUSE, down); // BTN_MIDDLE
		case 275: input.record_button(MOUSE_4, down);      // BTN_SIDE
		case 276: input.record_button(MOUSE_5, down);      // BTN_EXTRA
		default: break;
	}
}

fn void on_pointer_axis(WaylandWindow* self, Pointer pointer, uint time, uint axis, CInt value) @local
{
	if (value == 0 || !self.active_input) return;
	self.pending_scroll.add_axis(axis, fixed_to_double(value));
	if (wl.wl_proxy_get_version(pointer) < 5)
	{
		self.pending_scroll.flush(self.active_input);
	}
}

fn void on_pointer_frame(WaylandWindow* self, Pointer pointer) @local
{
	if (!self.active_input) return;
	self.pending_scroll.flush(self.active_input);
}

fn void on_pointer_axis_source(WaylandWindow* self, Pointer pointer, uint source) @local
{
	if (!self.active_input) return;
	self.pending_scroll.set_source(source);
}

fn void on_pointer_axis_discrete(WaylandWindow* self, Pointer pointer, uint axis, CInt discrete) @local
{
	if (discrete == 0 || !self.active_input) return;
	self.pending_scroll.add_discrete(axis, discrete);
}

fn void on_pointer_axis_value120(WaylandWindow* self, Pointer pointer, uint axis, CInt value120) @local
{
	if (value120 == 0 || !self.active_input) return;
	self.pending_scroll.add_value120(axis, value120);
}

fn void on_output_scale(WaylandWindow* self, Proxy output, CInt factor) @local
{
	if ((int)factor > self.buffer_scale) self.buffer_scale = (int)factor;
}

fn void on_locked_pointer_locked(WaylandWindow* self, Proxy locked) @local
{
	self.pointer_locked = true;
	if (self.active_input) self.active_input.pointer_locked = true;
}

fn void on_locked_pointer_unlocked(WaylandWindow* self, Proxy locked) @local
{
	self.pointer_locked = false;
	if (self.active_input) self.active_input.pointer_locked = false;
}

fn void on_relative_motion(
	WaylandWindow* self, Proxy rel, uint hi, uint lo, CInt dx, CInt dy, CInt dx_raw, CInt dy_raw
) @local
{
	self.relative_motion += (double[<2>]) { fixed_to_double(dx), fixed_to_double(dy) };
}

fn void on_registry_global(WaylandWindow* self, Registry registry, uint name, ZString iface_name, uint version) @local
{
	String iface = iface_name.str_view();
	switch (iface)
	{
		case "wl_compositor":
			self.compositor = registry_bind(registry, wl.wl_compositor_interface, name, min(version, 4u));
			if (self.compositor)
			{
				self.surface = wl_call(self.compositor, WlCompositorOp.CREATE_SURFACE, wl.wl_surface_interface, null);
			}
		case "xdg_wm_base":
			self.shell = registry_bind(registry, &xdg_wm_base_interface, name, min(version, 6u));
			if (self.shell) wl.wl_proxy_add_listener(self.shell, &shell_listener, self);
		case "wl_shm":
			self.shm = registry_bind(registry, wl.wl_shm_interface, name, 1);
		case "wl_seat":
			// Cap at v8 to match PointerListener's 10 slots (includes axis_value120).
			uint max_seat = min((uint)wl.wl_seat_interface.version, 8u);
			self.seat = registry_bind(registry, wl.wl_seat_interface, name, min(version, max_seat));
			if (self.seat) wl.wl_proxy_add_listener(self.seat, &seat_listener, self);
		case "wl_data_device_manager":
			self.data_device_manager = registry_bind(registry, wl.wl_data_device_manager_interface, name, min(version, 3u));
		case "wp_cursor_shape_manager_v1":
			self.cursor_shape_manager = registry_bind(registry, &wp_cursor_shape_manager_v1_interface, name, 1);
		case "zxdg_decoration_manager_v1":
			self.decoration_manager = registry_bind(registry, &zxdg_decoration_manager_v1_interface, name, 1);
		case "wp_viewporter":
			self.viewporter = registry_bind(registry, &wp_viewporter_interface, name, 1);
		case "zwp_pointer_constraints_v1":
			self.pointer_constraints = registry_bind(registry, &zwp_pointer_constraints_v1_interface, name, 1);
		case "zwp_relative_pointer_manager_v1":
			self.relative_pointer_manager = registry_bind(registry, &zwp_relative_pointer_manager_v1_interface, name, 1);
		case "wl_output":
			if (self.output_count < self.outputs.len)
			{
				Proxy output = registry_bind(registry, wl.wl_output_interface, name, min(version, 4u));
				if (output)
				{
					wl.wl_proxy_add_listener(output, &output_listener, self);
					self.outputs[self.output_count++] = output;
				}
			}
		default:
			break;
	}
}

RegistryListener registry_listener @local          = { &on_registry_global, &on_registry_remove };
ShellListener shell_listener @local                = { &on_shell_ping };
XdgSurfaceListener xdg_surface_listener @local     = { &on_xdg_surface_configure };
XdgToplevelListener xdg_toplevel_listener @local   = { &on_toplevel_configure, &on_toplevel_close, &on_toplevel_bounds, &on_toplevel_caps };
SeatListener seat_listener @local                  = { &on_seat_capabilities, &on_seat_name };
KeyboardListener keyboard_listener @local          = { &on_kb_keymap, &on_kb_enter, &on_kb_leave, &on_kb_key, &on_kb_mods, &on_kb_repeat };
OutputListener output_listener @local              = { &noop_callback, &noop_callback, &noop_callback, &on_output_scale, &noop_callback, &noop_callback };
LockedPointerListener locked_ptr_listener @local   = { &on_locked_pointer_locked, &on_locked_pointer_unlocked };
RelativePointerListener rel_ptr_listener @local    = { &on_relative_motion };
PointerListener pointer_listener @local            = {
	&on_pointer_enter, &on_pointer_leave, &on_pointer_motion, &on_pointer_button,
	&on_pointer_axis, &on_pointer_frame, &on_pointer_axis_source, &noop_callback,
	&on_pointer_axis_discrete, &on_pointer_axis_value120,
};

// --- Lifecycle & LinuxBackend implementation ---

<*
 Connect to the Wayland compositor and create an xdg_toplevel window.

 @param params : "Initial geometry in logical units"
 @param [in] name : "Initial window title and app_id"

 @return? c3w::FAILED_OPENING_WINDOW
*>
fn void? WaylandWindow.create(&self, Params params, String name)
{
	if (!load()) return c3w::FAILED_OPENING_WINDOW~;

	self.wake_read = -1;
	self.wake_write = -1;
	self.buffer_scale = 1;
	self.width = params.width;
	self.height = params.height;
	self.surface_width = params.width;
	self.surface_height = params.height;
	self.offers.init(mem);
	self.clip_text.init(mem);
	self.drops.init(mem);

	defer (catch err) self.free();

	self.display = wl.wl_display_connect(null);
	if (!self.display) return c3w::FAILED_OPENING_WINDOW~;

	CInt[2] wake_fds = { -1, -1 };
	if (linux::pipe2(&wake_fds, linux::O_NONBLOCK | linux::O_CLOEXEC) == 0)
	{
		self.wake_read = wake_fds[0];
		self.wake_write = wake_fds[1];
	}

	self.registry = wl.wl_proxy_marshal_flags(
		self.display, WlDisplayOp.GET_REGISTRY, wl.wl_registry_interface, 1, 0, null
	);
	if (!self.registry) return c3w::FAILED_OPENING_WINDOW~;
	wl.wl_proxy_add_listener(self.registry, &registry_listener, self);
	wl.wl_display_roundtrip(self.display);

	if (!self.surface || !self.shell) return c3w::FAILED_OPENING_WINDOW~;

	self.clipboard_init();
	if (self.viewporter)
	{
		self.viewport = wl_call(self.viewporter, 1, &wp_viewport_interface, null, self.surface);
	}

	// Collect initial wl_output scale events.
	wl.wl_display_roundtrip(self.display);

	if (self.buffer_scale > 1 && wl.wl_proxy_get_version(self.surface) >= 3)
	{
		(void)wl_call(self.surface, WlSurfaceOp.SET_BUFFER_SCALE, null, (CInt)self.buffer_scale);
	}
	else
	{
		self.buffer_scale = 1;
	}

	self.xdg_surface = wl_call(self.shell, XdgWmBaseOp.GET_XDG_SURFACE, &xdg_surface_interface, null, self.surface);
	if (!self.xdg_surface) return c3w::FAILED_OPENING_WINDOW~;
	wl.wl_proxy_add_listener(self.xdg_surface, &xdg_surface_listener, self);

	self.top_level = wl_call(self.xdg_surface, XdgSurfaceOp.GET_TOPLEVEL, &xdg_toplevel_interface, null);
	if (!self.top_level) return c3w::FAILED_OPENING_WINDOW~;
	wl.wl_proxy_add_listener(self.top_level, &xdg_toplevel_listener, self);

	@pool()
	{
		ZString zname = name.zstr_tcopy();
		(void)wl_call(self.top_level, XdgToplevelOp.SET_TITLE, null, zname);
		(void)wl_call(self.top_level, XdgToplevelOp.SET_APP_ID, null, zname);
	};

	if (self.decoration_manager)
	{
		self.toplevel_decoration = wl_call(
			self.decoration_manager, 1, &zxdg_toplevel_decoration_v1_interface, null, self.top_level
		);
		if (self.toplevel_decoration)
		{
			(void)wl_call(self.toplevel_decoration, 1, null, 2u); // server-side decorations
		}
	}

	surface_commit(self.surface);
	wl.wl_display_roundtrip(self.display);

	if (self.shm) self.attach_initial_shm_buffer(params)!;
	surface_commit(self.surface);
}

fn void? WaylandWindow.attach_initial_shm_buffer(&self, Params params)
{
	int buf_w = params.width * self.buffer_scale;
	int buf_h = params.height * self.buffer_scale;
	int stride = buf_w * 4;
	sz buf_size = (sz)stride * (sz)buf_h;

	CInt fd = linux::memfd_create("wl_shm", 0);
	if (fd < 0) return c3w::FAILED_OPENING_WINDOW~;
	defer libc::close(fd);

	if (libc::ftruncate(fd, (Off_t)buf_size) != 0) return c3w::FAILED_OPENING_WINDOW~;

	void* mapped = posix::mmap(null, (usz)buf_size, posix::PROT_READ | posix::PROT_WRITE, posix::MAP_SHARED, fd, 0);
	if (mapped == posix::MAP_FAILED) return c3w::FAILED_OPENING_WINDOW~;
	defer posix::munmap(mapped, (usz)buf_size);

	// Fill opaque black (ARGB8888 little-endian: B=0, G=0, R=0, A=0xFF).
	uint[] pixels = ((uint*)mapped)[:(sz)buf_w * (sz)buf_h];
	foreach (&px : pixels) *px = 0xFF000000;

	ShmPool pool = wl_call(self.shm, WlShmOp.CREATE_POOL, wl.wl_shm_pool_interface, null, fd, (CInt)buf_size);
	if (!pool) return c3w::FAILED_OPENING_WINDOW~;
	defer wl_destroy(&pool, WlShmPoolOp.DESTROY);

	self.buffer = wl_call(
		pool, WlShmPoolOp.CREATE_BUFFER, wl.wl_buffer_interface, null,
		(CInt)0, (CInt)buf_w, (CInt)buf_h, (CInt)stride, WL_SHM_FORMAT_ARGB8888
	);
	if (!self.buffer) return c3w::FAILED_OPENING_WINDOW~;

	(void)wl_call(self.surface, WlSurfaceOp.ATTACH, null, self.buffer, (CInt)0, (CInt)0);
	(void)wl_call(self.surface, WlSurfaceOp.DAMAGE, null, (CInt)0, (CInt)0, (CInt)params.width, (CInt)params.height);
}

fn void WaylandWindow.poll(&self, InputState* input, bool wait) @dynamic
{
	self.relative_motion = { 0, 0 };
	self.active_input = input;
	defer self.active_input = null;

	while (wl.wl_display_prepare_read(self.display) != 0)
	{
		wl.wl_display_dispatch_pending(self.display);
	}
	wl.wl_display_flush(self.display);

	PollFd[2] fds = {
		{ .fd = wl.wl_display_get_fd(self.display), .events = PollEvent.IN },
		{ .fd = self.wake_read, .events = PollEvent.IN },
	};
	uint nfds = self.wake_read >= 0 ? 2 : 1;

	bool ready = linux::poll(&fds[0], nfds, wait ? -1 : 0) > 0;
	if (ready && (fds[0].revents & PollEvent.IN) != 0)
	{
		wl.wl_display_read_events(self.display);
	}
	else
	{
		wl.wl_display_cancel_read(self.display);
	}

	if (self.wake_read >= 0)
	{
		char[64] drain;
		while (libc::read(self.wake_read, &drain[0], drain.len) > 0) {}
	}

	wl.wl_display_dispatch_pending(self.display);

	if (!self.close_requested && ((fds[0].revents & (PollEvent.HUP | PollEvent.ERR)) != 0 || wl.wl_display_get_error(self.display) != 0))
	{
		io::eprintn("c3w: lost the connection to the Wayland compositor");
		self.close_requested = true;
	}

	if (self.close_requested) input.close_requested = true;
	input.pointer_locked = self.pointer_locked;
}

fn void WaylandWindow.wake(&self) @dynamic
{
	if (self.wake_write < 0) return;
	char one = 1;
	(void)libc::write(self.wake_write, &one, 1);
}

fn float[<2>] WaylandWindow.raw_mouse_pos(&self) @dynamic
{
	if (self.resize_preview && self.surface_width > 0 && self.surface_height > 0)
	{
		float[<2>] factor = {
			(float)self.width / (float)self.surface_width,
			(float)self.height / (float)self.surface_height,
		};
		return self.mouse_pos * factor;
	}
	return self.mouse_pos;
}

fn int[<2>] WaylandWindow.size(&self) @dynamic => { self.width, self.height };
fn float WaylandWindow.scale(&self) @dynamic => (float)self.buffer_scale;

fn void WaylandWindow.set_size(&self, int width, int height) @dynamic
{
	if (!self.top_level || width <= 0 || height <= 0) return;
	if (self.xdg_surface)
	{
		(void)wl_call(self.xdg_surface, XdgSurfaceOp.SET_WINDOW_GEOMETRY, null, (CInt)0, (CInt)0, (CInt)width, (CInt)height);
	}
	self.width = width;
	self.height = height;
	self.surface_width = width;
	self.surface_height = height;
	if (self.viewport)
	{
		(void)wl_call(self.viewport, ViewportOp.SET_DESTINATION, null, (CInt)width, (CInt)height);
	}
	surface_commit(self.surface);
}

fn void WaylandWindow.set_title(&self, String title) @dynamic
{
	if (!self.top_level) return;
	@pool()
	{
		(void)wl_call(self.top_level, XdgToplevelOp.SET_TITLE, null, title.zstr_tcopy());
	};
	surface_commit(self.surface);
}

fn void WaylandWindow.set_cursor(&self, CursorShape shape) @dynamic
{
	if (!self.cursor_shape_manager || !self.pointer || self.pointer_serial == 0) return;
	if (!self.cursor_shape_device)
	{
		self.cursor_shape_device = wl_call(
			self.cursor_shape_manager, 1, &wp_cursor_shape_device_v1_interface, null, self.pointer
		);
	}
	if (!self.cursor_shape_device) return;
	(void)wl_call(self.cursor_shape_device, 1, null, self.pointer_serial, WL_CURSORS[shape.ordinal]);
	wl.wl_display_flush(self.display);
}

fn void WaylandWindow.set_fullscreen(&self, InputState* input, bool on) @dynamic
{
	if (!self.top_level) return;
	if (on)
	{
		(void)wl_call(self.top_level, XdgToplevelOp.SET_FULLSCREEN, null, null);
	}
	else
	{
		(void)wl_call(self.top_level, XdgToplevelOp.UNSET_FULLSCREEN);
	}
	surface_commit(self.surface);
	input.is_fullscreen = on;
}

fn void WaylandWindow.maximize(&self) @dynamic
{
	if (!self.top_level) return;
	(void)wl_call(self.top_level, XdgToplevelOp.SET_MAXIMIZED);
	surface_commit(self.surface);
}

fn void WaylandWindow.set_minimized(&self, bool minimized) @dynamic
{
	if (!minimized || !self.top_level) return;
	(void)wl_call(self.top_level, XdgToplevelOp.SET_MINIMIZED);
	surface_commit(self.surface);
}

fn void WaylandWindow.set_pointer_lock(&self, InputState* input, bool locked) @dynamic
{
	if (!locked)
	{
		wl_destroy(&self.relative_pointer);
		wl_destroy(&self.locked_pointer);
		self.pointer_locked = false;
		if (input) input.pointer_locked = false;
		self.relative_motion = { 0, 0 };
		return;
	}

	if (self.locked_pointer || !self.pointer_constraints || !self.relative_pointer_manager || !self.pointer || !self.surface)
	{
		return;
	}

	// Persistent lock (lifetime = 1); compositor confirms via locked event.
	self.locked_pointer = wl_call(
		self.pointer_constraints, 1, &zwp_locked_pointer_v1_interface,
		null, self.surface, self.pointer, null, 1u
	);
	if (!self.locked_pointer) return;
	wl.wl_proxy_add_listener(self.locked_pointer, &locked_ptr_listener, self);

	self.relative_pointer = wl_call(
		self.relative_pointer_manager, 1, &zwp_relative_pointer_v1_interface,
		null, self.pointer
	);
	if (!self.relative_pointer)
	{
		self.set_pointer_lock(input, false);
		return;
	}
	wl.wl_proxy_add_listener(self.relative_pointer, &rel_ptr_listener, self);
	wl.wl_display_flush(self.display);
}

fn float[<2>] WaylandWindow.locked_delta(&self, float[<2>] window_size) @dynamic
{
	// Surface-local +y is down; negate to match bottom-left +y up.
	return { (float)self.relative_motion.x, (float)-self.relative_motion.y };
}

fn VkSurface? WaylandWindow.create_vk_surface(&self, void* vk_instance, VkGetInstanceProcAddrFn get_proc) @dynamic
{
	VkWaylandSurfaceCreateInfo info = {
		.s_type = 1000006000,
		.display = self.display,
		.surface = self.surface,
	};
	return c3w::vk_create_surface(vk_instance, get_proc, "libvulkan.so.1", "vkCreateWaylandSurfaceKHR", &info);
}

fn void WaylandWindow.free(&self) @dynamic
{
	self.set_pointer_lock(null, false);
	wl_destroy(&self.relative_pointer_manager);
	wl_destroy(&self.pointer_constraints);
	wl_destroy(&self.viewport);
	wl_destroy(&self.viewporter);
	wl_destroy(&self.cursor_shape_device);
	wl_destroy(&self.cursor_shape_manager);
	wl_destroy(&self.toplevel_decoration);
	wl_destroy(&self.decoration_manager);

	self.clipboard_free();

	// Destroy role objects before the underlying wl_surface (Wayland protocol order).
	wl_destroy(&self.top_level, XdgToplevelOp.DESTROY);
	wl_destroy(&self.xdg_surface, XdgSurfaceOp.DESTROY);
	wl_destroy(&self.surface, WlSurfaceOp.DESTROY);
	wl_destroy(&self.buffer, WlBufferOp.DESTROY);
	wl_destroy(&self.shell, XdgWmBaseOp.DESTROY);

	if (self.keyboard)
	{
		if (wl.wl_proxy_get_version(self.keyboard) >= 3) { wl_destroy(&self.keyboard, WlKeyboardOp.RELEASE); }
		else { wl_proxy_drop(&self.keyboard); }
	}
	if (self.pointer)
	{
		if (wl.wl_proxy_get_version(self.pointer) >= 3) { wl_destroy(&self.pointer, WlPointerOp.RELEASE); }
		else { wl_proxy_drop(&self.pointer); }
	}
	if (self.seat)
	{
		if (wl.wl_proxy_get_version(self.seat) >= 5) { wl_destroy(&self.seat, WlSeatOp.RELEASE); }
		else { wl_proxy_drop(&self.seat); }
	}

	for (sz i = 0; i < self.output_count; i++) wl_proxy_drop(&self.outputs[i]);
	self.output_count = 0;
	wl_proxy_drop(&self.shm);
	wl_proxy_drop(&self.compositor);
	wl_proxy_drop(&self.registry);

	if (self.wake_read >= 0) { libc::close(self.wake_read); self.wake_read = -1; }
	if (self.wake_write >= 0) { libc::close(self.wake_write); self.wake_write = -1; }
	self.xkb.free();

	if (self.display)
	{
		wl.wl_display_disconnect(self.display);
		self.display = null;
	}
}
