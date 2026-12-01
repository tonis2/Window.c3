<*
 Android no-op window backend.

 On Android the activity or XR runtime owns the surface, so this backend keeps
 callers written against c3w compiling unchanged.
*>
module c3w::android @feat(ANDROID);
import c3w;

<* Android placeholder window state. Owned by c3w::Window. *>
struct AndroidWindow
{
	int width;
	int height;
}

fn void? AndroidWindow.open(&self, Params params, String name)
{
	self.width = params.width;
	self.height = params.height;
}

fn void AndroidWindow.free(&self) {}
fn void AndroidWindow.poll(&self, InputState* input, bool wait) {}
fn int[<2>] AndroidWindow.size(&self) => { self.width, self.height };
fn bool AndroidWindow.fullscreen(&self) => true;

fn void AndroidWindow.set_size(&self, int width, int height)
{
	self.width = width;
	self.height = height;
}
