<*
 macOS (Cocoa / AppKit / CoreGraphics / Metal) window backend.

 Built directly on C3's std::os::darwin and std::os::macos bindings (objc::send,
 objc::@autoreleasepool, macos::NSEventType, cg::CGRect/CGPoint).
*>
module c3w::darwin @feat(DARWIN);
import c3w, std::math;
import std::os::darwin, std::os::darwin::objc, std::os::macos, std::os::macos::cg;

// Correctly typed class_addIvar (std::os::darwin::objc declares size as int).
extern fn bool class_add_ivar(ObjClass cls, ZString name, usz size, char alignment, ZString types) @cname("class_addIvar") @local;

// Deprecated since 10.6, still the only way to disable the 250 ms post-warp
// suppression interval without creating an event source per warp.
extern fn CInt cg_set_suppression_interval(double seconds) @cname("CGSetLocalEventsSuppressionInterval") @local;

struct VkMetalSurfaceCreateInfo @local
{
	uint s_type;
	void* p_next;
	uint flags;
	void* p_layer;
}

// Device-dependent modifier bits from NSEvent.modifierFlags (distinguishes left/right).
constset NxModFlag : inline NSUInteger
{
	LCTRL       = 0x0000_0001,
	RCTRL       = 0x0000_2000,
	LSHIFT      = 0x0000_0002,
	RSHIFT      = 0x0000_0004,
	LCMD        = 0x0000_0008,
	RCMD        = 0x0000_0010,
	LALT        = 0x0000_0020,
	RALT        = 0x0000_0040,
	ALPHA_SHIFT = 0x0001_0000,
}

const NSUInteger NS_DRAG_OPERATION_NONE @local = 0;
const NSUInteger NS_DRAG_OPERATION_COPY @local = 1;
const String PASTEBOARD_TYPE_FILE_URL @local   = "public.file-url";

// Heap-allocated per-window state shared with C3WWindowDelegate and C3WContentView.
struct WindowState @local
{
	bool close_requested;
	DString drops;
}

<* macOS Cocoa window state. Owned by c3w::Window. *>
struct DarwinWindow
{
	ObjId app;
	ObjId window;
	ObjId view;
	ObjId layer;
	ObjId delegate;
	<* Shared with Objective-C delegate and content view; owned by DarwinWindow. *>
	WindowState* state;
}

// --- ObjC delegate and content view callbacks ---

fn char on_window_should_close(ObjId self, ObjSel cmd, ObjId sender) @local
{
	void* ptr = null;
	self.get_ivar("c3wState", &ptr);
	if (ptr) ((WindowState*)ptr).close_requested = true;
	return 1;
}

fn char accepts_first_responder(ObjId self, ObjSel cmd) @local => 1;

// Swallow key events on the responder chain so AppKit does not beep (NSBeep);
// poll() has already drained and processed them before dispatching to NSApp.
fn void swallow_key(ObjId self, ObjSel cmd, ObjId event) @local {}

// -[NSDraggingDestination draggingEntered:] and draggingUpdated: — accept copy
// when the drag's pasteboard carries at least one file URL.
fn NSUInteger on_dragging_entered(ObjId self, ObjSel cmd, ObjId sender) @local
{
	if (!sender) return NS_DRAG_OPERATION_NONE;
	ObjId pb = sender.send(ObjId, "draggingPasteboard");
	if (!pb) return NS_DRAG_OPERATION_NONE;
	ObjId items = pb.send(ObjId, "pasteboardItems");
	if (!items) return NS_DRAG_OPERATION_NONE;

	ObjId file_type = PASTEBOARD_TYPE_FILE_URL.to_nsstring();
	NSUInteger count = items.send(NSUInteger, "count");
	for (NSUInteger i = 0; i < count; i++)
	{
		ObjId item = items.send(ObjId, "objectAtIndex:", i);
		if (item && item.send(ObjId, "stringForType:", file_type))
		{
			return NS_DRAG_OPERATION_COPY;
		}
	}
	return NS_DRAG_OPERATION_NONE;
}

// -[NSDraggingDestination performDragOperation:] — resolve every dropped file
// URL (including Finder's file:///.file/id=... reference URLs) to a POSIX path.
fn char on_perform_drag(ObjId self, ObjSel cmd, ObjId sender) @local
{
	if (!sender) return 0;
	void* ptr = null;
	self.get_ivar("c3wState", &ptr);
	WindowState* state = (WindowState*)ptr;
	if (!state) return 0;

	ObjId pb = sender.send(ObjId, "draggingPasteboard");
	if (!pb) return 0;
	ObjId items = pb.send(ObjId, "pasteboardItems");
	if (!items) return 0;
	ObjClass url_cls = objc::@class("NSURL");
	if (!url_cls) return 0;

	ObjId file_type = PASTEBOARD_TYPE_FILE_URL.to_nsstring();
	NSUInteger count = items.send(NSUInteger, "count");
	bool took = false;
	for (NSUInteger i = 0; i < count; i++)
	{
		ObjId item = items.send(ObjId, "objectAtIndex:", i);
		if (!item) continue;
		ObjId url_str = item.send(ObjId, "stringForType:", file_type);
		if (!url_str) continue;
		ObjId url = url_cls.send(ObjId, "URLWithString:", url_str);
		if (!url) continue;
		ObjId file_url = url.send(ObjId, "filePathURL");
		if (!file_url) file_url = url;
		if (file_url.send(char, "isFileURL") == 0) continue;
		ObjId path_str = file_url.send(ObjId, "path");
		if (!path_str) continue;
		ZString utf8 = darwin::string_to_zstr(path_str);
		if (!utf8 || utf8[0] == 0) continue;
		state.drops.append(utf8.str_view());
		state.drops.append_char('\n');
		took = true;
	}
	return took ? 1 : 0;
}

fn ObjClass ensure_delegate_class() @local
{
	ObjClass cls = objc::lookUpClass("C3WWindowDelegate");
	if (cls) return cls;

	ObjClass base = objc::nsobject();
	if (!base) return {};

	cls = base.new_subclass("C3WWindowDelegate");
	if (!cls) return {};
	(void)class_add_ivar(cls, "c3wState", uptr::size, (char)math::@intlog2(uptr::alignment), "^v");
	(void)cls.add_method("windowShouldClose:", &on_window_should_close, "c@:@");
	objc::registerClassPair(cls);
	return cls;
}

fn ObjClass ensure_content_view_class() @local
{
	ObjClass cls = objc::lookUpClass("C3WContentView");
	if (cls) return cls;

	ObjClass base = macos::nsview();
	if (!base) return {};

	cls = base.new_subclass("C3WContentView");
	if (!cls) return {};
	(void)class_add_ivar(cls, "c3wState", uptr::size, (char)math::@intlog2(uptr::alignment), "^v");
	(void)cls.add_method("acceptsFirstResponder", &accepts_first_responder, "c@:");
	(void)cls.add_method("keyDown:", &swallow_key, "v@:@");
	(void)cls.add_method("keyUp:", &swallow_key, "v@:@");
	(void)cls.add_method("draggingEntered:", &on_dragging_entered, "Q@:@");
	(void)cls.add_method("draggingUpdated:", &on_dragging_entered, "Q@:@");
	(void)cls.add_method("performDragOperation:", &on_perform_drag, "c@:@");
	objc::registerClassPair(cls);
	return cls;
}

fn ObjId new_wake_event() @local
{
	return macos::nsevent().send(
		ObjId,
		"otherEventWithType:location:modifierFlags:timestamp:windowNumber:context:subtype:data1:data2:",
		(NSUInteger)NSEventType.APPLICATION_DEFINED,
		(CGPoint){ 0, 0 },
		(NSUInteger)0,
		0.0,
		(NSInteger)0,
		(void*)null,
		(short)0,
		(NSInteger)0,
		(NSInteger)0
	);
}

// --- Platform lifecycle & operations ---

<* Open a Cocoa NSWindow backed by a CAMetalLayer. *>
fn void? DarwinWindow.open(&self, Params params, String name) => objc::@autoreleasepool()
{
	ObjId app = macos::nsapplication().send(ObjId, "sharedApplication");
	if (!app) return c3w::FAILED_OPENING_WINDOW~;

	app.send_void("setActivationPolicy:", (NSInteger)NSApplicationActivationPolicy.REGULAR);

	ObjId win = macos::nswindow().alloc();
	if (!win) return c3w::FAILED_OPENING_WINDOW~;

	NSUInteger style = NSWindowStyleMask.TITLED | NSWindowStyleMask.CLOSABLE
		| NSWindowStyleMask.MINIATURIZABLE | NSWindowStyleMask.RESIZABLE;
	CGRect rect = { { (CGFloat)params.x, (CGFloat)params.y }, { (CGFloat)params.width, (CGFloat)params.height } };
	win = win.send(
		ObjId,
		"initWithContentRect:styleMask:backing:defer:",
		rect,
		style,
		(NSUInteger)NSBackingStoreType.BUFFERED,
		false
	);
	if (!win) return c3w::FAILED_OPENING_WINDOW~;

	win.send_void("setTitle:", name.to_nsstring());

	WindowState* state = mem::new(WindowState);
	state.drops.init(mem);

	ObjId delegate = null;
	ObjClass del_cls = ensure_delegate_class();
	if (del_cls)
	{
		delegate = del_cls.alloc().send(ObjId, "init");
		if (delegate)
		{
			delegate.set_ivar("c3wState", state);
			win.send_void("setDelegate:", delegate);
		}
	}

	win.send_void("makeKeyAndOrderFront:", (ObjId)null);
	win.send_void("setIsVisible:", true);
	app.send_void("activateIgnoringOtherApps:", true);
	app.send_void("finishLaunching");

	// Custom content view accepts first responder, handles file drops, and swallows keyDown/keyUp so AppKit does not beep.
	ObjId view = win.send(ObjId, "contentView");
	ObjClass view_cls = ensure_content_view_class();
	if (view_cls)
	{
		CGRect content_rect = { { 0, 0 }, { (CGFloat)params.width, (CGFloat)params.height } };
		ObjId custom_view = view_cls.alloc().send(ObjId, "initWithFrame:", content_rect);
		if (custom_view)
		{
			custom_view.set_ivar("c3wState", state);
			win.send_void("setContentView:", custom_view);
			win.send_void("makeFirstResponder:", custom_view);
			ObjClass arr_cls = objc::@class("NSArray");
			if (arr_cls)
			{
				ObjId types = arr_cls.send(ObjId, "arrayWithObject:", PASTEBOARD_TYPE_FILE_URL.to_nsstring());
				if (types) custom_view.send_void("registerForDraggedTypes:", types);
			}
			custom_view.release(); // retained by NSWindow
			view = custom_view;
		}
	}

	ObjId layer = objc::@class("CAMetalLayer").alloc().send(ObjId, "init");
	if (layer && view)
	{
		view.send_void("setLayer:", layer);
		view.send_void("setWantsLayer:", true);
		double backing_scale = win.send(double, "backingScaleFactor");
		layer.send_void("setContentsScale:", backing_scale);
	}

	self.app = app;
	self.window = win;
	self.view = view;
	self.layer = layer;
	self.delegate = delegate;
	self.state = state;
}

fn void DarwinWindow.free(&self)
{
	if (self.view) self.view.set_ivar("c3wState", null);
	if (self.delegate) self.delegate.set_ivar("c3wState", null);
	if (self.window)
	{
		self.window.send_void("setDelegate:", (ObjId)null);
		self.window.release();
		self.window = null;
	}
	if (self.delegate)
	{
		self.delegate.release();
		self.delegate = null;
	}
	if (self.layer)
	{
		self.layer.release();
		self.layer = null;
	}
	if (self.state)
	{
		self.state.drops.free();
		mem::free(self.state);
		self.state = null;
	}
	self.view = null;
	self.app = null;
}

fn void DarwinWindow.wake(&self) => objc::@autoreleasepool()
{
	if (!self.app) return;
	ObjId event = new_wake_event();
	if (!event) return;
	self.app.send_void("postEvent:atStart:", event, true);
}

fn void DarwinWindow.poll(&self, InputState* input, bool wait) => objc::@autoreleasepool()
{
	ObjId mode = darwin::string("kCFRunLoopDefaultMode");
	ObjId first_date = wait ? darwin::nsdate().send(ObjId, "distantFuture") : null;
	bool is_first = true;

	while (true)
	{
		ObjId until = is_first ? first_date : null;
		is_first = false;
		ObjId event = self.app.send(
			ObjId,
			"nextEventMatchingMask:untilDate:inMode:dequeue:",
			(NSUInteger)NSEventMask.ANY,
			until,
			mode,
			true
		);
		if (!event) break;

		NSEventType type = (NSEventType)event.send(NSUInteger, "type");
		switch (type)
		{
			case SCROLL_WHEEL:
				double dy = event.send(double, "scrollingDeltaY");
				double dx = event.send(double, "scrollingDeltaX");
				bool precise = event.send(char, "hasPreciseScrollingDeltas") != 0;
				input.record_scroll(dx, dy, precise);

			case MOUSE_MOVED:
			case LEFT_MOUSE_DRAGGED:
			case RIGHT_MOUSE_DRAGGED:
			case OTHER_MOUSE_DRAGGED:
				// AppKit's deltaY is positive downward; negate for +y up.
				input.mouse_delta.x += (float)event.send(double, "deltaX");
				input.mouse_delta.y -= (float)event.send(double, "deltaY");

			case LEFT_MOUSE_DOWN:  input.record_button(LEFT_MOUSE, true);
			case LEFT_MOUSE_UP:    input.record_button(LEFT_MOUSE, false);
			case RIGHT_MOUSE_DOWN: input.record_button(RIGHT_MOUSE, true);
			case RIGHT_MOUSE_UP:   input.record_button(RIGHT_MOUSE, false);

			case OTHER_MOUSE_DOWN:
			case OTHER_MOUSE_UP:
				bool down = type == OTHER_MOUSE_DOWN;
				NSInteger btn = event.send(NSInteger, "buttonNumber");
				switch (btn)
				{
					case 2: input.record_button(MIDDLE_MOUSE, down);
					case 3: input.record_button(MOUSE_4, down);
					case 4: input.record_button(MOUSE_5, down);
					default: break;
				}

			case KEY_DOWN:
				ushort keycode = event.send(ushort, "keyCode");
				input.record_key(keycode_to_key(keycode), true);
				append_event_text(event, input);

			case KEY_UP:
				ushort keycode = event.send(ushort, "keyCode");
				input.record_key(keycode_to_key(keycode), false);

			case FLAGS_CHANGED:
				apply_modifier_flags(input, event.send(NSUInteger, "modifierFlags"));

			default:
				break;
		}
		self.app.send_void("sendEvent:", event);
	}

	release_unheld_mouse_buttons(input);
	if (self.window.send(char, "isKeyWindow") == 0) input.release_keys();
	if (self.state && self.state.close_requested) input.close_requested = true;
	self.app.send_void("updateWindows");
}

fn void append_event_text(ObjId event, InputState* input) @local
{
	NSUInteger mods = event.send(NSUInteger, "modifierFlags");
	if (mods & (NSEventModifierFlags.CONTROL | NSEventModifierFlags.COMMAND)) return;

	ObjId chars_obj = event.send(ObjId, "characters");
	if (!chars_obj) return;
	ZString utf8 = darwin::string_to_zstr(chars_obj);
	if (!utf8) return;

	@pool()
	{
		if (try runes = utf8.str_view().to_utf32(tmem))
		{
			foreach (Char32 c : runes)
			{
				// Skip ASCII control chars and Cocoa's 0xF700-0xF8FF function-key range.
				if (c < 0x20 || c == 0x7F || (c >= 0xF700 && c <= 0xF8FF)) continue;
				input.append_char32(c);
			}
		}
	};
}

// Clear buttons that AppKit's titlebar drag loop swallowed the mouse-up for.
fn void release_unheld_mouse_buttons(InputState* input) @local
{
	NSUInteger held = macos::nsevent().send(NSUInteger, "pressedMouseButtons");
	if ((held & (1 << 0)) == 0) input.keys.set(LEFT_MOUSE, false);
	if ((held & (1 << 1)) == 0) input.keys.set(RIGHT_MOUSE, false);
	if ((held & (1 << 2)) == 0) input.keys.set(MIDDLE_MOUSE, false);
	if ((held & (1 << 3)) == 0) input.keys.set(MOUSE_4, false);
	if ((held & (1 << 4)) == 0) input.keys.set(MOUSE_5, false);
}

fn void set_modifier(InputState* input, EventKey key, bool down) @local
{
	if (input.keys.is_pressed(key) == down) return;
	input.record_key(key, down);
}

fn void apply_modifier_flags(InputState* input, NSUInteger mods) @local
{
	set_modifier(input, LEFT_CTRL,   !!(mods & NxModFlag.LCTRL));
	set_modifier(input, RIGHT_CTRL,  !!(mods & NxModFlag.RCTRL));
	set_modifier(input, LEFT_SHIFT,  !!(mods & NxModFlag.LSHIFT));
	set_modifier(input, RIGHT_SHIFT, !!(mods & NxModFlag.RSHIFT));
	set_modifier(input, LEFT_SUPER,  !!(mods & NxModFlag.LCMD));
	set_modifier(input, RIGHT_SUPER, !!(mods & NxModFlag.RCMD));
	set_modifier(input, LEFT_ALT,    !!(mods & NxModFlag.LALT));
	set_modifier(input, RIGHT_ALT,   !!(mods & NxModFlag.RALT));
	set_modifier(input, CAPS_LOCK,   !!(mods & NxModFlag.ALPHA_SHIFT));
}

fn float[<2>] DarwinWindow.mouse_pos(&self, float height)
{
	CGPoint pt = self.window.send(CGPoint, "mouseLocationOutsideOfEventStream");
	return { (float)pt.x, (float)pt.y };
}

fn int[<2>] DarwinWindow.size(&self)
{
	if (!self.view) return { 0, 0 };
	CGRect content = self.view.send(CGRect, "frame");
	return { (int)content.size.width, (int)content.size.height };
}

fn void DarwinWindow.finish_mouse(&self, InputState* input, float[<2>] window_size)
{
	// Hardware deltas were already accumulated in poll(); only recentre if locked.
	if (input.pointer_locked) self.keep_pointer_centred(false);
}

fn float DarwinWindow.scale(&self) => (float)self.window.send(double, "backingScaleFactor");

fn void DarwinWindow.set_cursor(&self, CursorShape shape)
{
	ObjClass cls = macos::nscursor();
	ObjId cursor;
	switch (shape)
	{
		case ARROW:         cursor = cls.send(ObjId, "arrowCursor");
		case POINTING_HAND: cursor = cls.send(ObjId, "pointingHandCursor");
		case IBEAM:         cursor = cls.send(ObjId, "IBeamCursor");
		case CROSSHAIR:     cursor = cls.send(ObjId, "crosshairCursor");
		case OPEN_HAND:     cursor = cls.send(ObjId, "openHandCursor");
		case CLOSED_HAND:   cursor = cls.send(ObjId, "closedHandCursor");
		case RESIZE_H:      cursor = cls.send(ObjId, "resizeLeftRightCursor");
		case RESIZE_V:      cursor = cls.send(ObjId, "resizeUpDownCursor");
	}
	if (cursor) cursor.send_void("set");
}

fn void DarwinWindow.set_pointer_lock(&self, InputState* input, bool locked)
{
	if (locked == input.pointer_locked) return;
	input.pointer_locked = locked;

	ObjClass cursor = macos::nscursor();
	if (locked)
	{
		cg_set_suppression_interval(0.0);
		if (cursor) cursor.send_void("hide");
		self.keep_pointer_centred(true);
		return;
	}
	if (cursor) cursor.send_void("unhide");
}

fn void DarwinWindow.keep_pointer_centred(&self, bool force)
{
	CGRect frame = self.window.send(CGRect, "frame");
	if (frame.size.width <= 0 || frame.size.height <= 0) return;

	if (!force)
	{
		CGPoint at = self.window.send(CGPoint, "mouseLocationOutsideOfEventStream");
		double mx = frame.size.width * 0.25;
		double my = frame.size.height * 0.25;
		if (at.x > mx && at.x < frame.size.width - mx && at.y > my && at.y < frame.size.height - my) return;
	}

	// NSWindow frame is bottom-left; CGWarpMouseCursorPosition takes top-left global points.
	CGRect screen = cg::mainDisplayID().bounds();
	double cx = frame.origin.x + frame.size.width * 0.5;
	double cy = frame.origin.y + frame.size.height * 0.5;
	cg::warpMouseCursorPosition({ cx, screen.size.height - cy });
}

fn void DarwinWindow.set_size(&self, int width, int height)
{
	CGRect frame = self.window.send(CGRect, "frame");
	CGRect content = self.view.send(CGRect, "frame");
	double chrome_w = frame.size.width - content.size.width;
	double chrome_h = frame.size.height - content.size.height;

	double new_h = (double)height + chrome_h;
	frame.origin.y += frame.size.height - new_h; // preserve top edge
	frame.size = { (double)width + chrome_w, new_h };
	self.window.send_void("setFrame:display:", frame, true);
}

fn void DarwinWindow.set_title(&self, String title) => objc::@autoreleasepool()
{
	self.window.send_void("setTitle:", title.to_nsstring());
}

fn bool DarwinWindow.fullscreen(&self)
{
	return !!(self.window.send(NSUInteger, "styleMask") & NSWindowStyleMask.FULL_SCREEN);
}

fn void DarwinWindow.set_fullscreen(&self, InputState* input, bool on)
{
	if (self.fullscreen() == on) return;
	self.window.send_void("toggleFullScreen:", (ObjId)null);
	input.is_fullscreen = on;
}

fn void DarwinWindow.maximize(&self)
{
	if (self.window.send(char, "isZoomed") != 0) return;
	self.window.send_void("zoom:", (ObjId)null);
}

fn void DarwinWindow.set_minimized(&self, bool minimized)
{
	if (minimized)
	{
		self.window.send_void("miniaturize:", (ObjId)null);
	}
	else
	{
		self.window.send_void("deminiaturize:", (ObjId)null);
	}
}

fn String DarwinWindow.take_drops(&self, Allocator allocator)
{
	if (!self.state) return {};
	String view = self.state.drops.str_view();
	if (view.len == 0) return {};
	String copy = view.copy(allocator);
	self.state.drops.clear();
	return copy;
}

fn VkSurface? DarwinWindow.create_vk_surface(&self, void* vk_instance, VkGetInstanceProcAddrFn get_proc)
{
	VkMetalSurfaceCreateInfo info = {
		.s_type = 1000217000,
		.p_layer = (void*)self.layer,
	};
	return c3w::vk_create_surface(vk_instance, get_proc, "libvulkan.1.dylib", "vkCreateMetalSurfaceEXT", &info);
}

// --- macOS virtual keycode lookup table ---

const EventKey[128] DARWIN_KEY_MAP @local = {
	// Letters
	[0]  = A, [11] = B, [8]  = C, [2]  = D, [14] = E, [3]  = F, [5]  = G,
	[4]  = H, [34] = I, [38] = J, [40] = K, [37] = L, [46] = M, [45] = N,
	[31] = O, [35] = P, [12] = Q, [15] = R, [1]  = S, [17] = T, [32] = U,
	[9]  = V, [13] = W, [7]  = X, [16] = Y, [6]  = Z,
	// Number row
	[29] = KEY_0, [18] = KEY_1, [19] = KEY_2, [20] = KEY_3, [21] = KEY_4,
	[23] = KEY_5, [22] = KEY_6, [26] = KEY_7, [28] = KEY_8, [25] = KEY_9,
	// Special keys (kVK_Delete=51 is Backspace; kVK_ForwardDelete=117 is Delete)
	[53] = ESCAPE, [36] = RETURN, [49] = SPACE, [51] = BACKSPACE,
	[48] = TAB, [117] = DELETE, [57] = CAPS_LOCK, [114] = INSERT,
	// Modifiers
	[56] = LEFT_SHIFT, [60] = RIGHT_SHIFT, [59] = LEFT_CTRL, [62] = RIGHT_CTRL,
	[58] = LEFT_ALT, [61] = RIGHT_ALT, [55] = LEFT_SUPER, [54] = RIGHT_SUPER,
	[110] = MENU,
	// Arrows
	[123] = LEFT_ARROW, [124] = RIGHT_ARROW, [125] = DOWN_ARROW, [126] = UP_ARROW,
	// Numpad
	[71] = NUMLOCK, [82] = NUM_0, [83] = NUM_1, [84] = NUM_2, [85] = NUM_3,
	[86] = NUM_4, [87] = NUM_5, [88] = NUM_6, [89] = NUM_7, [91] = NUM_8,
	[92] = NUM_9, [76] = KP_RETURN, [69] = KP_ADD, [78] = KP_SUBTRACT,
	[67] = KP_MULTIPLY, [75] = KP_DIVIDE, [65] = KP_DECIMAL,
	// Function keys
	[122] = F1, [120] = F2, [99] = F3, [118] = F4, [96] = F5,
	[97]  = F6, [98]  = F7, [100] = F8, [101] = F9, [109] = F10,
	[103] = F11, [111] = F12, [105] = F13, [107] = F14, [113] = F15,
	[106] = F16, [64] = F17, [79] = F18, [80] = F19, [90] = F20,
	// Navigation
	[115] = HOME, [119] = END, [116] = PAGE_UP, [121] = PAGE_DOWN,
	// Punctuation
	[27] = MINUS, [24] = EQUALS, [33] = LEFT_BRACKET, [30] = RIGHT_BRACKET,
	[42] = BACKSLASH, [41] = SEMICOLON, [39] = APOSTROPHE, [50] = GRAVE,
	[43] = COMMA, [47] = PERIOD_KEY, [44] = SLASH_KEY,
};

fn EventKey keycode_to_key(ushort keycode) @local
{
	return keycode < DARWIN_KEY_MAP.len ? DARWIN_KEY_MAP[keycode] : EMPTY_KEY;
}
