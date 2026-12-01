import c3w;

fn void main(String[] args)
{
	c3w::Window win = c3w::new({ .width = 900, .height = 600 }, "Window")!!;
	defer win.free();

	while (!win.should_close())
	{
		c3w::KeyState keys = win.poll();
		if (keys.is_pressed(ESCAPE)) break;
	}
}
