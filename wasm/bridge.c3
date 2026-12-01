<*
 Embedded c3w.js bridge source exported to host pages on WASM targets.
*>
module c3w::wasm @feat(WASM);

const char[] BRIDGE_JS = $embed("c3w.js");

<* Pointer to the embedded c3w.js source bytes. *>
fn char* get_bridge_js() @export("get_bridge_js") => BRIDGE_JS.ptr;

<* Byte length of the embedded c3w.js source. *>
fn uint get_bridge_js_len() @export("get_bridge_js_len") => (uint)BRIDGE_JS.len;
