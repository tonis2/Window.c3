module example;
import c3w;

c3w::Window win;

fn void init() @export("init")
{
	win = c3w::new({ .width = 900, .height = 600 }, "Window")!!;
}

fn void frame() @export("frame")
{
	(void)win.poll();
}
