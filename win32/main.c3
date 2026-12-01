<*
 Windows (Win32) window backend.

 Uses std::os::win32 bindings for standard User32/Kernel32 calls, keeping only
 the few DPI and cursor APIs not yet present in the standard library.
*>
module c3w::win32_backend @feat(WIN32);
import c3w, std::os, std::os::win32;

// Messages and constants not defined in std::os::win32.
const uint WM_DESTROY     @local = 0x0002;
const uint WM_KILLFOCUS   @local = 0x0008;
const uint WM_SETCURSOR   @local = 0x0020;
const uint WM_SYSCOMMAND  @local = 0x0112;
const uint WM_DROPFILES   @local = 0x0233;
const uint WM_APP_WAKE    @local = 0x8001;
const uint SC_KEYMENU     @local = 0xF100;

constset ClassStyle : inline uint
{
	VREDRAW = 0x0001,
	HREDRAW = 0x0002,
	OWNDC   = 0x0020,
}

constset SwpFlag : inline uint
{
	NOSIZE        = 0x0001,
	NOMOVE        = 0x0002,
	NOZORDER      = 0x0004,
	NOACTIVATE    = 0x0010,
	FRAMECHANGED  = 0x0020,
	NOOWNERZORDER = 0x0200,
}

const uint MONITOR_DEFAULTTONEAREST @local = 2;
const iptr COLOR_WINDOW @local = 5;
const float WHEEL_DELTA @local = 120.0;
const float USER_DEFAULT_SCREEN_DPI @local = 96.0;
const void* DPI_PER_MONITOR_AWARE_V2 @local = (void*)(uptr)(iptr)-4;

// Standard 44-byte Win32 WINDOWPLACEMENT (std::os::win32 includes a Mac-only rcDevice tail).
struct WindowPlacement @local
{
	Win32_UINT length;
	Win32_UINT flags;
	Win32_UINT show_cmd;
	Win32_POINT pt_min_position;
	Win32_POINT pt_max_position;
	Win32_RECT rc_normal_position;
}

struct VkWin32SurfaceCreateInfo @local
{
	uint s_type;
	void* p_next;
	uint flags;
	void* hinstance;
	void* hwnd;
}

// Win32 APIs not declared in std::os::win32.
extern fn Win32_BOOL get_window_placement_44(Win32_HWND hwnd, WindowPlacement* p) @cname("GetWindowPlacement") @local;
extern fn Win32_BOOL set_window_placement_44(Win32_HWND hwnd, WindowPlacement* p) @cname("SetWindowPlacement") @local;
extern fn CInt show_cursor(Win32_BOOL show) @cname("ShowCursor") @local;
extern fn uint get_dpi_for_window(Win32_HWND hwnd) @cname("GetDpiForWindow") @local;
extern fn uint get_dpi_for_system() @cname("GetDpiForSystem") @local;
extern fn Win32_BOOL set_process_dpi_awareness_context(void* ctx) @cname("SetProcessDpiAwarenessContext") @local;

// Cursor resource IDs (std::os::win32 IDC_*), indexed by CursorShape.ordinal.
const uptr[CursorShape::len] WIN32_CURSORS @local = {
	[CursorShape.ARROW.ordinal]         = win32::IDC_ARROW,
	[CursorShape.POINTING_HAND.ordinal] = win32::IDC_HAND,
	[CursorShape.IBEAM.ordinal]         = win32::IDC_IBEAM,
	[CursorShape.CROSSHAIR.ordinal]     = win32::IDC_CROSS,
	[CursorShape.OPEN_HAND.ordinal]     = win32::IDC_HAND,
	[CursorShape.CLOSED_HAND.ordinal]   = win32::IDC_SIZEALL,
	[CursorShape.RESIZE_H.ordinal]      = win32::IDC_SIZEWE,
	[CursorShape.RESIZE_V.ordinal]      = win32::IDC_SIZENS,
};

// Shell32 drag-and-drop API loaded dynamically so downstream apps need not link shell32.lib.
typedef HDrop @local = void*;
alias FnDragAcceptFiles @local = fn void(Win32_HWND hwnd, Win32_BOOL accept);
alias FnDragQueryFileW @local = fn uint(HDrop drop, uint index, Win32_WCHAR* file, uint buf_len);
alias FnDragFinish @local = fn void(HDrop drop);

struct Shell32Api @local
{
	FnDragAcceptFiles drag_accept_files;
	FnDragQueryFileW drag_query_file_w;
	FnDragFinish drag_finish;
}

Shell32Api shell32 @local;
bool shell32_tried @local;

fn bool load_shell32() @local
{
	if (!shell32_tried)
	{
		shell32_tried = true;
		DylibHandle lib = os::dlopen("shell32.dll");
		if (lib)
		{
			bool ok = c3w::@load_sym(shell32.drag_accept_files, lib, "DragAcceptFiles")
				&& c3w::@load_sym(shell32.drag_query_file_w, lib, "DragQueryFileW")
				&& c3w::@load_sym(shell32.drag_finish, lib, "DragFinish");
			if (!ok)
			{
				shell32 = {};
				lib.close();
			}
		}
	}
	return shell32.drag_accept_files != null;
}

fn void receive_drop(ProcState* state, HDrop drop) @local
{
	if (!drop || !load_shell32()) return;
	defer shell32.drag_finish(drop);
	if (!state) return;

	uint count = shell32.drag_query_file_w(drop, 0xFFFFFFFF, null, 0);
	for (uint i = 0; i < count; i++)
	{
		uint len = shell32.drag_query_file_w(drop, i, null, 0);
		if (len == 0) continue;
		@pool()
		{
			Win32_WCHAR[] wide = mem::talloc_array(Win32_WCHAR, (sz)len + 1);
			uint got = shell32.drag_query_file_w(drop, i, wide.ptr, len + 1);
			if (got > 0)
			{
				if (try String utf8 = string::tfrom_utf16(wide[:got]))
				{
					state.drops.append(utf8);
					state.drops.append_char('\n');
				}
			}
		};
	}
}

// Heap-allocated per-window state stored in GWLP_USERDATA for window_proc.
struct ProcState @local
{
	bool close_requested;
	bool keyboard_lost;
	Win32_HCURSOR cursor;
	DString drops;
}

<* Win32 window state. Owned by c3w::Window. *>
struct Win32Window
{
	Win32_HWND hwnd;
	Win32_HINSTANCE instance;
	Win32_HDC hdc;
	<* Shared with window_proc via GWLP_USERDATA; owned by Win32Window. *>
	ProcState* proc_state;
	// High UTF-16 surrogate held between paired WM_CHAR messages.
	Win32_WCHAR pending_surrogate;
	WindowPlacement saved_placement;
	Win32_LONG_PTR saved_style;
}

bool class_registered @local;

fn Win32_LRESULT window_proc(Win32_HWND hwnd, Win32_UINT msg, Win32_WPARAM wparam, Win32_LPARAM lparam) @local
{
	ProcState* state = (ProcState*)(uptr)win32::getWindowLongPtrW(hwnd, win32::GWLP_USERDATA);

	switch (msg)
	{
		case win32::WM_CLOSE:
			if (state) state.close_requested = true;
			return 0;

		case WM_DESTROY:
			return 0;

		case WM_KILLFOCUS:
			if (state) state.keyboard_lost = true;
			return win32::defWindowProcW(hwnd, msg, wparam, lparam);

		case WM_SETCURSOR:
			if (state && state.cursor && ((uint)lparam & 0xFFFF) == win32::HTCLIENT)
			{
				win32::setCursor(state.cursor);
				return 1;
			}
			return win32::defWindowProcW(hwnd, msg, wparam, lparam);

		case WM_SYSCOMMAND:
			// Suppress Alt-activated window menu so it does not stall the loop.
			if (((uint)wparam & 0xFFF0) == SC_KEYMENU) return 0;
			return win32::defWindowProcW(hwnd, msg, wparam, lparam);

		case WM_DROPFILES:
			receive_drop(state, (HDrop)(uptr)wparam);
			return 0;

		default:
			return win32::defWindowProcW(hwnd, msg, wparam, lparam);
	}
}

<* Open a DPI-aware Win32 window sized so its client area matches params. *>
fn void? Win32Window.open(&self, Params params, String name) => @pool()
{
	set_process_dpi_awareness_context(DPI_PER_MONITOR_AWARE_V2);

	uint dpi = get_dpi_for_system();
	if (dpi == 0) dpi = (uint)USER_DEFAULT_SCREEN_DPI;
	int client_w = (int)((float)params.width * (float)dpi / USER_DEFAULT_SCREEN_DPI);
	int client_h = (int)((float)params.height * (float)dpi / USER_DEFAULT_SCREEN_DPI);

	Win32_HINSTANCE instance = (Win32_HINSTANCE)win32::getModuleHandleW(null);
	WString class_wide = "c3w_window_class".to_temp_wstring() ?? c3w::FAILED_OPENING_WINDOW~!;
	WString title_wide = name.to_temp_wstring() ?? c3w::FAILED_OPENING_WINDOW~!;

	if (!class_registered)
	{
		Win32_WNDCLASSEXW wc = {
			.cbSize = Win32_WNDCLASSEXW::size,
			.style = ClassStyle.HREDRAW | ClassStyle.VREDRAW | ClassStyle.OWNDC,
			.lpfnWndProc = &window_proc,
			.hInstance = instance,
			.hIcon = win32::loadIconW(null, (Win32_LPCWSTR)(uptr)win32::IDI_APPLICATION),
			.hCursor = win32::loadCursorW(null, (Win32_LPCWSTR)(uptr)win32::IDC_ARROW),
			.hbrBackground = (Win32_HBRUSH)(uptr)(COLOR_WINDOW + 1),
			.lpszClassName = (Win32_LPCWSTR)class_wide,
		};
		if (win32::registerClassExW(&wc) == 0) return c3w::FAILED_OPENING_WINDOW~;
		class_registered = true;
	}

	// Adjust client rect so the drawable area matches the requested logical size.
	Win32_RECT rect = { 0, 0, client_w, client_h };
	win32::adjustWindowRectEx(&rect, win32::WS_OVERLAPPEDWINDOW, 0, 0);

	defer (catch err) self.free();

	self.instance = instance;
	self.hwnd = win32::createWindowExW(
		0,
		(Win32_LPCWSTR)class_wide,
		(Win32_LPCWSTR)title_wide,
		win32::WS_OVERLAPPEDWINDOW,
		params.x,
		params.y,
		rect.right - rect.left,
		rect.bottom - rect.top,
		null,
		null,
		instance,
		null
	);
	if (!self.hwnd) return c3w::FAILED_OPENING_WINDOW~;

	self.proc_state = mem::new(ProcState);
	self.proc_state.cursor = win32::loadCursorW(null, (Win32_LPCWSTR)(uptr)win32::IDC_ARROW);
	self.proc_state.drops.init(mem);
	win32::setWindowLongPtrW(self.hwnd, win32::GWLP_USERDATA, (Win32_LONG_PTR)(iptr)self.proc_state);
	if (load_shell32()) shell32.drag_accept_files(self.hwnd, 1);

	self.hdc = win32::getDC(self.hwnd);
	win32::showWindow(self.hwnd, win32::SW_SHOW);
	win32::updateWindow(self.hwnd);
}

fn void Win32Window.free(&self)
{
	if (self.hwnd)
	{
		win32::setWindowLongPtrW(self.hwnd, win32::GWLP_USERDATA, 0);
		if (self.hdc)
		{
			win32::releaseDC(self.hwnd, self.hdc);
			self.hdc = null;
		}
		win32::destroyWindow(self.hwnd);
		self.hwnd = null;
	}
	if (self.proc_state)
	{
		self.proc_state.drops.free();
		mem::free(self.proc_state);
		self.proc_state = null;
	}
}

fn void Win32Window.wake(&self)
{
	if (self.hwnd) win32::postMessageW(self.hwnd, WM_APP_WAKE, 0, 0);
}

fn void Win32Window.poll(&self, InputState* input, bool wait)
{
	Win32_MSG msg;
	bool first = true;

	while (true)
	{
		Win32_BOOL got;
		if (first && wait)
		{
			got = win32::getMessageW(&msg, null, 0, 0);
			if (got <= 0)
			{
				if (got == 0) input.close_requested = true;
				break;
			}
		}
		else
		{
			got = win32::peekMessageW(&msg, null, 0, 0, win32::PM_REMOVE);
			if (got == 0) break;
		}
		first = false;

		win32::translateMessage(&msg);
		win32::dispatchMessage(&msg);

		switch (msg.message)
		{
			case WM_APP_WAKE:
				break;

			case win32::WM_QUIT:
				input.close_requested = true;

			case win32::WM_KEYDOWN:
			case win32::WM_SYSKEYDOWN:
				input.record_key(vk_to_key((uint)msg.wParam), true);

			case win32::WM_KEYUP:
			case win32::WM_SYSKEYUP:
				input.record_key(vk_to_key((uint)msg.wParam), false);

			case win32::WM_CHAR:
				self.append_typed(input, (Win32_WCHAR)(msg.wParam & 0xFFFF));

			case win32::WM_LBUTTONDOWN: input.record_button(LEFT_MOUSE, true);
			case win32::WM_LBUTTONUP:   input.record_button(LEFT_MOUSE, false);
			case win32::WM_RBUTTONDOWN: input.record_button(RIGHT_MOUSE, true);
			case win32::WM_RBUTTONUP:   input.record_button(RIGHT_MOUSE, false);
			case win32::WM_MBUTTONDOWN: input.record_button(MIDDLE_MOUSE, true);
			case win32::WM_MBUTTONUP:   input.record_button(MIDDLE_MOUSE, false);

			case win32::WM_XBUTTONDOWN:
			case win32::WM_XBUTTONUP:
				bool down = msg.message == win32::WM_XBUTTONDOWN;
				ushort xbtn = (ushort)((msg.wParam >> 16) & 0xFFFF);
				if (xbtn == 1) input.record_button(MOUSE_4, down);
				if (xbtn == 2) input.record_button(MOUSE_5, down);

			case win32::WM_MOUSEWHEEL:
				short delta = (short)((msg.wParam >> 16) & 0xFFFF);
				input.record_scroll(0, (double)delta / WHEEL_DELTA);

			case win32::WM_MOUSEHWHEEL:
				short h_delta = (short)((msg.wParam >> 16) & 0xFFFF);
				input.record_scroll((double)h_delta / WHEEL_DELTA, 0);

			default:
				break;
		}
	}

	if (self.proc_state)
	{
		if (self.proc_state.close_requested) input.close_requested = true;
		if (self.proc_state.keyboard_lost)
		{
			self.proc_state.keyboard_lost = false;
			input.release_keys();
		}
	}
}

// Decode a UTF-16 code unit (handling surrogate pairs) into UTF-8 typed text.
fn void Win32Window.append_typed(&self, InputState* input, Win32_WCHAR unit)
{
	if (unit >= 0xD800 && unit <= 0xDBFF)
	{
		self.pending_surrogate = unit;
		return;
	}

	Char32 c = unit;
	if (unit >= 0xDC00 && unit <= 0xDFFF)
	{
		if (self.pending_surrogate == 0) return;
		c = 0x10000
			+ (((Char32)self.pending_surrogate - 0xD800) << 10)
			+ ((Char32)unit - 0xDC00);
	}
	self.pending_surrogate = 0;

	if (c < 0x20 || c == 0x7F) return;
	input.append_char32(c);
}

fn float Win32Window.scale(&self)
{
	if (!self.hwnd) return 1.0;
	uint dpi = get_dpi_for_window(self.hwnd);
	return dpi > 0 ? (float)dpi / USER_DEFAULT_SCREEN_DPI : 1.0f;
}

fn int[<2>] Win32Window.size(&self)
{
	if (!self.hwnd) return { 0, 0 };
	Win32_RECT client;
	if (!win32::getClientRect(self.hwnd, &client)) return { 0, 0 };
	float s = self.scale();
	return { (int)((float)(client.right - client.left) / s), (int)((float)(client.bottom - client.top) / s) };
}

fn float[<2>] Win32Window.mouse_pos(&self, float height)
{
	if (!self.hwnd) return { 0, 0 };
	Win32_POINT pt;
	win32::getCursorPos(&pt);
	win32::screenToClient(self.hwnd, &pt);

	Win32_RECT client;
	if (!win32::getClientRect(self.hwnd, &client)) return { 0, 0 };

	float s = self.scale();
	float bottom_up = (float)(client.bottom - client.top) - (float)pt.y;
	return { (float)pt.x / s, bottom_up / s };
}

fn void Win32Window.finish_mouse(&self, InputState* input, float[<2>] window_size)
{
	input.track_mouse_delta(self.mouse_pos(window_size.y));
	if (input.pointer_locked) self.keep_pointer_centred(input, false);
}

fn void Win32Window.set_cursor(&self, CursorShape shape)
{
	Win32_HCURSOR cursor = win32::loadCursorW(null, (Win32_LPCWSTR)WIN32_CURSORS[shape.ordinal]);
	if (self.proc_state) self.proc_state.cursor = cursor;
	win32::setCursor(cursor);
}

fn void Win32Window.set_pointer_lock(&self, InputState* input, bool locked)
{
	if (locked == input.pointer_locked) return;
	input.pointer_locked = locked;

	if (!locked)
	{
		win32::clipCursor(null);
		show_cursor(1);
		return;
	}

	show_cursor(0);
	self.clip_to_client();
	self.keep_pointer_centred(input, true);
}

fn void Win32Window.clip_to_client(&self)
{
	Win32_RECT client;
	if (!win32::getClientRect(self.hwnd, &client)) return;

	Win32_POINT tl = { client.left, client.top };
	Win32_POINT br = { client.right, client.bottom };
	if (!win32::clientToScreen(self.hwnd, &tl) || !win32::clientToScreen(self.hwnd, &br)) return;

	Win32_RECT screen = { tl.x, tl.y, br.x, br.y };
	win32::clipCursor(&screen);
}

fn void Win32Window.keep_pointer_centred(&self, InputState* input, bool force)
{
	Win32_RECT client;
	if (!win32::getClientRect(self.hwnd, &client)) return;
	int w = client.right - client.left;
	int h = client.bottom - client.top;
	if (w <= 0 || h <= 0) return;

	if (!force)
	{
		Win32_POINT local;
		if (!win32::getCursorPos(&local) || !win32::screenToClient(self.hwnd, &local)) return;
		int mx = w / 4;
		int my = h / 4;
		if (local.x > mx && local.x < w - mx && local.y > my && local.y < h - my) return;
	}

	Win32_POINT centre = { w / 2, h / 2 };
	if (!win32::clientToScreen(self.hwnd, &centre)) return;
	win32::setCursorPos(centre.x, centre.y);
	input.reset_mouse_tracking();
}

fn void Win32Window.set_size(&self, int width, int height)
{
	if (!self.hwnd) return;
	Win32_RECT frame;
	Win32_RECT client;
	if (!win32::getWindowRect(self.hwnd, &frame) || !win32::getClientRect(self.hwnd, &client)) return;

	int chrome_w = (frame.right - frame.left) - (client.right - client.left);
	int chrome_h = (frame.bottom - frame.top) - (client.bottom - client.top);
	float s = self.scale();

	win32::setWindowPos(
		self.hwnd, null, 0, 0,
		(int)((float)width * s) + chrome_w,
		(int)((float)height * s) + chrome_h,
		SwpFlag.NOMOVE | SwpFlag.NOZORDER | SwpFlag.NOACTIVATE
	);
}

fn void Win32Window.set_title(&self, String title) => @pool()
{
	if (!self.hwnd) return;
	if (try wide = title.to_temp_wstring())
	{
		win32::setWindowTextW(self.hwnd, (Win32_LPCWSTR)wide);
	}
}

fn void Win32Window.set_fullscreen(&self, InputState* input, bool on)
{
	if (!self.hwnd || input.is_fullscreen == on) return;

	if (on)
	{
		self.saved_placement.length = WindowPlacement::size;
		if (!get_window_placement_44(self.hwnd, &self.saved_placement)) return;

		Win32_MONITORINFO info = { .cbSize = Win32_MONITORINFO::size };
		Win32_HMONITOR mon = win32::monitorFromWindow(self.hwnd, MONITOR_DEFAULTTONEAREST);
		if (!win32::getMonitorInfoW(mon, &info)) return;

		self.saved_style = win32::getWindowLongPtrW(self.hwnd, win32::GWL_STYLE);
		win32::setWindowLongPtrW(self.hwnd, win32::GWL_STYLE, self.saved_style & ~(Win32_LONG_PTR)win32::WS_OVERLAPPEDWINDOW);
		win32::setWindowPos(
			self.hwnd, null,
			info.rcMonitor.left, info.rcMonitor.top,
			info.rcMonitor.right - info.rcMonitor.left,
			info.rcMonitor.bottom - info.rcMonitor.top,
			SwpFlag.NOOWNERZORDER | SwpFlag.FRAMECHANGED
		);
		input.is_fullscreen = true;
		return;
	}

	win32::setWindowLongPtrW(self.hwnd, win32::GWL_STYLE, self.saved_style);
	set_window_placement_44(self.hwnd, &self.saved_placement);
	win32::setWindowPos(
		self.hwnd, null, 0, 0, 0, 0,
		SwpFlag.NOMOVE | SwpFlag.NOSIZE | SwpFlag.NOZORDER | SwpFlag.NOOWNERZORDER | SwpFlag.FRAMECHANGED
	);
	input.is_fullscreen = false;
}

fn void Win32Window.maximize(&self)
{
	if (self.hwnd) win32::showWindow(self.hwnd, win32::SW_MAXIMIZE);
}

fn void Win32Window.set_minimized(&self, bool minimized)
{
	if (self.hwnd) win32::showWindow(self.hwnd, minimized ? win32::SW_MINIMIZE : win32::SW_RESTORE);
}

fn String Win32Window.take_drops(&self, Allocator allocator)
{
	if (!self.proc_state) return {};
	String view = self.proc_state.drops.str_view();
	if (view.len == 0) return {};
	String copy = view.copy(allocator);
	self.proc_state.drops.clear();
	return copy;
}

fn VkSurface? Win32Window.create_vk_surface(&self, void* vk_instance, VkGetInstanceProcAddrFn get_proc)
{
	VkWin32SurfaceCreateInfo info = {
		.s_type = 1000009000,
		.hinstance = self.instance,
		.hwnd = self.hwnd,
	};
	return c3w::vk_create_surface(vk_instance, get_proc, "vulkan-1.dll", "vkCreateWin32SurfaceKHR", &info);
}

// --- Win32 virtual keycode lookup table ---

const EventKey[256] WIN32_VK_MAP @local = {
	// Special keys
	[0x1B] = ESCAPE, [0x0D] = RETURN, [0x20] = SPACE, [0x2E] = DELETE,
	[0x09] = TAB, [0x08] = BACKSPACE, [0x2D] = INSERT, [0x14] = CAPS_LOCK,
	// Modifiers (generic VK_SHIFT/CONTROL/MENU map to left variants)
	[0x10] = LEFT_SHIFT, [0x11] = LEFT_CTRL, [0x12] = LEFT_ALT,
	[0xA0] = LEFT_SHIFT, [0xA1] = RIGHT_SHIFT, [0xA2] = LEFT_CTRL, [0xA3] = RIGHT_CTRL,
	[0xA4] = LEFT_ALT, [0xA5] = RIGHT_ALT, [0x5B] = LEFT_SUPER, [0x5C] = RIGHT_SUPER,
	[0x5D] = MENU,
	// Number row
	[0x30] = KEY_0, [0x31] = KEY_1, [0x32] = KEY_2, [0x33] = KEY_3, [0x34] = KEY_4,
	[0x35] = KEY_5, [0x36] = KEY_6, [0x37] = KEY_7, [0x38] = KEY_8, [0x39] = KEY_9,
	// Letters
	[0x41] = A, [0x42] = B, [0x43] = C, [0x44] = D, [0x45] = E, [0x46] = F, [0x47] = G,
	[0x48] = H, [0x49] = I, [0x4A] = J, [0x4B] = K, [0x4C] = L, [0x4D] = M, [0x4E] = N,
	[0x4F] = O, [0x50] = P, [0x51] = Q, [0x52] = R, [0x53] = S, [0x54] = T, [0x55] = U,
	[0x56] = V, [0x57] = W, [0x58] = X, [0x59] = Y, [0x5A] = Z,
	// Arrows & navigation
	[0x25] = LEFT_ARROW, [0x27] = RIGHT_ARROW, [0x26] = UP_ARROW, [0x28] = DOWN_ARROW,
	[0x24] = HOME, [0x23] = END, [0x21] = PAGE_UP, [0x22] = PAGE_DOWN,
	// Numpad
	[0x90] = NUMLOCK,
	[0x60] = NUM_0, [0x61] = NUM_1, [0x62] = NUM_2, [0x63] = NUM_3, [0x64] = NUM_4,
	[0x65] = NUM_5, [0x66] = NUM_6, [0x67] = NUM_7, [0x68] = NUM_8, [0x69] = NUM_9,
	[0x6B] = KP_ADD, [0x6D] = KP_SUBTRACT, [0x6A] = KP_MULTIPLY, [0x6F] = KP_DIVIDE, [0x6E] = KP_DECIMAL,
	// Function keys
	[0x70] = F1, [0x71] = F2, [0x72] = F3, [0x73] = F4, [0x74] = F5,
	[0x75] = F6, [0x76] = F7, [0x77] = F8, [0x78] = F9, [0x79] = F10,
	[0x7A] = F11, [0x7B] = F12, [0x7C] = F13, [0x7D] = F14, [0x7E] = F15,
	[0x7F] = F16, [0x80] = F17, [0x81] = F18, [0x82] = F19, [0x83] = F20,
	// Punctuation (US OEM keys)
	[0xBD] = MINUS, [0xBB] = EQUALS, [0xDB] = LEFT_BRACKET, [0xDD] = RIGHT_BRACKET,
	[0xDC] = BACKSLASH, [0xBA] = SEMICOLON, [0xDE] = APOSTROPHE, [0xC0] = GRAVE,
	[0xBC] = COMMA, [0xBE] = PERIOD_KEY, [0xBF] = SLASH_KEY,
	// Lock / system keys
	[0x91] = SCROLL_LOCK, [0x13] = PAUSE, [0x2C] = PRINT_SCREEN,
};

fn EventKey vk_to_key(uint vk) @local
{
	return vk < WIN32_VK_MAP.len ? WIN32_VK_MAP[vk] : EMPTY_KEY;
}
