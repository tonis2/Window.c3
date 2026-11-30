module c3w @feat(DARWIN);
import std::math;
import std::io;
import std::core::types;
import std::core::runtime;
import std::os::darwin, std::os::darwin::objc;
import std::os::macos;

struct DarwinWindow
{
	NSWindow window;
	NSApplication app;
	NSView view;
	CALayer layer;
	EventMap event_map;
	EventLog event_log;     // the transitions behind the map, same call
	double scroll_delta;    // accumulated over the last getEvent call
	double scroll_delta_x;  // the horizontal half, same accumulation
	bool scroll_precise;    // that scroll came from a trackpad, not a wheel
	DString text;           // UTF-8 typed during the last getEvent call

	// The mouse's own movement over the last getEvent call, in points, summed
	// off every motion event. Positive y is DOWN — AppKit's convention for
	// `deltaY`, and the opposite of `locationInWindow`'s.
	double mouse_dx;
	double mouse_dy;

	// Whether the cursor is currently decoupled from the mouse and hidden.
	// Held because -[NSCursor hide] is COUNTED: two hides need two unhides, and
	// a second lock that hid the cursor again would leave it invisible after
	// the unlock that was meant to bring it back.
	bool pointer_locked;
}

// Set by the windowShouldClose: delegate; queried via Window.should_close.
// One flag for the process — c3w manages a single window.
bool close_requested = false;

fn bool on_close(ObjId self)
{
	close_requested = true;
	return true;
}

<*
 Take a key event off the responder chain and drop it.

 The whole body of both overrides. `getEvent` has already read this event out of
 the queue — the map is latched, the text is decoded, the log has the edge — and
 AppKit is only being handed it afterwards so that window and application
 machinery (activation, key equivalents, the cursor) still sees it go past.
 Handling it here means "yes, that one is dealt with", which is exactly true.

 What it buys is silence. Without a `keyDown:` somewhere in the chain the event
 reaches `-[NSResponder noResponderFor:]`, and that beeps. `keyUp:` is overridden
 too, and beeps nothing — but the view is first responder now, so leaving it out
 would send every release on a walk up to the window to be discarded there.

 The selector is the second argument because that is how an Objective-C method
 is called; both are unused, and are named for the reader.
*>
fn void swallow_key(ObjId self, ObjSel cmd, NSEvent event) @local
{
}

// -[NSView acceptsFirstResponder]. NO on a plain NSView, which is what leaves
// the window first responder and every keystroke unhandled. Objective-C BOOL is
// a signed char — see the GetBool note in objc.c3.
fn char accepts_first_responder(ObjId self, ObjSel cmd) @local => 1;

// Files dropped onto the content view, one POSIX path per line. One buffer for
// the process — same single-window arrangement as `close_requested` above.
DString darwin_drops @local;
bool darwin_drops_ready @local;

const ulong NS_DRAG_OPERATION_NONE = 0;
const ulong NS_DRAG_OPERATION_COPY = 1;
const ZString PASTEBOARD_TYPE_FILE_URL = "public.file-url";

fn ObjId ns_file_url_type() @local
{
	NSString s = new_object("NSString");
	s.stringWithUTF8String(PASTEBOARD_TYPE_FILE_URL);
	return s.id;
}

// -[NSDraggingDestination draggingEntered:] and draggingUpdated: — accept copy
// when the drag's pasteboard carries at least one file URL.
fn ulong on_dragging_entered(ObjId self, ObjSel cmd, ObjId sender) @local
{
	if (!sender) return NS_DRAG_OPERATION_NONE;
	ObjId pb = objc::msg_send(sender, GetPtr, "draggingPasteboard");
	if (!pb) return NS_DRAG_OPERATION_NONE;
	ObjId items = objc::msg_send(pb, GetPtr, "pasteboardItems");
	if (!items) return NS_DRAG_OPERATION_NONE;
	ObjId file_type = ns_file_url_type();
	ulong count = objc::msg_send(items, GetULong, "count");
	for (ulong i = 0; i < count; i++)
	{
		ObjId item = objc::msg_send(items, SendULong, "objectAtIndex:", i);
		if (item && (void*)objc::msg_send(item, SendId, "stringForType:", file_type) != null)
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
	ObjId pb = objc::msg_send(sender, GetPtr, "draggingPasteboard");
	if (!pb) return 0;
	ObjId items = objc::msg_send(pb, GetPtr, "pasteboardItems");
	if (!items) return 0;
	ObjClass url_cls = objc::getClass("NSURL");
	if ((void*)url_cls == null) return 0;

	if (!darwin_drops_ready)
	{
		darwin_drops = dstring::new(mem);
		darwin_drops_ready = true;
	}

	ObjId file_type = ns_file_url_type();
	ulong count = objc::msg_send(items, GetULong, "count");
	bool took = false;
	for (ulong i = 0; i < count; i++)
	{
		ObjId item = objc::msg_send(items, SendULong, "objectAtIndex:", i);
		if (!item) continue;
		ObjId url_str = objc::msg_send(item, SendId, "stringForType:", file_type);
		if (!url_str) continue;
		ObjId url = objc::msg_send(url_cls, SendId, "URLWithString:", url_str);
		if (!url) continue;
		ObjId file_url = objc::msg_send(url, GetPtr, "filePathURL");
		if (!file_url) file_url = url;
		if (objc::msg_send(file_url, GetBool, "isFileURL") == 0) continue;
		ObjId path_str = objc::msg_send(file_url, GetPtr, "path");
		if (!path_str) continue;
		ZString utf8 = (ZString)objc::msg_send(path_str, GetPtr, "UTF8String");
		if (utf8 == null || utf8[0] == 0) continue;
		darwin_drops.append(utf8.str_view());
		darwin_drops.append_char('\n');
		took = true;
	}
	return took ? 1 : 0;
}

// windowWillResize:toSize: — accept whatever size the drag proposes. Nothing is
// recorded here: AppKit calls this many times a second for the whole of a live
// resize, and the host reads the size it settled on off the surface instead.
fn NSSize resize_window(ObjId self, NSSize frame)
{
	return frame;
}

fn Window? new(Params params, String name)
{
	NSObject object = new_object("NSObject");
	object.add_method("windowShouldClose:", &on_close)!!;

	NSApplication app = { .cls = objc::getClass("NSApplication") };
	app.sharedApplication();
	app.setActivationPolicy(NSApplicationActivationPolicy.REGULAR);

	NSWindow win = new_object("NSWindow");
	win.alloc();

	ulong window_style = NSWindowStyleMask.CLOSABLE | NSWindowStyleMask.MINIATURIZABLE | NSBackingStoreType.BUFFERED
		| NSWindowStyleMask.TITLED
		| NSWindowStyleMask.RESIZABLE;
	win.initWithContentRect(
		(NSRect) { { params.x, params.y }, { params.width, params.height } },
		window_style,
		window_style,
		false
	);

	NSString window_title = new_object("NSString");
	window_title.stringWithUTF8String((ZString)name);
	win.setTitle(window_title);

	NSObject delegate = new_object("NSObject");
	delegate.alloc_class_pair("WindowDelegate", 0);
	delegate.add_ivar("NSWindow", @sizeof(win), math::@intlog2(@sizeof(win)), "L")!!;
	delegate.add_method("windowWillResize:toSize:", &resize_window, "{NSSize=ff}@:{NSSize=ff}")!!;
	// delegate.add_method("windowDidMiniaturize::", &resize_window, "")!!;
	// delegate.add_method("windowDidDeminiaturize::", &resize_window, "")!!;


	delegate.alloc();
	delegate.init();
	delegate.setInstanceVariable("NSWindow", win);
	win.setDelegate(delegate);

	win.makeKeyAndOrderFront((ObjSel)null);
	win.setIsVisible(true);

	app.activateIgnoringOtherApps(true);
	app.finishLaunching();

	// The content view AppKit hands out is a plain NSView, and a plain NSView
	// refuses first responder. So the window itself stays first responder, every
	// key event walks the responder chain without being handled, and falls off
	// the end into -[NSResponder noResponderFor:] — which calls NSBeep() for
	// keyDown:. That beep is the click macOS makes on every press of a movement
	// key, once per keystroke, for as long as the window is up.
	//
	// The events are already ours: getEvent drains them from the queue and reads
	// them before dispatching, so by the time AppKit routes one there is nothing
	// left for a responder to do. The view only has to be willing to be asked.
	// Cmd chords are unaffected — -[NSWindow sendEvent:] offers a key equivalent
	// around the responder chain, not through it.
	//
	// AppKit's own content view is the fallback: everything above it here is
	// written to survive a nil class — a build with no AppKit linked reaches
	// this line with a nil window and a nil view and simply does nothing — and
	// making a class pair out of a nil superclass would be the one step that
	// aborts instead. Second window in a process: the name is already taken, so
	// the class is looked up rather than made.
	NSView view = win.get_view();

	NSObject view_cls = { .cls = objc::lookUpClass("C3WContentView") };
	if ((void*)view_cls.cls == null && (void*)objc::getClass("NSView") != null)
	{
		view_cls = new_object("NSView");
		view_cls.alloc_class_pair("C3WContentView", 0);
		view_cls.add_method("acceptsFirstResponder", &accepts_first_responder, "c@:")!!;
		view_cls.add_method("keyDown:", &swallow_key, "v@:@")!!;
		view_cls.add_method("keyUp:", &swallow_key, "v@:@")!!;
		view_cls.add_method("draggingEntered:", &on_dragging_entered, "Q@:@")!!;
		view_cls.add_method("draggingUpdated:", &on_dragging_entered, "Q@:@")!!;
		view_cls.add_method("performDragOperation:", &on_perform_drag, "c@:@")!!;
		objc::registerClassPair(view_cls.cls);
	}

	if ((void*)view_cls.cls != null)
	{
		view = view_cls;
		view.alloc();
		view.initWithFrame({ { 0, 0 }, { params.width, params.height } });

		// Before the layer, so the frame the window gives the content view is
		// the one CAMetalLayer derives its drawable size from.
		win.set_view(view);
		win.make_first_responder(view);
		ObjClass arr_cls = objc::getClass("NSArray");
		if ((void*)arr_cls != null)
		{
			ObjId types = objc::msg_send(arr_cls, SendId, "arrayWithObject:", ns_file_url_type());
			if ((void*)types != null) objc::msg_send(view.id, SendId, "registerForDraggedTypes:", types);
		}
		// setContentView: retained it, so the window owns the view from here
		// and releasing it with the window is enough. `src.view` outlives this
		// only because the window holds it.
		view.release();
	}

	if (!darwin_drops_ready)
	{
		darwin_drops = dstring::new(mem);
		darwin_drops_ready = true;
	}
	else
	{
		darwin_drops.clear();
	}

	CALayer layer = new_object("CAMetalLayer");
	layer.alloc();
	layer.init();

	view.set_layer(layer);
	view.wants_Layer(true);

	// A layer attached by hand makes the view layer-HOSTING: AppKit leaves the
	// layer's contentsScale at 1.0, so on a retina display the Metal drawable
	// would be half the window's physical resolution and every frame upscaled.
	// Match the window's backing scale — CAMetalLayer then derives drawableSize
	// as bounds * contentsScale, and the Vulkan surface reports that size.
	layer.set_contents_scale(win.backing_scale_factor());

	Window response = {
		.src = { .window = win, .app = app, .view = view, .layer = layer, .text = dstring::new(mem) },
		.width = params.width,
		.height = params.height
	};

	return response;
}

fn float[<2>] Window.getMousePos(self)
{
	NSPoint point = self.src.window.get_mouse_pos();
	return { (float)point.x, (float)point.y };
}

<*
 Make a waiting `getEvent` return, from any thread.

 The counterpart to `getEvent(wait: true)`: that call parks the main thread in
 the kernel until an event arrives, which is what an on-demand loop wants and
 also what leaves it deaf to anything that is not input. A worker thread with
 work for the main thread — a socket server, a finished download — calls this,
 and the loop runs one more iteration.

 The event posted is application-defined and empty; `getEvent` falls through
 its switch and dispatches it to NSApp like any other, which ignores it. So a
 wake costs exactly one extra frame and changes nothing else.

 Safe to call when nothing is waiting: the event sits in the queue and is
 drained by the next call.
*>
fn void Window.wake(&self)
{
	// Made on whatever thread called this, so the autoreleased NSEvent needs a
	// pool of its own — a worker thread has none, and without one the event
	// leaks and AppKit logs about it.
	NSAutoreleasePool pool = new_object("NSAutoreleasePool");
	pool.alloc();
	pool.init();
	defer pool.release();

	NSEvent event = new_wake_event();
	if (!(void*)event) return;
	self.src.app.postEvent(event, true);
}

fn EventMap Window.getEvent(&self, bool wait = false)
{
	NSAutoreleasePool pool = new_object("NSAutoreleasePool");
	pool.alloc();
	pool.init();
	defer pool.release();

	NSString loop = new_object("NSString");
	loop.stringWithUTF8String("kCFRunLoopDefaultMode");

	// A nil date makes nextEventMatchingMask return immediately when the queue
	// is empty (a poll). When wait is set — an on-demand render loop asking to
	// idle — the *first* fetch instead blocks on distantFuture: the thread
	// sleeps in the kernel at 0% CPU until an event arrives, and input wakes
	// it. Once woken, the remaining events are drained with the nil poll date
	// so no edges are lost.
	NSDate poll;
	NSDate first = poll;
	if (wait)
	{
		first = new_object("NSDate");
		first.distantFuture();
	}
	bool is_first = true;

	// Per-frame state: scroll and typed text accumulate over this call's
	// events only; the latched key/button map persists across frames.
	self.src.event_map.set(MOUSE_SCROLL_UP, false);
	self.src.event_map.set(MOUSE_SCROLL_DOWN, false);
	self.src.scroll_delta = 0;
	self.src.scroll_delta_x = 0;
	self.src.scroll_precise = false;
	// Per-frame like the scroll, and for the same reason: it is what happened
	// during this call, and a caller that kept it would be told about the same
	// hand movement twice.
	self.src.mouse_dx = 0;
	self.src.mouse_dy = 0;
	self.src.text.clear();
	// The log is per-frame for the same reason the text is: it is a record of
	// what happened *during this call*, and a caller that kept it would be
	// reading edges it has already been told about.
	self.src.event_log.clear();

	// Drain everything queued since the last call — handling a single event
	// per frame loses press/release edges and lags typing.
	while (true)
	{
		NSDate until = is_first ? first : poll;
		is_first = false;
		NSEvent event = self.src.app.nextEventMatchingMask(long::max, until, loop, true);
		if (!(void*)event) break;

		int type = event.get_type();
		DarwinEventType? event_type_opt = runtime::@enum_lookup(DarwinEventType, "value", (uint)type);
		if (catch event_type_opt)
		{
			self.src.app.sendEvent(event);
			continue;
		}
		switch (event_type_opt)
		{
			case SCROLL_WHEEL:

				{
					double delta = event.get_scrolling_delta();
					self.src.scroll_delta += delta;
					self.src.scroll_delta_x += event.get_scrolling_delta_x();
					// Sticky for the frame rather than per-event: a gesture is
					// drained as several events and they all come from the same
					// hand on the same device, so the question "was this a
					// trackpad" has one answer per frame.
					if (event.has_precise_scrolling_deltas()) self.src.scroll_precise = true;
					if (delta > 0)
					{
						self.src.event_map.set(MOUSE_SCROLL_UP, true);
					}
					else if (delta < 0)
					{
						self.src.event_map.set(MOUSE_SCROLL_DOWN, true);
					}
					break;
				}
			case MOUSE_MOVED:
			case LEFT_MOUSE_DRAGGED:
			case RIGHT_MOUSE_DRAGGED:
			case OTHER_MOUSE_DRAGGED:

				{
					// Summed rather than taken from the last event: a frame
					// drains every motion event queued since the previous one,
					// and reading only the newest throws away most of a fast
					// swipe. The dragged variants are here because a look while
					// a button is held arrives as a drag and is still movement.
					self.src.mouse_dx += event.get_delta_x();
					self.src.mouse_dy += event.get_delta_y();
					break;
				}
			case LEFT_MOUSE_UP:

				{
					self.src.event_map.set(LEFT_MOUSE, false);
					self.src.event_log.push_button(LEFT_MOUSE, false);
					break;
				}
			case RIGHT_MOUSE_UP:

				{
					self.src.event_map.set(RIGHT_MOUSE, false);
					self.src.event_log.push_button(RIGHT_MOUSE, false);
					break;
				}
			case LEFT_MOUSE_DOWN:

				{
					self.src.event_map.set(LEFT_MOUSE, true);
					self.src.event_log.push_button(LEFT_MOUSE, true);
					break;
				}
			case RIGHT_MOUSE_DOWN:

				{
					self.src.event_map.set(RIGHT_MOUSE, true);
					self.src.event_log.push_button(RIGHT_MOUSE, true);
					break;
				}
			case OTHER_MOUSE_DOWN:

				{
					self.src.event_map.set(MIDDLE_MOUSE, true);
					self.src.event_log.push_button(MIDDLE_MOUSE, true);
					break;
				}
			case OTHER_MOUSE_UP:

				{
					self.src.event_map.set(MIDDLE_MOUSE, false);
					self.src.event_log.push_button(MIDDLE_MOUSE, false);
					break;
				}
			case KEY_PRESSED:

				{
					int key              = event.get_key();
					EventKey event_value = darwinKeycodeToEventKey(key);
					if (event_value != EMPTY_KEY)
					{
						self.src.event_map.set(event_value, true);
						self.src.event_log.push_key(event_value, true);
					}
					// Typed text: skip command/control chords, control chars
					// and the 0xF700 function-key range (arrows, F-keys).
					// Decode to runes first — iterating a String yields raw
					// bytes, which would leak the function keys' UTF-8
					// bytes (EF 9C xx) past the range filter.
					int mods = event.get_modifierFlags();
					if ((mods & 0x14_0000) == 0)
					{
						String chars = event.get_characters_utf8().str_view();
						@pool()
						{
							if (try runes = chars.to_utf32(tmem))
							{
								foreach (Char32 c : runes)
								{
									if (c < 0x20 || c == 0x7F) continue;
									if (c >= 0xF700 && c <= 0xF8FF) continue;
									self.src.text.append_char32(c);
								}
							}
						};
					}
				}
			case KEY_RELEASED:

				{
					int key              = event.get_key();
					EventKey event_value = darwinKeycodeToEventKey(key);
					if (event_value != EMPTY_KEY)
					{
						self.src.event_map.set(event_value, false);
						self.src.event_log.push_key(event_value, false);
					}
				}
			case FLAGS_CHANGED:

				{
					// The only place modifiers are reported on macOS — they
					// never arrive as key up/down. Without this they stay
					// permanently up and every chord (ctrl+Z, shift-drag) is
					// dead while the plain keys still work, which is the
					// confusing part.
					apply_modifier_flags(&self.src.event_map, &self.src.event_log, event.get_modifierFlags());
				}
			default:

				{
				};
		}
		// Dispatch through NSApp, not the window: app-level events (activation,
		// screen changes, the undocumented ProcessNotification type) have no
		// window to route to, and -[NSWindow sendEvent:] logs "Unrecognized
		// event type" for them. NSApplication routes window events onward.
		self.src.app.sendEvent(event);
	}

	release_unheld_mouse_buttons(&self.src.event_map);
	// A held key reports no release once another window has the keyboard.
	if (!self.src.window.is_key()) self.src.event_map.release_keys(&self.src.event_log);

	// After the drain, so the warp's own motion event is not in this frame's
	// deltas — it lands in the next call's queue, and by then the cursor is
	// where the warp put it, which is a delta of nothing.
	self.keep_pointer_centred();

	self.src.app.updateWindows();
	return self.src.event_map;
}

<*
 Clear any mouse button the hardware says is not actually held.

 **The mouse-up does not always come.** AppKit runs an event loop of its own
 while a window is being dragged by its title bar, and the release that ends
 that drag is consumed by it: the button never arrives here as an up, the latch
 stays set for the rest of the session, and every later movement reads as a drag
 with the button held. Every application built on this map has to work around
 it, and the workaround has to live in each of them.

 `+[NSEvent pressedMouseButtons]` is the answer at the source. It reports the
 buttons physically held, right now, independently of what has been delivered to
 anybody — so a swallowed up costs one frame instead of the rest of the run.

 **It only ever clears, and never sets.** A button held down over another
 application is not this window's to react to: believing it would turn the very
 next mouse movement across this window into a drag nobody started, which is the
 same bug in the other direction. So the event stream stays the only thing that
 can latch a button, and this is only allowed to unlatch one.
*>
fn void release_unheld_mouse_buttons(EventMap* map) @local
{
	ObjClass cls = objc::getClass("NSEvent");
	if (!(void*)cls) return;

	// Bit 0 is the left button, bit 1 the right, bit 2 the first "other" —
	// which is the middle button, and the same one OTHER_MOUSE_DOWN sets above.
	ulong held = objc::msg_send(cls, GetULong, "pressedMouseButtons");

	if ((held & 1) == 0) map.set(LEFT_MOUSE, false);
	if ((held & 2) == 0) map.set(RIGHT_MOUSE, false);
	if ((held & 4) == 0) map.set(MIDDLE_MOUSE, false);
}

<*
 The key and button transitions the last `getEvent` drained, in order.

 See `EventLog`. The map this sits beside is a latch and cannot describe a press
 that began and ended between two calls; this can.
*>
fn Event[] Window.events(&self) => self.src.event_log.view();

// Accumulated scroll-wheel delta over the last getEvent call, in points
// (positive = scroll up / away from the user).
fn float Window.get_scroll(&self) => (float)self.src.scroll_delta;

// The horizontal half, same call and same units (positive = scroll right).
fn float Window.get_scroll_x(&self) => (float)self.src.scroll_delta_x;

// Whether the last getEvent call's scroll came from a trackpad rather than a
// wheel — see NSEvent.has_precise_scrolling_deltas. False when nothing scrolled.
fn bool Window.get_scroll_precise(&self) => self.src.scroll_precise;

// UTF-8 text typed during the last getEvent call. Borrowed — valid until the
// next getEvent.
fn String Window.get_text(&self) => self.src.text.str_view();

// True once the user has clicked the window's close button.
fn bool Window.should_close(&self) => close_requested;

// Framebuffer pixels per window point: the window's backing scale factor
// (2.0 on retina). new() sets the CAMetalLayer's contentsScale to the same
// value, so the Metal drawable — and the Vulkan surface made from it — is
// this factor times the logical size; render buffers must match.
fn float Window.get_scale(&self) => (float)self.src.window.backing_scale_factor();

fn void Window.set_cursor(&self, CursorShape shape)
{
	ObjClass cls = objc::getClass("NSCursor");
	ObjId cursor;
	switch (shape)
	{
		case ARROW:         cursor = objc::msg_send(cls, GetPtr, "arrowCursor");
		case POINTING_HAND: cursor = objc::msg_send(cls, GetPtr, "pointingHandCursor");
		case IBEAM:         cursor = objc::msg_send(cls, GetPtr, "IBeamCursor");
		case CROSSHAIR:     cursor = objc::msg_send(cls, GetPtr, "crosshairCursor");
		case OPEN_HAND:     cursor = objc::msg_send(cls, GetPtr, "openHandCursor");
		case CLOSED_HAND:   cursor = objc::msg_send(cls, GetPtr, "closedHandCursor");
		case RESIZE_H:      cursor = objc::msg_send(cls, GetPtr, "resizeLeftRightCursor");
		case RESIZE_V:      cursor = objc::msg_send(cls, GetPtr, "resizeUpDownCursor");
	}
	if (cursor) objc::msg_send(cursor, SendVoid, "set");
}

<*
 The mouse's own movement over the last `getEvent`, in points.

 **Not a position difference**, and that is the whole reason it exists. The
 cursor stops at the edge of the screen and a hand does not, so a look built by
 differencing `getMousePos` across frames stops turning the moment the pointer
 reaches the edge — and stops entirely under `setPointerLock`, where the cursor
 does not move at all. This keeps reporting in both cases.

 `[0]` is right and `[1]` is UP — the same convention `getMousePos` answers in,
 and the same one every other backend's `getMouseDelta` uses. AppKit's own
 `deltaY` counts the other way and is negated on the way in; see the
 accumulation in `getEvent`.
*>
fn float[<2>] Window.getMouseDelta(&self)
{
	return { (float)self.src.mouse_dx, (float)self.src.mouse_dy };
}

<*
 Take the cursor out of the user's hands, or give it back.

 Hidden, and recentred by `keep_pointer_centred` below. **The look itself does
 not depend on either**: it is built from `getMouseDelta`, which is the mouse's
 own reported movement and keeps arriving whatever the cursor is doing. Hiding
 and recentring are about the *cursor* — that it cannot be seen sitting in the
 middle of the picture, and that it cannot wander onto another application and
 take a click with it.

 **`CGAssociateMouseAndCursorPosition` is not used, and that is not an
 oversight.** It is the documented way to say "stop the mouse moving the
 cursor", every engine calls it, and on this macOS it is no longer an exported
 symbol — the link fails with an undefined `_CGAssociateMouseAndCursorPosition`
 and neither the header nor the documentation says anything about it. Measured
 on Darwin 25: `CGWarpMouseCursorPosition`, `CGDisplayHideCursor` and
 `CGSetLocalEventsSuppressionInterval` are all still exported and that one is
 not. So the warp is the mechanism here rather than the fallback.

 **The suppression interval is the trap the warp brings with it.** After a warp,
 CoreGraphics ignores local mouse events for a quarter of a second by default,
 which is exactly what a mouse look is made of — the picture stutters once per
 recentre and the cause is nowhere near the code that recentres. Setting the
 interval to zero is the whole fix and it is one call.

 **`[NSCursor hide]` is counted**, so this is guarded by the flag and is a no-op
 when it would be a repeat. Two hides and one unhide is a cursor that never
 comes back, and the only way out of that is to quit the application.
*>
fn void Window.setPointerLock(&self, bool locked)
{
	if (locked == self.src.pointer_locked) return;
	self.src.pointer_locked = locked;

	ObjClass cursor = objc::getClass("NSCursor");
	if (locked)
	{
		// Zero, once per lock. Deprecated since 10.6 and still the only way to
		// say it: the replacement takes an event source this window does not
		// own and would need one created and released around every warp.
		cg_set_suppression_interval(0.0);
		if ((void*)cursor) objc::msg_send(cursor, SendVoid, "hide");
		self.keep_pointer_centred(force: true);
		return;
	}
	if ((void*)cursor) objc::msg_send(cursor, SendVoid, "unhide");
}

fn bool Window.pointerLocked(&self) => self.src.pointer_locked;

<*
 Put the cursor back in the middle of the window, if it has strayed far enough
 to be worth doing.

 **Not every frame.** A warp is a round trip to the window server and it
 perturbs the event stream; doing it sixty times a second to move the cursor a
 few pixels is all cost. The cursor only has to stay off the screen's edges and
 inside this window, so it is left alone while it is anywhere in the middle half
 and snapped back when it leaves — which for ordinary mouse movement is a
 handful of times a minute rather than once a frame.

 The two coordinate systems are the part to get right. An `NSWindow` frame is in
 Cocoa screen points, origin at the BOTTOM left of the main display;
 `CGWarpMouseCursorPosition` takes Quartz global points, origin at the TOP left.
 The flip is against the main display's height, which is what `CGDisplayBounds`
 is called for.
*>
fn void Window.keep_pointer_centred(&self, bool force = false)
{
	if (!self.src.pointer_locked) return;

	NSRect frame = objc::msg_send(self.src.window.id, GetRect, "frame");
	if (frame.size.width <= 0 || frame.size.height <= 0) return;

	if (!force)
	{
		NSPoint at = self.src.window.get_mouse_pos();
		double margin_x = frame.size.width * 0.25;
		double margin_y = frame.size.height * 0.25;
		bool inside = at.x > margin_x && at.x < frame.size.width - margin_x
			&& at.y > margin_y && at.y < frame.size.height - margin_y;
		if (inside) return;
	}

	NSRect screen = cg_display_bounds(cg_main_display());
	double centre_x = frame.origin.x + frame.size.width * 0.5;
	double centre_y = frame.origin.y + frame.size.height * 0.5;
	cg_warp_cursor({ centre_x, screen.size.height - centre_y });
}

// The C3 names are lower case because names starting with a capital are
// reserved for types; `@cname` is what actually reaches the linker.
extern fn int cg_warp_cursor(NSPoint point) @cname("CGWarpMouseCursorPosition");
extern fn int cg_set_suppression_interval(double seconds) @cname("CGSetLocalEventsSuppressionInterval");
extern fn uint cg_main_display() @cname("CGMainDisplayID");
extern fn NSRect cg_display_bounds(uint display) @cname("CGDisplayBounds");

<*
 Resize the window, in the same logical points `new` took.

 `new` builds the window with `initWithContentRect:`, so its `params` are the
 *content* size and this has to mean the same thing or the two disagree by the
 height of a title bar. AppKit's `setFrame:` sets the whole frame, so the chrome
 is measured off the content view and added back.

 The origin moves with the size because AppKit's frame origin is the *bottom*
 left: growing a window by changing only its size walks the title bar up off the
 screen. Adjusting it keeps the top edge where it was, which is what a user
 dragging the bottom-right corner sees.

 The window's own `width`/`height` fields are deliberately not updated — see
 `getEvent`'s note. Read the size back off the surface, which is the only thing
 that knows what the window server actually settled on.
*>
fn void Window.set_size(&self, int width, int height)
{
	NSRect frame   = objc::msg_send(self.src.window.id, GetRect, "frame");
	NSRect content = objc::msg_send(self.src.view.id, GetRect, "frame");

	double chrome_width  = frame.size.width - content.size.width;
	double chrome_height = frame.size.height - content.size.height;

	double new_height = (double)height + chrome_height;
	frame.origin.y += frame.size.height - new_height;
	frame.size = { (double)width + chrome_width, new_height };

	objc::msg_send(self.src.window.id, SendRectBool, "setFrame:display:", frame, true);
}

<*
 Rename the window's title bar.

 A copy is made because AppKit keeps the NSString and not the bytes behind it,
 and the caller's `String` need not outlive the call — nor be null-terminated,
 which is why this goes through `zstr_tcopy` rather than casting.
*>
fn void Window.set_title(&self, String title)
{
	@pool()
	{
		NSString text = new_object("NSString");
		text.stringWithUTF8String(title.zstr_tcopy());
		self.src.window.setTitle(text);
	};
}

<*
 Whether the window is in macOS's own fullscreen space.

 Read off the style mask rather than remembered, because a person can put a
 window in and out of fullscreen from the green button and from Mission Control
 without asking this library at all.
*>
fn bool Window.fullscreen(&self)
{
	return (self.src.window.style_mask() & NSWindowStyleMask.FULL_SCREEN) != 0;
}

<*
 Fill the screen's usable area with the chrome kept: `[NSWindow zoom:]`, the
 green button's alt-click and the title bar's double-click. It is a toggle, so
 the state is read first and a window that is already zoomed is left alone.
*>
fn void Window.maximize(&self)
{
	if (objc::msg_send(self.src.window.id, GetBool, "isZoomed") != 0) return;
	objc::msg_send(self.src.window.id, SendPtr, "zoom:", null);
}

<*
 Enter or leave fullscreen.

 AppKit has a toggle and no setter, so the current state is read first and the
 toggle sent only when it disagrees — otherwise a game calling `set_fullscreen(true)`
 every frame would flip in and out of the space forever.

 The transition is animated and takes about half a second, during which the
 window keeps working and `fullscreen()` already answers the new value. What
 follows is a resize, which reaches the swapchain exactly as a dragged corner
 does.
*>
fn void Window.set_fullscreen(&self, bool on)
{
	if (self.fullscreen() == on) return;
	self.src.window.toggle_fullscreen();
}

<*
 Minimise the window to the Dock, or restore it.

 Both directions work here, unlike Wayland, where xdg-shell has a
 `set_minimized` request and no way to ask for the window back.
*>
fn void Window.set_minimized(&self, bool minimized)
{
	// The selector is a compile-time parameter of msg_send, so the two
	// directions are two call sites rather than one call with a chosen name.
	if (minimized)
	{
		objc::msg_send(self.src.window.id, SendPtr, "miniaturize:", null);
	}
	else
	{
		objc::msg_send(self.src.window.id, SendPtr, "deminiaturize:", null);
	}
}

// No [NSApp terminate:] here — it exits the whole process, which a destructor
// may not do: a test suite (or any host) that frees a window still has work
// left. The shared NSApplication has nothing to release; it dies with the
// process.
<*
 Give the cursor back before the window goes.

 A process that exits while the pointer is locked leaves the cursor hidden and
 decoupled for the whole session — `[NSCursor hide]` is a global counter and
 `CGAssociateMouseAndCursorPosition` is a global switch, and neither is undone
 by a window closing. The only fix from the user's side is logging out.
*>
fn void Window.free(&self)
{
	self.setPointerLock(false);
	self.src.text.free();
	if (darwin_drops_ready)
	{
		darwin_drops.free();
		darwin_drops_ready = false;
	}
	self.src.layer.release();
	self.src.window.release();
}

// Dynamic library loading (POSIX, available on macOS)
extern fn void* dlopen(char* filename, int flags) @cname("dlopen");
extern fn void* dlsym(void* handle, char* symbol) @cname("dlsym");
extern fn int dlclose(void* handle) @cname("dlclose");

const int RTLD_LAZY = 1;

struct VkMetalSurfaceCreateInfo
{
	uint sType;
	void* pNext;
	uint flags;
	void* pLayer;
}

alias VkCreateSurfaceFn = fn int(void*, void*, void*, void*);
alias VkSurface = void*;

// Callers that link Vulkan themselves pass vkGetInstanceProcAddr in. This is not
// a convenience: a statically linked loader is built with hidden visibility, so
// its symbols cannot be reached with dlsym -- there is no library to open and no
// exported symbol to find. Left null, the old behaviour stands and the system
// loader is opened by name.
alias VkGetInstanceProcAddrFn = fn void*(void*, char*);

fn VkSurface? Window.create_vk_surface(&self, void* vk_instance, VkGetInstanceProcAddrFn get_instance_proc_addr = null)
{
	VkCreateSurfaceFn create_fn = null;
	void* vk_lib = null;

	if (get_instance_proc_addr != null)
	{
		create_fn = (VkCreateSurfaceFn)get_instance_proc_addr(vk_instance, "vkCreateMetalSurfaceEXT");
	}

	if (create_fn == null)
	{
		vk_lib = dlopen("libvulkan.1.dylib", RTLD_LAZY);
		if (vk_lib == null) return FAILED_OPENING_WINDOW~;

		create_fn = (VkCreateSurfaceFn)dlsym(vk_lib, "vkCreateMetalSurfaceEXT");
		if (create_fn == null) return FAILED_OPENING_WINDOW~;
	}
	defer { if (vk_lib != null) dlclose(vk_lib); }

	VkMetalSurfaceCreateInfo create_info = {
		.sType = 1000217000,
		.pNext = null,
		.flags = 0,
		.pLayer = (void*)self.src.layer.id,
	};

	void* surface;
	int result = create_fn(vk_instance, &create_info, null, &surface);
	if (result != 0) return FAILED_OPENING_WINDOW~;

	return surface;
}

// macOS NSEvent types (for internal use)
enum DarwinEventType : uint (uint value)
{
	EMPTY_KEY           { 0 },
	LEFT_MOUSE_DOWN     { 1 },
	LEFT_MOUSE_UP       { 2 },
	RIGHT_MOUSE_DOWN    { 3 },
	RIGHT_MOUSE_UP      { 4 },
	MOUSE_MOVED         { 5 },
	LEFT_MOUSE_DRAGGED  { 6 },
	RIGHT_MOUSE_DRAGGED { 7 },
	MOUSE_ENTERED       { 8 },
	MOUSE_EXITED        { 9 },
	KEY_PRESSED         { 10 },
	KEY_RELEASED        { 11 },
	FLAGS_CHANGED       { 12 },
	APPKIT_DEFINED      { 13 },
	SYSTEM_DEFINED      { 14 },
	APPLICATION_DEFINED { 15 },
	PERIODIC            { 16 },
	CURSOR_UPDATE       { 17 },
	SCROLL_WHEEL        { 22 },
	TABLET_POINT        { 23 },
	TABLET_PROXIMITY    { 24 },
	OTHER_MOUSE_DOWN    { 25 },
	OTHER_MOUSE_UP      { 26 },
	OTHER_MOUSE_DRAGGED { 27 },
	GESTURE             { 29 },
	MAGNIFY             { 30 },
	SWIPE               { 31 },
	ROTATE              { 18 },
	BEGIN_GESTURE       { 19 },
	END_GESTURE         { 20 },
	SMART_MAGNIFY       { 32 },
	QUICK_LOOK          { 33 },
	PRESSURE            { 34 },
	DIRECT_TOUCH        { 37 },
	CHANGE_MODE         { 38 },
}

// Device-dependent modifier bits carried in an NSEvent's modifierFlags. The
// documented masks (NSEventModifierFlagControl 0x40000 and friends) fold the
// two sides of the keyboard together; these lower bits are what tells left
// from right. Caps lock has no side and reports the latch, not the key.
const int NX_LCTRL       = 0x0000_0001;
const int NX_RCTRL       = 0x0000_2000;
const int NX_LSHIFT      = 0x0000_0002;
const int NX_RSHIFT      = 0x0000_0004;
const int NX_LCMD        = 0x0000_0008;
const int NX_RCMD        = 0x0000_0010;
const int NX_LALT        = 0x0000_0020;
const int NX_RALT        = 0x0000_0040;
const int NX_ALPHA_SHIFT = 0x0001_0000;

<*
 Latch every modifier from one flagsChanged event.

 A flagsChanged event carries no up/down of its own — only the new state of
 the whole set — so all of them are rewritten each time rather than just the
 key whose keycode changed. That costs nothing and resyncs the cases where an
 edge was never delivered: a modifier pressed while another app had focus,
 released while ours does, would otherwise stay latched down forever.
*>
fn void apply_modifier_flags(EventMap* map, EventLog* log, int mods)
{
	set_modifier(map, log, LEFT_CTRL,   (mods & NX_LCTRL) != 0);
	set_modifier(map, log, RIGHT_CTRL,  (mods & NX_RCTRL) != 0);
	set_modifier(map, log, LEFT_SHIFT,  (mods & NX_LSHIFT) != 0);
	set_modifier(map, log, RIGHT_SHIFT, (mods & NX_RSHIFT) != 0);
	set_modifier(map, log, LEFT_SUPER,  (mods & NX_LCMD) != 0);
	set_modifier(map, log, RIGHT_SUPER, (mods & NX_RCMD) != 0);
	set_modifier(map, log, LEFT_ALT,    (mods & NX_LALT) != 0);
	set_modifier(map, log, RIGHT_ALT,   (mods & NX_RALT) != 0);
	set_modifier(map, log, CAPS_LOCK,   (mods & NX_ALPHA_SHIFT) != 0);
}

<*
 One modifier, latched, and logged only when it actually changed.

 Every flagsChanged rewrites the whole set, so eight of the nine calls above are
 usually saying what the map already says. Logging those would report a shift
 press every time control was touched — the map's own previous answer is where
 the edge is, and it is already right there.
*>
fn void set_modifier(EventMap* map, EventLog* log, EventKey key, bool down) @local
{
	if (map.is_pressed(key) == down) return;
	map.set(key, down);
	log.push_key(key, down);
}

// Convert macOS keycode to unified EventKey
fn EventKey darwinKeycodeToEventKey(int keycode)
{
	switch (keycode)
	{
		// Letters
		case 0:
			return A;
		case 11:
			return B;
		case 8:
			return C;
		case 2:
			return D;
		case 14:
			return E;
		case 3:
			return F;
		case 5:
			return G;
		case 4:
			return H;
		case 34:
			return I;
		case 38:
			return J;
		case 40:
			return K;
		case 37:
			return L;
		case 46:
			return M;
		case 45:
			return N;
		case 31:
			return O;
		case 35:
			return P;
		case 12:
			return Q;
		case 15:
			return R;
		case 1:
			return S;
		case 17:
			return T;
		case 32:
			return U;
		case 9:
			return V;
		case 13:
			return W;
		case 7:
			return X;
		case 16:
			return Y;
		case 6:
			return Z;
			// Number row
		case 29:
			return KEY_0;
		case 18:
			return KEY_1;
		case 19:
			return KEY_2;
		case 20:
			return KEY_3;
		case 21:
			return KEY_4;
		case 23:
			return KEY_5;
		case 22:
			return KEY_6;
		case 26:
			return KEY_7;
		case 28:
			return KEY_8;
		case 25:
			return KEY_9;
			// Special keys
		case 53:
			return ESCAPE;
		case 36:
			return RETURN;
		case 49:
			return SPACE;
		// The key labelled "delete" on a Mac keyboard is Backspace: it deletes
		// backwards, and Apple's constant for it is kVK_Delete. The one that
		// deletes forwards — fn+delete, or the dedicated key on a full-size
		// keyboard — is kVK_ForwardDelete, and that is the one X11 and Win32 call
		// Delete. Mapping them by name rather than by behaviour swaps them, which
		// leaves a text field that will not erase the character just typed.
		case 51:
			return BACKSPACE; // kVK_Delete
		case 48:
			return TAB;
		case 117:
			return DELETE; // kVK_ForwardDelete
		case 57:
			return CAPS_LOCK;
			// Modifier keys
		case 56:
			return LEFT_SHIFT;
		case 60:
			return RIGHT_SHIFT;
		case 59:
			return LEFT_CTRL;
		case 62:
			return RIGHT_CTRL;
		case 58:
			return LEFT_ALT; // Option
		case 61:
			return RIGHT_ALT; // Right Option
		case 55:
			return LEFT_SUPER; // Command
		case 54:
			return RIGHT_SUPER; // Right Command
		case 110:
			return MENU; // Context menu (if present)
			// Arrow keys
		case 123:
			return LEFT_ARROW;
		case 124:
			return RIGHT_ARROW;
		case 125:
			return DOWN_ARROW;
		case 126:
			return UP_ARROW;
			// Numpad
		case 71:
			return NUMLOCK;
		case 82:
			return NUM_0;
		case 83:
			return NUM_1;
		case 84:
			return NUM_2;
		case 85:
			return NUM_3;
		case 86:
			return NUM_4;
		case 87:
			return NUM_5;
		case 88:
			return NUM_6;
		case 89:
			return NUM_7;
		case 91:
			return NUM_8;
		case 92:
			return NUM_9;
		case 76:
			return KP_RETURN;
		case 69:
			return KP_ADD;
		case 78:
			return KP_SUBTRACT;
		case 67:
			return KP_MULTIPLY;
		case 75:
			return KP_DIVIDE;
		case 65:
			return KP_DECIMAL;
			// Function keys
		case 122:
			return F1;
		case 120:
			return F2;
		case 99:
			return F3;
		case 118:
			return F4;
		case 96:
			return F5;
		case 97:
			return F6;
		case 98:
			return F7;
		case 100:
			return F8;
		case 101:
			return F9;
		case 109:
			return F10;
		case 103:
			return F11;
		case 111:
			return F12;
		case 105:
			return F13;
		case 107:
			return F14;
		case 113:
			return F15;
		case 106:
			return F16;
		case 64:
			return F17;
		case 79:
			return F18;
		case 80:
			return F19;
		case 90:
			return F20;
			// Navigation
		case 115:
			return HOME;
		case 119:
			return END;
		case 116:
			return PAGE_UP;
		case 121:
			return PAGE_DOWN;
		case 114:
			return INSERT; // Help key acts as Insert
			// Punctuation and symbols
		case 27:
			return MINUS;
		case 24:
			return EQUALS;
		case 33:
			return LEFT_BRACKET;
		case 30:
			return RIGHT_BRACKET;
		case 42:
			return BACKSLASH;
		case 41:
			return SEMICOLON;
		case 39:
			return APOSTROPHE;
		case 50:
			return GRAVE;
		case 43:
			return COMMA;
		case 47:
			return PERIOD_KEY;
		case 44:
			return SLASH_KEY;
		default:
			return EMPTY_KEY;
	}
}

// The clipboard, kept inside this process: this backend does not reach the
// system's yet, so a copy is only pasteable here.
String local_clipboard @private;

fn void Window.set_clipboard(&self, String text)
{
	if (local_clipboard.ptr != null) local_clipboard.free(mem);
	local_clipboard = text.copy(mem);
}

fn String Window.get_clipboard(&self, Allocator alloc) => local_clipboard.copy(alloc);

fn String Window.take_drops(&self, Allocator alloc)
{
	if (!darwin_drops_ready || darwin_drops.len() == 0) return "".copy(alloc);
	String paths = darwin_drops.str_view().copy(alloc);
	darwin_drops.clear();
	return paths;
}
