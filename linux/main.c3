<*
 Shared Linux scancode tables and POSIX/Linux syscall bindings not in stdlib.
*>
module c3w::linux @feat(LINUX);
import c3w, std::core::ascii;

// POSIX/Linux syscalls absent from std::os::posix / libc.
struct PollFd
{
	CInt fd;
	short events;
	short revents;
}

constset PollEvent : inline short
{
	IN  = 1,
	ERR = 8,
	HUP = 16,
}

const CInt O_NONBLOCK = 0o4000;
const CInt O_CLOEXEC  = 0o2000000;

extern fn CInt poll(PollFd* fds, uint nfds, CInt timeout) @cname("poll");
extern fn CInt pipe2(CInt[2]* fds, CInt flags) @cname("pipe2");
extern fn CInt memfd_create(ZString name, uint flags) @cname("memfd_create");

EventKey[256] scancode_map @local;

fn void init_scancodes() @init @local
{
	$foreach $k : EventKey::values:
		$if $k.code > 0 && $k.code < 256:
			assert(scancode_map[$k.code] == EMPTY_KEY, "Duplicate X11 scancode in EventKey");
			scancode_map[$k.code] = $k;
		$endif
	$endforeach
}

<*
 Convert a Linux/X11 scancode (evdev + 8) to a platform-neutral EventKey.

 Derived from EventKey.code so keycodes live in a single place.

 @param scancode : "X11 keycode (evdev + 8)"

 @return "Matching EventKey, or EMPTY_KEY if unmapped"
*>
fn EventKey scancode_to_key(uint scancode)
{
	return scancode < scancode_map.len ? scancode_map[scancode] : EMPTY_KEY;
}

// Base (unshifted) US-QWERTY printable character for a Linux/X11 scancode.
// Control keys (below 0x20) are omitted: Window.text() carries typed text only.
const char[128] SCANCODE_BASE_CHAR @local = {
	[10] = '1', [11] = '2', [12] = '3', [13] = '4', [14] = '5',
	[15] = '6', [16] = '7', [17] = '8', [18] = '9', [19] = '0',
	[20] = '-', [21] = '=',
	[24] = 'q', [25] = 'w', [26] = 'e', [27] = 'r', [28] = 't',
	[29] = 'y', [30] = 'u', [31] = 'i', [32] = 'o', [33] = 'p',
	[34] = '[', [35] = ']',
	[38] = 'a', [39] = 's', [40] = 'd', [41] = 'f', [42] = 'g',
	[43] = 'h', [44] = 'j', [45] = 'k', [46] = 'l', [47] = ';',
	[48] = '\'', [49] = '`', [51] = '\\',
	[52] = 'z', [53] = 'x', [54] = 'c', [55] = 'v', [56] = 'b',
	[57] = 'n', [58] = 'm', [59] = ',', [60] = '.', [61] = '/',
	[65] = ' ',
};

// US-QWERTY shifted form for non-letter ASCII characters.
const char[128] SHIFT_SYMBOL @local = {
	['1'] = '!', ['2'] = '@', ['3'] = '#', ['4'] = '$', ['5'] = '%',
	['6'] = '^', ['7'] = '&', ['8'] = '*', ['9'] = '(', ['0'] = ')',
	['-'] = '_', ['='] = '+', ['['] = '{', [']'] = '}', [';'] = ':',
	['\''] = '"', ['`'] = '~', ['\\'] = '|', [','] = '<', ['.'] = '>',
	['/'] = '?',
};

<*
 Fallback US-QWERTY printable character for a Linux/X11 scancode when libxkbcommon
 is unavailable.

 @param scancode : "X11 keycode (evdev + 8)"
 @param shift : "True while Shift is held"

 @return "Printable ASCII character, or 0 for non-typing keys"
*>
fn char scancode_to_text(uint scancode, bool shift)
{
	if (scancode >= SCANCODE_BASE_CHAR.len) return 0;
	char base = SCANCODE_BASE_CHAR[scancode];
	if (base == 0 || !shift) return base;
	if (ascii::is_lower(base)) return ascii::to_upper(base);
	char shifted = SHIFT_SYMBOL[base];
	return shifted != 0 ? shifted : base;
}
