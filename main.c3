<*
 Cross-platform window, input, clipboard, drop, and Vulkan surface library.

 ```c3
 import c3w;

 c3w::Window win = c3w::new({ .width = 900, .height = 600 }, "App")!!;
 defer win.free();

 while (!win.should_close())
 {
 	c3w::KeyState keys = win.poll();
 	if (keys.is_pressed(ESCAPE)) break;
 }
 ```
*>
module c3w;
import std::collections::enumset, std::collections::list;

<* Force the X11 display backend on Linux (`-D X11`). *>
$featdef X11;

<* Force the Wayland display backend on Linux (`-D WAYLAND`). *>
$featdef WAYLAND;

<* Failure modes for window and surface creation. *>
excuse FAILED_OPENING_WINDOW, SURFACE_CREATION_FAILED;

<* Initial window geometry, in logical units (drawable/content size). *>
struct Params
{
	int x;
	int y;
	<* Must be positive. *>
	int width;
	<* Must be positive. *>
	int height;
}

<* Pointer cursor shapes settable via Window.set_cursor. *>
enum CursorShape : char
{
	ARROW,
	POINTING_HAND,
	IBEAM,
	CROSSHAIR,
	OPEN_HAND,
	CLOSED_HAND,
	RESIZE_H,
	RESIZE_V,
}

<*
 Platform-neutral key and mouse-button identifiers.

 `code` is the Linux/X11 keycode (evdev + 8) for keyboard keys, and `0` for
 `EMPTY_KEY` and mouse buttons (which have no X11 keycode).
*>
enum EventKey : char (uint code)
{
	EMPTY_KEY         { 0 },
	// Letters
	A                 { 38 },
	B                 { 56 },
	C                 { 54 },
	D                 { 40 },
	E                 { 26 },
	F                 { 41 },
	G                 { 42 },
	H                 { 43 },
	I                 { 31 },
	J                 { 44 },
	K                 { 45 },
	L                 { 46 },
	M                 { 58 },
	N                 { 57 },
	O                 { 32 },
	P                 { 33 },
	Q                 { 24 },
	R                 { 27 },
	S                 { 39 },
	T                 { 28 },
	U                 { 30 },
	V                 { 55 },
	W                 { 25 },
	X                 { 53 },
	Y                 { 29 },
	Z                 { 52 },
	// Number row
	KEY_0             { 19 },
	KEY_1             { 10 },
	KEY_2             { 11 },
	KEY_3             { 12 },
	KEY_4             { 13 },
	KEY_5             { 14 },
	KEY_6             { 15 },
	KEY_7             { 16 },
	KEY_8             { 17 },
	KEY_9             { 18 },
	// Special keys
	ESCAPE            { 9 },
	RETURN            { 36 },
	SPACE             { 65 },
	DELETE            { 119 },
	TAB               { 23 },
	BACKSPACE         { 22 },
	INSERT            { 118 },
	CAPS_LOCK         { 66 },
	// Modifier keys
	LEFT_SHIFT        { 50 },
	RIGHT_SHIFT       { 62 },
	LEFT_CTRL         { 37 },
	RIGHT_CTRL        { 105 },
	LEFT_ALT          { 64 },
	RIGHT_ALT         { 108 },
	LEFT_SUPER        { 133 },
	RIGHT_SUPER       { 134 },
	MENU              { 135 },
	// Arrow keys
	LEFT_ARROW        { 113 },
	RIGHT_ARROW       { 114 },
	UP_ARROW          { 111 },
	DOWN_ARROW        { 116 },
	// Numpad
	NUMLOCK           { 77 },
	NUM_0             { 90 },
	NUM_1             { 87 },
	NUM_2             { 88 },
	NUM_3             { 89 },
	NUM_4             { 83 },
	NUM_5             { 84 },
	NUM_6             { 85 },
	NUM_7             { 79 },
	NUM_8             { 80 },
	NUM_9             { 81 },
	KP_RETURN         { 104 },
	KP_ADD            { 86 },
	KP_SUBTRACT       { 82 },
	KP_MULTIPLY       { 63 },
	KP_DIVIDE         { 106 },
	KP_DECIMAL        { 91 },
	// Function keys
	F1                { 67 },
	F2                { 68 },
	F3                { 69 },
	F4                { 70 },
	F5                { 71 },
	F6                { 72 },
	F7                { 73 },
	F8                { 74 },
	F9                { 75 },
	F10               { 76 },
	F11               { 95 },
	F12               { 96 },
	F13               { 191 },
	F14               { 192 },
	F15               { 193 },
	F16               { 194 },
	F17               { 195 },
	F18               { 196 },
	F19               { 197 },
	F20               { 198 },
	// Navigation
	HOME              { 110 },
	END               { 115 },
	PAGE_UP           { 112 },
	PAGE_DOWN         { 117 },
	// Punctuation and symbols
	MINUS             { 20 },
	EQUALS            { 21 },
	LEFT_BRACKET      { 34 },
	RIGHT_BRACKET     { 35 },
	BACKSLASH         { 51 },
	SEMICOLON         { 47 },
	APOSTROPHE        { 48 },
	GRAVE             { 49 },
	COMMA             { 59 },
	PERIOD_KEY        { 60 },
	SLASH_KEY         { 61 },
	// Lock keys
	SCROLL_LOCK       { 78 },
	PAUSE             { 127 },
	PRINT_SCREEN      { 107 },
	// Mouse buttons
	LEFT_MOUSE        { 0 },
	RIGHT_MOUSE       { 0 },
	MIDDLE_MOUSE      { 0 },
	MOUSE_SCROLL_UP   { 0 },
	MOUSE_SCROLL_DOWN { 0 },
	MOUSE_4           { 0 },
	MOUSE_5           { 0 },
}

<* Whether this EventKey identifies a mouse button or wheel direction. *>
fn bool EventKey.is_mouse(self)
{
	switch (self)
	{
		case LEFT_MOUSE:
		case RIGHT_MOUSE:
		case MIDDLE_MOUSE:
		case MOUSE_SCROLL_UP:
		case MOUSE_SCROLL_DOWN:
		case MOUSE_4:
		case MOUSE_5:
			return true;
		default:
			return false;
	}
}

<* Kind of transition recorded in EventLog. *>
enum EventType : char
{
	KEY_PRESSED,
	KEY_RELEASED,
	MOUSE_PRESSED,
	MOUSE_RELEASED,
}

<* One key or mouse-button transition drained during a poll(). *>
struct Event
{
	EventType type;
	EventKey key;
}

<* Maximum transitions retained per poll(); older events are kept if exceeded. *>
const sz MAX_EVENT_LOG = 512;

alias EventList @private = List {Event};

<*
 Bounded, ordered queue of transitions drained during the last poll().

 Complements KeyState: KeyState answers what is held now, while EventLog
 preserves sub-frame press+release edges that cancel out in the latch.
*>
struct EventLog
{
	EventList list;
}

<*
 Initialize the log with an allocator (allocates nothing until the first push).

 @param [&inout] allocator : "Allocator for event storage"
*>
fn void EventLog.init(&self, Allocator allocator)
{
	self.list.init(allocator, 0);
}

<* Release event storage. *>
fn void EventLog.free(&self) => self.list.free();

<* Empty the log for a new poll. *>
fn void EventLog.clear(&self) => self.list.clear();

<* Number of recorded transitions. *>
fn sz EventLog.len(&self) => self.list.len();

<*
 Append one transition, silently dropping if key is EMPTY_KEY or the log is full.

 @param type : "Transition direction and device"
 @param key : "The key or mouse button"
*>
fn void EventLog.push(&self, EventType type, EventKey key)
{
	if (key == EMPTY_KEY || self.list.len() >= MAX_EVENT_LOG) return;
	self.list.push({ .type = type, .key = key });
}

<*
 Record a keyboard transition.

 @param key : "The key"
 @param down : "True on press, false on release"
*>
fn void EventLog.push_key(&self, EventKey key, bool down)
{
	self.push(down ? KEY_PRESSED : KEY_RELEASED, key);
}

<*
 Record a mouse-button transition.

 @param key : "The button"
 @param down : "True on press, false on release"
*>
fn void EventLog.push_button(&self, EventKey key, bool down)
{
	self.push(down ? MOUSE_PRESSED : MOUSE_RELEASED, key);
}

<* Borrowed view of transitions recorded during the last poll(). *>
fn Event[] EventLog.view(&self) => self.list.array_view();

alias KeyBits @private = EnumSet {EventKey};

<*
 Latched state of every key and mouse button, one bit per EventKey.

 Value type with zero heap allocation: safe to copy, pass, and return from poll().
*>
struct KeyState
{
	inline KeyBits bits;
}

<*
 Check whether a key or mouse button is currently latched down.

 @param key : "The key or button to query"

 @return "True while held"
*>
fn bool KeyState.is_pressed(self, EventKey key) => self.bits.has(key);

<*
 Latch or clear a key or mouse button.

 @param key : "The key or button to update"
 @param down : "True to set, false to clear"
*>
fn void KeyState.set(&self, EventKey key, bool down)
{
	if (key == EMPTY_KEY) return;
	if (down)
	{
		self.bits.add(key);
	}
	else
	{
		self.bits.remove(key);
	}
}

<*
 Release every held keyboard key, for a window that lost keyboard focus.

 Mouse buttons stay untouched because the pointer has its own focus.

 @param [&inout] log : "Receives a KEY_RELEASED transition for each key released"
*>
fn void KeyState.release_keys(&self, EventLog* log)
{
	foreach (key : EventKey::values)
	{
		if (key.is_mouse() || !self.bits.has(key)) continue;
		self.bits.remove(key);
		log.push_key(key, false);
	}
}

<*
 Iterate every currently pressed key or button in enum order.
*>
macro void KeyState.@each(self; @body(EventKey key))
{
	foreach (key : EventKey::values)
	{
		if (self.bits.has(key)) @body(key);
	}
}

<*
 Platform-neutral input and window state shared by all backends.

 Owned by Window; backends write transitions into it during poll().
*>
struct InputState
{
	<* Allocator used for dynamic text buffers. *>
	Allocator allocator;
	<* Latched keys and mouse buttons. *>
	KeyState keys;
	<* Ordered transitions drained during the last poll(). *>
	EventLog event_log;
	<* UTF-8 text typed during the last poll(). Owned by allocator. *>
	DString text;
	<* Vertical scroll delta over the last poll() (+ = up / away). *>
	double scroll_y;
	<* Horizontal scroll delta over the last poll() (+ = right). *>
	double scroll_x;
	<* True when the last poll()'s scroll came from a continuous device (trackpad). *>
	bool scroll_precise;
	<* Pointer movement over the last poll() in logical units (+x right, +y up). *>
	float[<2>] mouse_delta;
	<* Previous cursor position for unlocked delta differencing. *>
	float[<2>] last_mouse;
	bool has_last_mouse;
	bool close_requested;
	bool pointer_locked;
	bool is_fullscreen;
	<* In-process clipboard fallback for backends without OS clipboard wiring. *>
	DString local_clipboard;
}

<*
 Initialize owned buffers using allocator. Call free() when done.

 @param [&inout] allocator : "Allocator for typed text and fallback clipboard"
*>
fn void InputState.init(&self, Allocator allocator)
{
	self.allocator = allocator;
	self.event_log.init(allocator);
}

<* Release owned text, event log, and clipboard buffers. *>
fn void InputState.free(&self)
{
	self.event_log.free();
	self.text.free();
	self.local_clipboard.free();
}

<* Reset per-frame accumulators at the start of poll(); latched keys persist. *>
fn void InputState.begin_frame(&self)
{
	self.keys.set(MOUSE_SCROLL_UP, false);
	self.keys.set(MOUSE_SCROLL_DOWN, false);
	self.scroll_y = 0;
	self.scroll_x = 0;
	self.scroll_precise = false;
	self.mouse_delta = { 0, 0 };
	self.text.clear();
	self.event_log.clear();
}

<*
 Latch a keyboard key and append its transition to the log.

 @param key : "Key identifier; EMPTY_KEY is ignored"
 @param down : "True on press, false on release"
*>
fn void InputState.record_key(&self, EventKey key, bool down)
{
	if (key == EMPTY_KEY) return;
	self.keys.set(key, down);
	self.event_log.push_key(key, down);
}

<*
 Latch a mouse button and append its transition to the log.

 @param button : "Button identifier; EMPTY_KEY is ignored"
 @param down : "True on press, false on release"
*>
fn void InputState.record_button(&self, EventKey button, bool down)
{
	if (button == EMPTY_KEY) return;
	self.keys.set(button, down);
	self.event_log.push_button(button, down);
}

<*
 Accumulate scroll deltas (+x right, +y up) and latch scroll direction keys.

 @param dx : "Horizontal delta (+ = right)"
 @param dy : "Vertical delta (+ = up / away)"
 @param precise : "True for continuous/trackpad input"
*>
fn void InputState.record_scroll(&self, double dx, double dy, bool precise = false)
{
	self.scroll_x += dx;
	self.scroll_y += dy;
	if (precise) self.scroll_precise = true;
	if (dy > 0)
	{
		self.keys.set(MOUSE_SCROLL_UP, true);
	}
	else if (dy < 0)
	{
		self.keys.set(MOUSE_SCROLL_DOWN, true);
	}
}

<* Release all held keyboard keys (e.g. on focus loss) and log each release. *>
fn void InputState.release_keys(&self) => self.keys.release_keys(&self.event_log);

<* Append one ASCII/UTF-8 byte to this frame's typed text buffer. *>
fn void InputState.append_char(&self, char c)
{
	if (!self.text) self.text.init(self.allocator ?: mem);
	self.text.append_char(c);
}

<* Append one Unicode code point as UTF-8 to this frame's typed text buffer. *>
fn void InputState.append_char32(&self, Char32 c)
{
	if (!self.text) self.text.init(self.allocator ?: mem);
	self.text.append_char32(c);
}

<*
 Append a UTF-8 slice to this frame's typed text buffer.

 @param [in] s : "UTF-8 bytes to append"
*>
fn void InputState.append_text(&self, String s)
{
	if (s.len == 0) return;
	if (!self.text) self.text.init(self.allocator ?: mem);
	self.text.append(s);
}

<*
 Update mouse_delta by differencing pos against the previous reading.

 @param pos : "Current window-relative pointer position (bottom-left origin)"
*>
fn void InputState.track_mouse_delta(&self, float[<2>] pos)
{
	self.mouse_delta = self.has_last_mouse ? pos - self.last_mouse : (float[<2>]) { 0, 0 };
	self.last_mouse = pos;
	self.has_last_mouse = true;
}

<*
 Record the cursor position without emitting a delta on the next unlocked frame.

 @param pos : "Current window-relative pointer position"
*>
fn void InputState.seed_mouse(&self, float[<2>] pos)
{
	self.last_mouse = pos;
	self.has_last_mouse = true;
}

<* Drop the remembered cursor position so the next frame reports a zero delta. *>
fn void InputState.reset_mouse_tracking(&self)
{
	self.has_last_mouse = false;
}

<*
 Store text in the in-process fallback clipboard.

 @param [in] text : "UTF-8 text to store"
*>
fn void InputState.set_local_clipboard(&self, String text)
{
	if (!self.local_clipboard) self.local_clipboard.init(self.allocator ?: mem);
	self.local_clipboard.clear();
	self.local_clipboard.append(text);
}

<*
 Copy text out of the in-process fallback clipboard.

 @param [&inout] allocator : "Allocator for the returned copy"

 @return "Copied text, or empty slice if nothing is stored. Caller frees with String.free(allocator)"
*>
fn String InputState.local_clipboard_copy(&self, Allocator allocator)
{
	String view = self.local_clipboard.str_view();
	if (view.len == 0) return {};
	return view.copy(allocator);
}

<* Opaque VkSurfaceKHR handle. *>
alias VkSurface = void*;

<* Caller-supplied vkGetInstanceProcAddr for statically linked Vulkan loaders. *>
alias VkGetInstanceProcAddrFn = fn void*(void*, char*);

<* Signature of vkCreate*SurfaceKHR. *>
alias VkCreateSurfaceFn = fn int(void*, void*, void*, void*);

<* Cross-platform window handle. Open with c3w::new() and release with free(). *>
struct Window
{
	<* Shared input state updated by poll(). *>
	InputState input;
	<* Current logical content width. *>
	float width;
	<* Current logical content height. *>
	float height;
	<* Platform-specific backend state. *>
	PlatformWindow platform;
}

<*
 Open a new window.

 @param params : "Initial position and logical content size"
 @param [in] name : "Window title (UTF-8)"
 @require params.width > 0 && params.height > 0 : "Window dimensions must be positive"

 @return "An open Window; caller must release it with free()"
 @return? FAILED_OPENING_WINDOW
*>
fn Window? new(Params params, String name)
{
	Window win = {
		.width = (float)params.width,
		.height = (float)params.height,
	};
	win.input.init(mem);
	defer (catch err) win.input.free();

	win.platform.open(params, name)!;
	return win;
}

<* Release all OS window resources and owned input buffers. *>
fn void Window.free(&self)
{
	self.set_pointer_lock(false);
	self.platform.free();
	self.input.free();
}

<* Refresh Window.width and Window.height from the platform backend's current size. *>
fn void Window.refresh_size(&self)
{
	$if $defined(self.platform.size()):
		int[<2>] dims = self.platform.size();
		if (dims.x > 0) self.width = (float)dims.x;
		if (dims.y > 0) self.height = (float)dims.y;
	$endif
}

<*
 Drain pending OS events and return the current latched key state.

 @param wait : "When true, block until an event or wake() arrives before draining"

 @return "Snapshot of latched keys and mouse buttons"
*>
fn KeyState Window.poll(&self, bool wait = false)
{
	self.input.begin_frame();
	self.platform.poll(&self.input, wait);
	self.refresh_size();

	$switch:
		$case $defined(self.platform.finish_mouse(&self.input, { self.width, self.height })):
			self.platform.finish_mouse(&self.input, { self.width, self.height });
		$case $defined(self.platform.mouse_pos(self.height)):
			self.input.track_mouse_delta(self.mouse_pos());
	$endswitch

	return self.input.keys;
}

<* Wake a parked poll(wait: true) from any thread. *>
fn void Window.wake(&self)
{
	$if $defined(self.platform.wake()):
		self.platform.wake();
	$endif
}

<* Current latched key and mouse-button state without polling. *>
fn KeyState Window.keys(&self) => self.input.keys;

<* Borrowed slice of key and button transitions drained by the last poll(). *>
fn Event[] Window.events(&self) => self.input.event_log.view();

<*
 Current window-relative pointer position in logical units, bottom-left origin (+y up).

 @return "Pointer position in logical units"
*>
fn float[<2>] Window.mouse_pos(&self)
{
	$if $defined(self.platform.mouse_pos(self.height)):
		return self.platform.mouse_pos(self.height);
	$else
		return { 0, 0 };
	$endif
}

<* Pointer movement over the last poll() in logical units (+x right, +y up). *>
fn float[<2>] Window.mouse_delta(&self) => self.input.mouse_delta;

<*
 Request pointer lock (hidden cursor, unbounded relative deltas) or release it.

 Read pointer_locked() to check whether the platform granted the lock.

 @param locked : "True to lock, false to unlock"
*>
fn void Window.set_pointer_lock(&self, bool locked)
{
	$if $defined(self.platform.set_pointer_lock(&self.input, locked)):
		self.platform.set_pointer_lock(&self.input, locked);
	$endif
}

<* Whether the pointer is currently locked. *>
fn bool Window.pointer_locked(&self) => self.input.pointer_locked;

<*
 Accumulated vertical scroll delta over the last poll() (+ = up / away).

 Reports wheel notches (fractional for high-resolution wheels) when scroll_precise()
 is false, or surface points when scroll_precise() is true.
*>
fn float Window.scroll(&self) => (float)self.input.scroll_y;

<*
 Accumulated horizontal scroll delta over the last poll() (+ = right).

 Reports wheel notches (fractional for high-resolution wheels) when scroll_precise()
 is false, or surface points when scroll_precise() is true.
*>
fn float Window.scroll_x(&self) => (float)self.input.scroll_x;

<* Whether the last poll()'s scroll came from a continuous device (surface points) rather than a wheel (notches). *>
fn bool Window.scroll_precise(&self) => self.input.scroll_precise;

<* UTF-8 text typed during the last poll(). Borrowed: valid until the next poll(). *>
fn String Window.text(&self) => self.input.text.str_view();

<* Framebuffer pixels per logical window unit (1.0 on standard-density displays). *>
fn float Window.scale(&self)
{
	$if $defined(self.platform.scale()):
		return self.platform.scale();
	$else
		return 1.0;
	$endif
}

<* True once the user or display server has requested the window to close. *>
fn bool Window.should_close(&self) => self.input.close_requested;

<*
 Set the pointer cursor shape.

 @param shape : "Cursor shape to display while unlocked"
*>
fn void Window.set_cursor(&self, CursorShape shape)
{
	$if $defined(self.platform.set_cursor(shape)):
		self.platform.set_cursor(shape);
	$endif
}

<*
 Request a new logical content size.

 Platforms may adjust or refuse the request; read Window.width/height after poll().

 @param width : "Desired logical width"
 @param height : "Desired logical height"
 @require width > 0 && height > 0 : "Window dimensions must be positive"
*>
fn void Window.set_size(&self, int width, int height)
{
	$if $defined(self.platform.set_size(width, height)):
		self.platform.set_size(width, height);
	$else
		self.width = (float)width;
		self.height = (float)height;
	$endif
}

<*
 Rename the window's title bar.

 @param [in] title : "UTF-8 title"
*>
fn void Window.set_title(&self, String title)
{
	$if $defined(self.platform.set_title(title)):
		self.platform.set_title(title);
	$endif
}

<* Whether the window is currently fullscreen. *>
fn bool Window.fullscreen(&self)
{
	$if $defined(self.platform.fullscreen()):
		return self.platform.fullscreen();
	$else
		return self.input.is_fullscreen;
	$endif
}

<*
 Request entering or leaving fullscreen.

 @param on : "True for fullscreen, false for windowed"
*>
fn void Window.set_fullscreen(&self, bool on)
{
	$if $defined(self.platform.set_fullscreen(&self.input, on)):
		self.platform.set_fullscreen(&self.input, on);
	$endif
}

<* Request maximizing the window while keeping normal window chrome. *>
fn void Window.maximize(&self)
{
	$if $defined(self.platform.maximize()):
		self.platform.maximize();
	$endif
}

<*
 Minimize or restore the window.

 Restoring is a no-op on Wayland (xdg-shell has no un-minimize request) and WASM.

 @param minimized : "True to minimize, false to restore"
*>
fn void Window.set_minimized(&self, bool minimized)
{
	$if $defined(self.platform.set_minimized(minimized)):
		self.platform.set_minimized(minimized);
	$endif
}

<*
 Copy UTF-8 text to the clipboard.

 @param [in] text : "UTF-8 text to place on the clipboard"
*>
fn void Window.set_clipboard(&self, String text)
{
	$if $defined(self.platform.set_clipboard(text)):
		self.platform.set_clipboard(text);
	$else
		self.input.set_local_clipboard(text);
	$endif
}

<*
 Read UTF-8 text from the clipboard, allocated with allocator.

 @param [&inout] allocator : "Allocator for the returned text"

 @return "Clipboard text, or empty slice if none. Caller frees with String.free(allocator)"
*>
fn String Window.clipboard(&self, Allocator allocator)
{
	$if $defined(self.platform.clipboard(allocator)):
		return self.platform.clipboard(allocator);
	$else
		return self.input.local_clipboard_copy(allocator);
	$endif
}

<*
 Take local file paths dropped onto the window since the last call, one per line.

 @param [&inout] allocator : "Allocator for the returned paths"

 @return "Newline-separated local paths, or empty slice if none. Caller frees with String.free(allocator)"
*>
fn String Window.take_drops(&self, Allocator allocator)
{
	$if $defined(self.platform.take_drops(allocator)):
		return self.platform.take_drops(allocator);
	$else
		return {};
	$endif
}

<*
 Create a Vulkan surface (VkSurfaceKHR) for this window.

 Pass vkGetInstanceProcAddr when Vulkan is statically linked so hidden symbols
 can be resolved; leave null to load the system Vulkan loader dynamically.

 @param [&in] vk_instance : "Valid VkInstance handle"
 @param get_instance_proc_addr : "Optional vkGetInstanceProcAddr pointer"

 @return "Created VkSurfaceKHR handle"
 @return? SURFACE_CREATION_FAILED
*>
fn VkSurface? Window.create_vk_surface(&self, void* vk_instance, VkGetInstanceProcAddrFn get_instance_proc_addr = null)
{
	$if $defined(self.platform.create_vk_surface(vk_instance, get_instance_proc_addr)):
		return self.platform.create_vk_surface(vk_instance, get_instance_proc_addr);
	$else
		return SURFACE_CREATION_FAILED~;
	$endif
}

// ============================================================================
// Shared dynamic-loading and Vulkan surface helpers (POSIX & Win32)
// ============================================================================
module c3w @feat(POSIX | WIN32);
import std::os;

<*
 Resolve a single dynamic symbol into a typed pointer variable, returning false if missing.

 @param #dst : "Assignable function or data pointer"
 @param lib : "Open library handle"
 @param name : "Exported C symbol name"

 @return "True when the symbol resolved non-null"
*>
macro bool @load_sym(#dst, DylibHandle lib, ZString name)
{
	void* sym = os::dlsym(lib, name);
	if (sym == null) return false;
	#dst = ($Typeof(#dst))sym;
	return true;
}

<*
 Resolve every field of an API struct from an open dynamic library.

 Each field name must match its exported C symbol name. Returns false if any
 required symbol is missing.

 @param api : "Pointer to struct of function or data pointers"
 @param lib : "Open library handle"
 @require $Typeof(*api)::kind == TypeKind.STRUCT : "api must point to a struct"

 @return "True when every symbol resolved non-null"
*>
macro bool load_symbols(api, DylibHandle lib)
{
	void* sym;
	$foreach $m : $Typeof(*api)::members:
		sym = os::dlsym(lib, $m.name);
		if (sym == null) return false;
		api.$m = ($Typefrom($m.type))sym;
	$endforeach
	return true;
}

<*
 Shared Vulkan surface creation helper used by POSIX and Win32 backends.

 @param [&in] vk_instance : "Valid VkInstance handle"
 @param get_proc : "Optional vkGetInstanceProcAddr"
 @param lib_name : "System Vulkan loader library name"
 @param proc_name : "Platform surface creation symbol name"
 @param [&in] create_info : "Pointer to platform Vk*SurfaceCreateInfoKHR struct"

 @return "Created VkSurfaceKHR handle"
 @return? SURFACE_CREATION_FAILED
*>
fn VkSurface? vk_create_surface(
	void* vk_instance,
	VkGetInstanceProcAddrFn get_proc,
	ZString lib_name,
	ZString proc_name,
	void* create_info
)
{
	VkCreateSurfaceFn create_fn = null;
	DylibHandle vk_lib = null;
	defer vk_lib.close();

	if (get_proc != null)
	{
		create_fn = (VkCreateSurfaceFn)get_proc(vk_instance, proc_name);
	}
	if (create_fn == null)
	{
		vk_lib = os::dlopen_try(lib_name) ?? SURFACE_CREATION_FAILED~!;
		create_fn = (VkCreateSurfaceFn)os::dlsym(vk_lib, proc_name);
		if (create_fn == null) return SURFACE_CREATION_FAILED~;
	}

	VkSurface surface = null;
	if (create_fn(vk_instance, create_info, null, &surface) != 0) return SURFACE_CREATION_FAILED~;
	return surface;
}

// ============================================================================
// Platform backend bindings
// ============================================================================
module c3w @feat(LINUX);
import c3w::linux;

alias PlatformWindow @private = linux::LinuxWindow;
alias BackendType = linux::BackendType;

<* Return which Linux display server backend is active for this window. *>
fn BackendType Window.backend(&self) => self.platform.backend_kind;

module c3w @feat(DARWIN);
import c3w::darwin;

alias PlatformWindow @private = darwin::DarwinWindow;

module c3w @feat(WIN32);
import c3w::win32_backend;

alias PlatformWindow @private = win32_backend::Win32Window;

module c3w @feat(WASM);
import c3w::wasm;

alias PlatformWindow @private = wasm::WasmWindow;

module c3w @feat(ANDROID);
import c3w::android;

alias PlatformWindow @private = android::AndroidWindow;
