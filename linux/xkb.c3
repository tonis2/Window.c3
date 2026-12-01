<*
 Runtime-loaded libxkbcommon / libxkbcommon-x11 bindings for layout-aware text input.

 Loaded via dlopen so no -dev packages are needed at build time. When unavailable,
 backends fall back to linux::scancode_to_text().
*>
module c3w::xkb @feat(LINUX);
import c3w, libc, std::os, std::os::posix;

alias XkbContext = void*;
alias XkbKeymap = void*;
alias XkbState = void*;

constset XkbKeyDirection : inline uint
{
	UP   = 0,
	DOWN = 1,
}

const uint KEYMAP_FORMAT_TEXT_V1 @local = 1;

alias FnXkbContextNew = fn XkbContext(uint flags);
alias FnXkbContextUnref = fn void(XkbContext);
alias FnXkbKeymapNewFromString = fn XkbKeymap(XkbContext, char* str, uint format, uint flags);
alias FnXkbKeymapUnref = fn void(XkbKeymap);
alias FnXkbStateNew = fn XkbState(XkbKeymap);
alias FnXkbStateUnref = fn void(XkbState);
alias FnXkbStateKeyGetUtf8 = fn CInt(XkbState, uint key, char* buffer, usz size);
alias FnXkbStateUpdateKey = fn uint(XkbState, uint key, uint direction);
alias FnXkbStateUpdateMask = fn uint(XkbState, uint dep, uint lat, uint lock, uint dep_layout, uint lat_layout, uint lock_layout);

alias FnXkbX11SetupExtension = fn CInt(void* conn, ushort maj, ushort min, uint flags, ushort* maj_out, ushort* min_out, char* base_event, char* base_error);
alias FnXkbX11GetCoreKbdDevice = fn CInt(void* conn);
alias FnXkbX11KeymapNewFromDevice = fn XkbKeymap(XkbContext, void* conn, CInt device, uint flags);
alias FnXkbX11StateNewFromDevice = fn XkbState(XkbKeymap, void* conn, CInt device);

struct XkbApi @local
{
	FnXkbContextNew xkb_context_new;
	FnXkbContextUnref xkb_context_unref;
	FnXkbKeymapNewFromString xkb_keymap_new_from_string;
	FnXkbKeymapUnref xkb_keymap_unref;
	FnXkbStateNew xkb_state_new;
	FnXkbStateUnref xkb_state_unref;
	FnXkbStateKeyGetUtf8 xkb_state_key_get_utf8;
	FnXkbStateUpdateKey xkb_state_update_key;
	FnXkbStateUpdateMask xkb_state_update_mask;
}

struct XkbX11Api @local
{
	FnXkbX11SetupExtension xkb_x11_setup_xkb_extension;
	FnXkbX11GetCoreKbdDevice xkb_x11_get_core_keyboard_device_id;
	FnXkbX11KeymapNewFromDevice xkb_x11_keymap_new_from_device;
	FnXkbX11StateNewFromDevice xkb_x11_state_new_from_device;
}

XkbApi api @local;
XkbX11Api x11_api @local;
DylibHandle xkb_lib @local;
DylibHandle xkb_x11_lib @local;

fn bool load_core() @local
{
	if (xkb_lib) return true;

	DylibHandle lib = os::dlopen("libxkbcommon.so.0");
	if (!lib) return false;
	if (!c3w::load_symbols(&api, lib))
	{
		lib.close();
		return false;
	}
	xkb_lib = lib;
	return true;
}

fn bool load_x11() @local
{
	if (!load_core()) return false;
	if (xkb_x11_lib) return true;

	DylibHandle lib = os::dlopen("libxkbcommon-x11.so.0");
	if (!lib) return false;
	if (!c3w::load_symbols(&x11_api, lib))
	{
		lib.close();
		return false;
	}
	xkb_x11_lib = lib;
	return true;
}

<* Per-window libxkbcommon state. Safe to leave zero-initialized when XKB is unavailable. *>
struct XkbInput
{
	XkbContext context;
	XkbKeymap keymap;
	XkbState state;
}

<* True when a keymap and state are active for UTF-8 decoding. *>
fn bool XkbInput.is_active(&self) => self.state != null;

<*
 Initialize keymap and state from an XCB connection's core keyboard.

 Leaves the instance inactive if libxkbcommon-x11 is missing or setup fails.

 @param [&in] connection : "Open xcb_connection_t*"
*>
fn void XkbInput.init_x11(&self, void* connection)
{
	if (!load_x11()) return;

	ushort major_out;
	ushort minor_out;
	char base_event;
	char base_error;
	if (x11_api.xkb_x11_setup_xkb_extension(connection, 1, 0, 0, &major_out, &minor_out, &base_event, &base_error) == 0) return;

	CInt device = x11_api.xkb_x11_get_core_keyboard_device_id(connection);
	if (device == -1) return;

	self.context = api.xkb_context_new(0);
	if (!self.context) return;

	self.keymap = x11_api.xkb_x11_keymap_new_from_device(self.context, connection, device, 0);
	if (!self.keymap) return;

	self.state = x11_api.xkb_x11_state_new_from_device(self.keymap, connection, device);
}

<*
 Re-read X11 keyboard state from the server after regaining focus.

 @param [&in] connection : "Open xcb_connection_t*"
*>
fn void XkbInput.resync_x11(&self, void* connection)
{
	if (!self.state || !self.keymap) return;
	CInt device = x11_api.xkb_x11_get_core_keyboard_device_id(connection);
	if (device == -1) return;
	XkbState fresh = x11_api.xkb_x11_state_new_from_device(self.keymap, connection, device);
	if (!fresh) return;
	api.xkb_state_unref(self.state);
	self.state = fresh;
}

<*
 Load or replace the active keymap from a Wayland wl_keyboard.keymap file descriptor.

 Always closes fd.

 @param format : "Wayland keymap format"
 @param fd : "Shared-memory file descriptor from compositor"
 @param size : "Byte size of the keymap mapping"
*>
fn void XkbInput.load_keymap_fd(&self, uint format, CInt fd, uint size)
{
	defer libc::close(fd);
	if (format != KEYMAP_FORMAT_TEXT_V1 || size == 0 || !load_core()) return;

	void* mapped = posix::mmap(null, (usz)size, posix::PROT_READ, posix::MAP_PRIVATE, fd, 0);
	if (mapped == posix::MAP_FAILED) return;
	defer posix::munmap(mapped, (usz)size);

	if (!self.context) self.context = api.xkb_context_new(0);
	if (!self.context) return;

	XkbKeymap keymap = api.xkb_keymap_new_from_string(self.context, (char*)mapped, KEYMAP_FORMAT_TEXT_V1, 0);
	if (!keymap) return;

	if (self.state) api.xkb_state_unref(self.state);
	if (self.keymap) api.xkb_keymap_unref(self.keymap);
	self.keymap = keymap;
	self.state = api.xkb_state_new(keymap);
}

<* Update X11 modifier/latch state for one key transition. *>
fn void XkbInput.update_key(&self, uint scancode, bool down)
{
	if (!self.state) return;
	api.xkb_state_update_key(self.state, scancode, down ? XkbKeyDirection.DOWN : XkbKeyDirection.UP);
}

<* Apply compositor-authoritative Wayland modifier masks. *>
fn void XkbInput.update_mask(&self, uint dep, uint lat, uint lock, uint group)
{
	if (!self.state) return;
	api.xkb_state_update_mask(self.state, dep, lat, lock, 0, 0, group);
}

<*
 Decode one key press into printable UTF-8 and append it to input.

 Lone ASCII control characters (< 0x20 or 0x7F) are skipped so Window.text()
 carries printable typed text only.

 @param scancode : "X11 keycode (evdev + 8)"
 @param [&inout] input : "Receives decoded UTF-8 bytes"
*>
fn void XkbInput.append_text(&self, uint scancode, InputState* input)
{
	if (!self.state) return;
	char[64] buf;
	CInt n = api.xkb_state_key_get_utf8(self.state, scancode, &buf[0], buf.len);
	if (n <= 0 || n >= buf.len) return;
	if (n == 1 && (buf[0] < 0x20 || buf[0] == 0x7f)) return;
	input.append_text((String)buf[:n]);
}

<* Release all held libxkbcommon objects. Safe on zeroed instances. *>
fn void XkbInput.free(&self)
{
	if (self.state) api.xkb_state_unref(self.state);
	if (self.keymap) api.xkb_keymap_unref(self.keymap);
	if (self.context) api.xkb_context_unref(self.context);
	*self = {};
}
