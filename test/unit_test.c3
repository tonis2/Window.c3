module c3w_tests @test;
import c3w, std::core::test;

fn void key_state_set_clear_and_value_copy()
{
	KeyState keys;
	keys.set(W, true);
	keys.set(LEFT_SHIFT, true);
	keys.set(EMPTY_KEY, true);

	test::@check(keys.is_pressed(W));
	test::@check(keys.is_pressed(LEFT_SHIFT));
	test::@check(!keys.is_pressed(EMPTY_KEY));
	test::@check(!keys.is_pressed(A));

	// Value-copy independence: mutating a copy must not affect the original.
	KeyState snapshot = keys;
	keys.set(W, false);
	test::@check(!keys.is_pressed(W));
	test::@check(snapshot.is_pressed(W));

	sz count = 0;
	snapshot.@each(; EventKey k)
	{
		count++;
		test::@check(k == W || k == LEFT_SHIFT);
	};
	test::eq(count, (sz)2);
}

fn void key_state_release_keys_keeps_mouse_buttons()
{
	KeyState keys;
	EventLog log;
	log.init(mem);
	defer log.free();

	keys.set(A, true);
	keys.set(SPACE, true);
	keys.set(LEFT_MOUSE, true);
	keys.set(MOUSE_5, true);

	keys.release_keys(&log);

	test::@check(!keys.is_pressed(A));
	test::@check(!keys.is_pressed(SPACE));
	test::@check(keys.is_pressed(LEFT_MOUSE));
	test::@check(keys.is_pressed(MOUSE_5));

	Event[] events = log.view();
	test::eq(events.len, (sz)2);
	foreach (ev : events)
	{
		test::eq(ev.type, EventType.KEY_RELEASED);
		test::@check(ev.key == A || ev.key == SPACE);
	}
}

fn void event_log_order_and_capacity()
{
	EventLog log;
	log.init(mem);
	defer log.free();
	log.push_key(EMPTY_KEY, true);
	test::eq(log.len(), (sz)0);

	log.push_key(W, true);
	log.push_key(W, false);
	log.push_button(LEFT_MOUSE, true);

	Event[] view = log.view();
	test::eq(view.len, (sz)3);
	test::eq(view[0].type, EventType.KEY_PRESSED);
	test::eq(view[0].key, EventKey.W);
	test::eq(view[1].type, EventType.KEY_RELEASED);
	test::eq(view[2].type, EventType.MOUSE_PRESSED);
	test::eq(view[2].key, EventKey.LEFT_MOUSE);

	// Past capacity, oldest transitions stay and newest are dropped cleanly.
	for (sz i = 0; i < c3w::MAX_EVENT_LOG + 32; i++) log.push_key(A, true);
	test::eq(log.len(), c3w::MAX_EVENT_LOG);
	test::eq(log.view()[0].key, EventKey.W);

	log.clear();
	test::eq(log.len(), (sz)0);
}

fn void input_state_frame_lifecycle_and_scroll()
{
	InputState input;
	input.init(mem);
	defer input.free();

	input.record_key(W, true);
	input.record_scroll(2.0, 0.0); // horizontal only must not latch vertical scroll keys
	test::@check(!input.keys.is_pressed(MOUSE_SCROLL_UP));
	test::@check(!input.keys.is_pressed(MOUSE_SCROLL_DOWN));
	test::eq(input.scroll_x, 2.0);

	input.record_scroll(0.0, 1.5, precise: true);
	test::@check(input.keys.is_pressed(MOUSE_SCROLL_UP));
	test::@check(input.scroll_precise);
	input.append_text("hi");
	test::eq(input.text.str_view(), "hi");

	input.begin_frame();
	test::@check(input.keys.is_pressed(W)); // latched keys persist
	test::@check(!input.keys.is_pressed(MOUSE_SCROLL_UP));
	test::eq(input.scroll_x, 0.0);
	test::eq(input.scroll_y, 0.0);
	test::@check(!input.scroll_precise);
	test::eq(input.text.str_view(), "");
	test::eq(input.event_log.len(), (sz)0);
}

fn void input_state_mouse_delta_tracking()
{
	InputState input;
	input.init(mem);
	defer input.free();

	// First reading establishes baseline with zero delta.
	input.track_mouse_delta({ 100, 200 });
	test::eq(input.mouse_delta.x, 0.0f);
	test::eq(input.mouse_delta.y, 0.0f);

	input.track_mouse_delta({ 115, 225 });
	test::eq(input.mouse_delta.x, 15.0f);
	test::eq(input.mouse_delta.y, 25.0f);

	// Seeding prevents a jump after pointer lock ends.
	input.seed_mouse({ 400, 300 });
	input.track_mouse_delta({ 405, 290 });
	test::eq(input.mouse_delta.x, 5.0f);
	test::eq(input.mouse_delta.y, -10.0f);

	input.reset_mouse_tracking();
	input.track_mouse_delta({ 10, 20 });
	test::eq(input.mouse_delta.x, 0.0f);
	test::eq(input.mouse_delta.y, 0.0f);
}

fn void input_state_local_clipboard()
{
	InputState input;
	input.init(mem);
	defer input.free();

	String empty = input.local_clipboard_copy(mem);
	test::eq(empty, "");
	empty.free(mem);

	input.set_local_clipboard("hello c3w");
	String copy = input.local_clipboard_copy(mem);
	defer copy.free(mem);
	test::eq(copy, "hello c3w");
}

module c3w_linux_tests @test @feat(LINUX);
import c3w, c3w::linux, c3w::wayland, std::core::test;

fn void scancodes_are_unique_and_roundtrip()
{
	foreach (key : EventKey::values)
	{
		if (key == EMPTY_KEY || key.is_mouse())
		{
			test::eq(key.code, 0u);
			continue;
		}
		test::gt(key.code, 0u);
		test::eq(linux::scancode_to_key(key.code), key);
	}
	test::eq(linux::scancode_to_key(104), EventKey.KP_RETURN);
	test::eq(linux::scancode_to_key(198), EventKey.F20);
	test::eq(linux::scancode_to_key(999), EventKey.EMPTY_KEY);
}

fn void fallback_scancode_to_text()
{
	test::eq(linux::scancode_to_text(38, false), (char)'a');
	test::eq(linux::scancode_to_text(38, true), (char)'A');
	test::eq(linux::scancode_to_text(10, false), (char)'1');
	test::eq(linux::scancode_to_text(10, true), (char)'!');
	test::eq(linux::scancode_to_text(65, false), (char)' ');
	test::eq(linux::scancode_to_text(9, false), (char)0); // Escape is non-printable
}

fn void uri_list_parses_local_files_only()
{
	DString out = dstring::new(mem);
	defer out.free();

	String payload = "# comment\r\n"
		"file:///tmp/hello%20world.glb\r\n"
		"file://localhost/home/user/caf%C3%A9.png\n"
		"file://remote.example/share/ignored.txt\r\n"
		"https://example.com/not-a-file\r\n"
		"file:///tmp/bad%ZZescape.txt\n";

	linux::uri_list_paths(payload, &out);
	test::eq(
		out.str_view(),
		"/tmp/hello world.glb\n/home/user/café.png\n/tmp/bad%ZZescape.txt\n"
	);
}

fn void wayland_scroll_value120_wheel_and_hires()
{
	InputState input;
	input.init(mem);
	defer input.free();

	WaylandScrollFrame frame;
	frame.set_source(WlAxisSource.WHEEL);
	frame.add_axis(0, -15.0);
	frame.add_value120(0, -120);
	frame.flush(&input);

	test::eq_approx(input.scroll_y, 1.0, delta: 1e-6);
	test::eq_approx(input.scroll_x, 0.0, delta: 1e-6);
	test::@check(!input.scroll_precise);
	test::@check(input.keys.is_pressed(MOUSE_SCROLL_UP));
	test::@check(!input.keys.is_pressed(MOUSE_SCROLL_DOWN));

	input.begin_frame();
	frame.set_source(WlAxisSource.WHEEL);
	frame.add_axis(0, 3.75);
	frame.add_value120(0, 30);
	frame.flush(&input);

	test::eq_approx(input.scroll_y, -0.25, delta: 1e-6);
	test::@check(!input.scroll_precise);
	test::@check(input.keys.is_pressed(MOUSE_SCROLL_DOWN));
	test::@check(!input.keys.is_pressed(MOUSE_SCROLL_UP));

	input.begin_frame();
	frame.set_source(WlAxisSource.WHEEL_TILT);
	frame.add_axis(1, 15.0);
	frame.add_value120(1, 120);
	frame.flush(&input);

	test::eq_approx(input.scroll_y, 0.0, delta: 1e-6);
	test::eq_approx(input.scroll_x, 1.0, delta: 1e-6);
	test::@check(!input.scroll_precise);
}

fn void wayland_scroll_discrete_v5_to_v7()
{
	InputState input;
	input.init(mem);
	defer input.free();

	WaylandScrollFrame frame;
	frame.set_source(WlAxisSource.WHEEL);
	frame.add_discrete(0, -1);
	frame.add_axis(0, -15.0);
	frame.flush(&input);

	test::eq_approx(input.scroll_y, 1.0, delta: 1e-6);
	test::eq_approx(input.scroll_x, 0.0, delta: 1e-6);
	test::@check(!input.scroll_precise);
	test::@check(input.keys.is_pressed(MOUSE_SCROLL_UP));
}

fn void wayland_scroll_trackpad_precise_points()
{
	InputState input;
	input.init(mem);
	defer input.free();

	WaylandScrollFrame frame;
	frame.set_source(WlAxisSource.FINGER);
	frame.add_axis(0, -6.0);
	frame.add_axis(1, 2.5);
	frame.flush(&input);

	test::eq_approx(input.scroll_y, 6.0, delta: 1e-6);
	test::eq_approx(input.scroll_x, 2.5, delta: 1e-6);
	test::@check(input.scroll_precise);
	test::@check(input.keys.is_pressed(MOUSE_SCROLL_UP));
}

fn void wayland_scroll_axis_only_fallback()
{
	InputState input;
	input.init(mem);
	defer input.free();

	WaylandScrollFrame frame;
	frame.add_axis(0, 15.0);
	frame.flush(&input);

	test::eq_approx(input.scroll_y, -1.0, delta: 1e-6);
	test::eq_approx(input.scroll_x, 0.0, delta: 1e-6);
	test::@check(!input.scroll_precise);
	test::@check(input.keys.is_pressed(MOUSE_SCROLL_DOWN));
}

fn void wayland_scroll_empty_frame_is_noop()
{
	InputState input;
	input.init(mem);
	defer input.free();

	WaylandScrollFrame frame;
	frame.set_source(WlAxisSource.FINGER);
	frame.flush(&input);

	test::eq_approx(input.scroll_y, 0.0, delta: 1e-6);
	test::eq_approx(input.scroll_x, 0.0, delta: 1e-6);
	test::@check(!input.scroll_precise);
	test::@check(!input.keys.is_pressed(MOUSE_SCROLL_UP));
	test::@check(!input.keys.is_pressed(MOUSE_SCROLL_DOWN));
}
