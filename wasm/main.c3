<*
 WebAssembly (HTML5 canvas + c3w.js bridge) window backend.
*>
module c3w::wasm @feat(WASM);
import c3w;

constset JsEventType : inline uint
{
	KEY_DOWN   = 1,
	KEY_UP     = 2,
	MOUSE_DOWN = 3,
	MOUSE_UP   = 4,
	SCROLL     = 5,
	MOTION     = 6,
	BLUR       = 7,
}

// Event record written into WASM linear memory by c3w.js.
struct JsEvent @local
{
	uint type;
	uint code;
	float mouse_x;
	float mouse_y;
}

extern fn void js_init_canvas(CInt width, CInt height) @cname("js_init_canvas") @local;
extern fn void js_set_canvas_size(CInt width, CInt height) @cname("js_set_canvas_size") @local;
extern fn void js_destroy_canvas() @cname("js_destroy_canvas") @local;
extern fn CInt js_poll_event(JsEvent* event) @cname("js_poll_event") @local;

<* WASM canvas window state. Owned by c3w::Window. *>
struct WasmWindow
{
	float[<2>] raw_mouse;
	int width;
	int height;
}

fn void? WasmWindow.open(&self, Params params, String name)
{
	js_init_canvas((CInt)params.width, (CInt)params.height);
	self.width = params.width;
	self.height = params.height;
}

fn void WasmWindow.free(&self)
{
	js_destroy_canvas();
}

fn void WasmWindow.poll(&self, InputState* input, bool wait)
{
	JsEvent event;
	while (js_poll_event(&event) != 0)
	{
		switch ((JsEventType)event.type)
		{
			case KEY_DOWN:   input.record_key(js_key_to_key(event.code), true);
			case KEY_UP:     input.record_key(js_key_to_key(event.code), false);
			case MOUSE_DOWN: input.record_button(js_mouse_to_key(event.code), true);
			case MOUSE_UP:   input.record_button(js_mouse_to_key(event.code), false);
			case SCROLL:     input.record_scroll(0, event.code == 0 ? 1.0 : -1.0);
			case MOTION:     self.raw_mouse = { event.mouse_x, event.mouse_y };
			case BLUR:       input.release_keys();
			default:         break;
		}
	}
}

// Convert canvas top-left CSS coordinates to c3w's bottom-left convention.
fn float[<2>] WasmWindow.mouse_pos(&self, float height) => { self.raw_mouse.x, height - self.raw_mouse.y };

fn int[<2>] WasmWindow.size(&self) => { self.width, self.height };

fn void WasmWindow.set_size(&self, int width, int height)
{
	js_set_canvas_size((CInt)width, (CInt)height);
	self.width = width;
	self.height = height;
}

// --- JS keyCode / MouseEvent.button lookup tables ---

const EventKey[256] JS_KEY_MAP @local = {
	// Letters (A=65..Z=90)
	[65] = A, [66] = B, [67] = C, [68] = D, [69] = E, [70] = F, [71] = G,
	[72] = H, [73] = I, [74] = J, [75] = K, [76] = L, [77] = M, [78] = N,
	[79] = O, [80] = P, [81] = Q, [82] = R, [83] = S, [84] = T, [85] = U,
	[86] = V, [87] = W, [88] = X, [89] = Y, [90] = Z,
	// Number row (0=48..9=57)
	[48] = KEY_0, [49] = KEY_1, [50] = KEY_2, [51] = KEY_3, [52] = KEY_4,
	[53] = KEY_5, [54] = KEY_6, [55] = KEY_7, [56] = KEY_8, [57] = KEY_9,
	// Special keys
	[27] = ESCAPE, [13] = RETURN, [32] = SPACE, [46] = DELETE,
	[9]  = TAB, [8] = BACKSPACE, [45] = INSERT, [20] = CAPS_LOCK,
	// Modifiers
	[16] = LEFT_SHIFT, [17] = LEFT_CTRL, [18] = LEFT_ALT, [91] = LEFT_SUPER, [93] = MENU,
	// Arrows & navigation
	[37] = LEFT_ARROW, [39] = RIGHT_ARROW, [38] = UP_ARROW, [40] = DOWN_ARROW,
	[36] = HOME, [35] = END, [33] = PAGE_UP, [34] = PAGE_DOWN,
	// Numpad
	[144] = NUMLOCK,
	[96]  = NUM_0, [97] = NUM_1, [98] = NUM_2, [99] = NUM_3, [100] = NUM_4,
	[101] = NUM_5, [102] = NUM_6, [103] = NUM_7, [104] = NUM_8, [105] = NUM_9,
	[107] = KP_ADD, [109] = KP_SUBTRACT, [106] = KP_MULTIPLY, [111] = KP_DIVIDE, [110] = KP_DECIMAL,
	// Function keys
	[112] = F1, [113] = F2, [114] = F3, [115] = F4, [116] = F5, [117] = F6,
	[118] = F7, [119] = F8, [120] = F9, [121] = F10, [122] = F11, [123] = F12,
	// Punctuation
	[189] = MINUS, [187] = EQUALS, [219] = LEFT_BRACKET, [221] = RIGHT_BRACKET,
	[220] = BACKSLASH, [186] = SEMICOLON, [222] = APOSTROPHE, [192] = GRAVE,
	[188] = COMMA, [190] = PERIOD_KEY, [191] = SLASH_KEY,
	// Lock / system
	[145] = SCROLL_LOCK, [19] = PAUSE, [44] = PRINT_SCREEN,
};

const EventKey[5] JS_MOUSE_MAP @local = {
	[0] = LEFT_MOUSE,
	[1] = MIDDLE_MOUSE,
	[2] = RIGHT_MOUSE,
	[3] = MOUSE_4,
	[4] = MOUSE_5,
};

fn EventKey js_key_to_key(uint code) @local => code < JS_KEY_MAP.len ? JS_KEY_MAP[code] : EMPTY_KEY;
fn EventKey js_mouse_to_key(uint btn) @local => btn < JS_MOUSE_MAP.len ? JS_MOUSE_MAP[btn] : EMPTY_KEY;
