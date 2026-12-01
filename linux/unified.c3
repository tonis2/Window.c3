<*
 Linux display-server auto-detection and polymorphic backend dispatch (Wayland / X11).
*>
module c3w::linux @feat(LINUX) @link("dl");
import c3w, c3w::wayland, c3w::x11, std::os::env;

<* Active Linux display server backend. *>
enum BackendType : char
{
	NONE,
	WAYLAND,
	X11,
}

<*
 Operations every Linux display backend (Wayland, X11) implements.

 Keeps LinuxWindow free of type-tag switches and void* casts.
*>
interface LinuxBackend
{
	fn void poll(InputState* input, bool wait);
	fn void wake();
	fn float[<2>] raw_mouse_pos();
	fn int[<2>] size();
	fn float scale();
	fn void set_size(int width, int height);
	fn void set_title(String title);
	fn void set_cursor(CursorShape shape);
	fn void set_fullscreen(InputState* input, bool on);
	fn void maximize();
	fn void set_minimized(bool minimized);
	fn void set_pointer_lock(InputState* input, bool locked);
	fn float[<2>] locked_delta(float[<2>] window_size);
	fn void set_clipboard(String text);
	fn String clipboard(Allocator allocator);
	fn String take_drops(Allocator allocator);
	fn VkSurface? create_vk_surface(void* vk_instance, VkGetInstanceProcAddrFn get_proc);
	fn void free();
}

<* Linux platform window wrapper holding the runtime-selected backend. *>
struct LinuxWindow
{
	BackendType backend_kind;
	<* Heap-allocated WaylandWindow* or X11Window*, owned by LinuxWindow. *>
	LinuxBackend backend;
}

<* Detect which Linux display server to connect to (respecting X11/WAYLAND features and XDG_SESSION_TYPE). *>
fn BackendType detect_backend()
{
	$switch:
		$case $feat(X11):
			if (x11::available()) return X11;
		$case $feat(WAYLAND):
			if (wayland::available()) return WAYLAND;
	$endswitch

	@pool()
	{
		if (try session = env::tget_var("XDG_SESSION_TYPE"))
		{
			if (session == "wayland")
			{
				if (wayland::available()) return WAYLAND;
				if (x11::available()) return X11;
			}
			else if (session == "x11")
			{
				if (x11::available()) return X11;
			}
		}
	};

	if (wayland::available()) return WAYLAND;
	if (x11::available()) return X11;
	return NONE;
}

<* Open a Wayland or X11 window. *>
fn void? LinuxWindow.open(&self, Params params, String name)
{
	BackendType kind = detect_backend();
	switch (kind)
	{
		case WAYLAND:
			WaylandWindow* wl = mem::new(WaylandWindow);
			defer (catch err) mem::free(wl);
			wl.create(params, name)!;
			self.backend_kind = WAYLAND;
			self.backend = wl;
		case X11:
			X11Window* xw = mem::new(X11Window);
			defer (catch err) mem::free(xw);
			xw.create(params, name)!;
			self.backend_kind = X11;
			self.backend = xw;
		case NONE:
			return c3w::FAILED_OPENING_WINDOW~;
	}
}

<* Release the backend and free its heap allocation. *>
fn void LinuxWindow.free(&self)
{
	if (!self.backend) return;
	self.backend.free();
	mem::free(self.backend.ptr);
	self.backend = null;
	self.backend_kind = NONE;
}

fn void LinuxWindow.poll(&self, InputState* input, bool wait)
{
	if (self.backend) self.backend.poll(input, wait);
}

fn void LinuxWindow.wake(&self)
{
	if (self.backend) self.backend.wake();
}

// Both X11 and Wayland report top-left logical coordinates; flip Y to bottom-left.
fn float[<2>] LinuxWindow.mouse_pos(&self, float height)
{
	if (!self.backend) return { 0, 0 };
	float[<2>] pos = self.backend.raw_mouse_pos();
	return { pos.x, height - pos.y };
}

fn void LinuxWindow.finish_mouse(&self, InputState* input, float[<2>] window_size)
{
	if (!self.backend) return;
	float[<2>] pos = self.mouse_pos(window_size.y);
	if (input.pointer_locked)
	{
		input.mouse_delta = self.backend.locked_delta(window_size);
		input.seed_mouse(pos);
		return;
	}
	input.track_mouse_delta(pos);
}

fn int[<2>] LinuxWindow.size(&self) => self.backend ? self.backend.size() : (int[<2>]) { 0, 0 };
fn float LinuxWindow.scale(&self) => self.backend ? self.backend.scale() : 1.0;
fn void LinuxWindow.set_size(&self, int width, int height) { if (self.backend) self.backend.set_size(width, height); }
fn void LinuxWindow.set_title(&self, String title) { if (self.backend) self.backend.set_title(title); }
fn void LinuxWindow.set_cursor(&self, CursorShape shape) { if (self.backend) self.backend.set_cursor(shape); }
fn void LinuxWindow.set_fullscreen(&self, InputState* input, bool on) { if (self.backend) self.backend.set_fullscreen(input, on); }
fn void LinuxWindow.maximize(&self) { if (self.backend) self.backend.maximize(); }
fn void LinuxWindow.set_minimized(&self, bool minimized) { if (self.backend) self.backend.set_minimized(minimized); }
fn void LinuxWindow.set_pointer_lock(&self, InputState* input, bool locked) { if (self.backend) self.backend.set_pointer_lock(input, locked); }
fn void LinuxWindow.set_clipboard(&self, String text) { if (self.backend) self.backend.set_clipboard(text); }

fn String LinuxWindow.clipboard(&self, Allocator allocator)
{
	if (!self.backend) return {};
	return self.backend.clipboard(allocator);
}

fn String LinuxWindow.take_drops(&self, Allocator allocator)
{
	if (!self.backend) return {};
	return self.backend.take_drops(allocator);
}

fn VkSurface? LinuxWindow.create_vk_surface(&self, void* vk_instance, VkGetInstanceProcAddrFn get_proc)
{
	if (!self.backend) return c3w::SURFACE_CREATION_FAILED~;
	return self.backend.create_vk_surface(vk_instance, get_proc);
}
