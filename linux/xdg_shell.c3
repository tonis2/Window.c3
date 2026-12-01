<*
 Wayland extension protocol descriptors (xdg-shell, viewporter, xdg-decoration,
 cursor-shape-v1, pointer-constraints-v1, relative-pointer-v1).

 Core wl_* interface slots are left null here and patched once libwayland-client
 is loaded in patch_protocol_interfaces().
*>
module c3w::wayland @feat(LINUX);

alias XdgSurface = void*;
alias XdgToplevel = void*;

struct Message
{
	ZString name;
	ZString signature;
	Interface** types;
}

struct Interface
{
	ZString name;
	CInt version;
	CInt method_count;
	Message* methods;
	CInt event_count;
	Message* events;
}

// --- xdg-shell ---

Interface*[*] create_positioner_types @local = { &xdg_positioner_interface };
Interface*[*] get_xdg_surface_types @local   = { &xdg_surface_interface, null };
Interface*[*] get_toplevel_types @local      = { &xdg_toplevel_interface };
Interface*[*] get_popup_types @local         = { &xdg_popup_interface, null, &xdg_positioner_interface };
Interface*[*] set_parent_types @local        = { &xdg_toplevel_interface };
Interface*[*] show_window_menu_types @local  = { null, null, null, null };
Interface*[*] move_types @local              = { null, null };
Interface*[*] resize_edge_types @local       = { null, null, null };
Interface*[*] set_fullscreen_types @local    = { null };
Interface*[*] grab_types @local              = { null, null };

Message[*] base_methods @local = {
	{ "destroy", "", null },
	{ "create_positioner", "n", &create_positioner_types },
	{ "get_xdg_surface", "no", &get_xdg_surface_types },
	{ "pong", "u", null },
};
Message[*] base_events @local = { { "ping", "u", null } };

Interface xdg_wm_base_interface = {
	.name = "xdg_wm_base", .version = 6,
	.method_count = base_methods.len, .methods = &base_methods,
	.event_count = base_events.len, .events = &base_events,
};

Message[*] surface_methods @local = {
	{ "destroy", "", null },
	{ "get_toplevel", "n", &get_toplevel_types },
	{ "get_popup", "n?oo", &get_popup_types },
	{ "set_window_geometry", "iiii", null },
	{ "ack_configure", "u", null },
};
Message[*] surface_events @local = { { "configure", "u", null } };

Interface xdg_surface_interface = {
	.name = "xdg_surface", .version = 6,
	.method_count = surface_methods.len, .methods = &surface_methods,
	.event_count = surface_events.len, .events = &surface_events,
};

Message[*] popup_methods @local = {
	{ "destroy", "", null },
	{ "grab", "oi", &grab_types },
	{ "repositioned", "u", null },
};
Message[*] popup_events @local = {
	{ "configure", "iiii", null },
	{ "popup_done", "", null },
};

Interface xdg_popup_interface = {
	.name = "xdg_popup", .version = 6,
	.method_count = popup_methods.len, .methods = &popup_methods,
	.event_count = popup_events.len, .events = &popup_events,
};

Message[*] top_methods @local = {
	{ "destroy", "", null },
	{ "set_parent", "?o", &set_parent_types },
	{ "set_title", "s", null },
	{ "set_app_id", "s", null },
	{ "show_window_menu", "ouii", &show_window_menu_types },
	{ "move", "ou", &move_types },
	{ "resize_edge", "ouu", &resize_edge_types },
	{ "set_max_size", "ii", null },
	{ "set_min_size", "ii", null },
	{ "set_maximized", "", null },
	{ "unset_maximized", "", null },
	{ "set_fullscreen", "?o", &set_fullscreen_types },
	{ "unset_fullscreen", "", null },
	{ "set_minimized", "", null },
};
Message[*] top_events @local = {
	{ "configure", "iia", null },
	{ "close", "", null },
	{ "configure_bounds", "4ii", null },
	{ "wm_capabilities", "5a", null },
};

Interface xdg_toplevel_interface = {
	.name = "xdg_toplevel", .version = 6,
	.method_count = top_methods.len, .methods = &top_methods,
	.event_count = top_events.len, .events = &top_events,
};

Message[*] positioner_methods @local = {
	{ "destroy", "", null },
	{ "set_size", "ii", null },
	{ "set_anchor_rect", "iiii", null },
	{ "set_anchor", "u", null },
	{ "set_gravity", "u", null },
	{ "set_constraint_adjustment", "u", null },
	{ "set_offset", "ii", null },
	{ "set_reactive", "", null },
	{ "set_parent_size", "ii", null },
	{ "set_parent_configure", "u", null },
};

Interface xdg_positioner_interface = {
	.name = "xdg_positioner", .version = 6,
	.method_count = positioner_methods.len, .methods = &positioner_methods,
};

// --- cursor-shape-v1 ---

Interface*[*] cursor_shape_get_pointer_types @local = { &wp_cursor_shape_device_v1_interface, null };

Message[*] cursor_shape_manager_methods @local = {
	{ "destroy", "", null },
	{ "get_pointer", "no", &cursor_shape_get_pointer_types },
	{ "get_tablet_tool_v2", "no", null },
};

Interface wp_cursor_shape_manager_v1_interface = {
	.name = "wp_cursor_shape_manager_v1", .version = 1,
	.method_count = cursor_shape_manager_methods.len, .methods = &cursor_shape_manager_methods,
};

Message[*] cursor_shape_device_methods @local = {
	{ "destroy", "", null },
	{ "set_shape", "uu", null },
};

Interface wp_cursor_shape_device_v1_interface = {
	.name = "wp_cursor_shape_device_v1", .version = 1,
	.method_count = cursor_shape_device_methods.len, .methods = &cursor_shape_device_methods,
};

// --- wp-viewporter ---

Interface*[*] viewport_get_types @local = { &wp_viewport_interface, null };

Message[*] viewporter_methods @local = {
	{ "destroy", "", null },
	{ "get_viewport", "no", &viewport_get_types },
};

Interface wp_viewporter_interface = {
	.name = "wp_viewporter", .version = 1,
	.method_count = viewporter_methods.len, .methods = &viewporter_methods,
};

Message[*] viewport_methods @local = {
	{ "destroy", "", null },
	{ "set_source", "ffff", null },
	{ "set_destination", "ii", null },
};

Interface wp_viewport_interface = {
	.name = "wp_viewport", .version = 1,
	.method_count = viewport_methods.len, .methods = &viewport_methods,
};

// --- xdg-decoration-unstable-v1 ---

Interface*[*] decoration_get_toplevel_types @local = { &zxdg_toplevel_decoration_v1_interface, &xdg_toplevel_interface };

Message[*] decoration_manager_methods @local = {
	{ "destroy", "", null },
	{ "get_toplevel_decoration", "no", &decoration_get_toplevel_types },
};

Interface zxdg_decoration_manager_v1_interface = {
	.name = "zxdg_decoration_manager_v1", .version = 1,
	.method_count = decoration_manager_methods.len, .methods = &decoration_manager_methods,
};

Message[*] toplevel_decoration_methods @local = {
	{ "destroy", "", null },
	{ "set_mode", "u", null },
	{ "unset_mode", "", null },
};
Message[*] toplevel_decoration_events @local = { { "configure", "u", null } };

Interface zxdg_toplevel_decoration_v1_interface = {
	.name = "zxdg_toplevel_decoration_v1", .version = 1,
	.method_count = toplevel_decoration_methods.len, .methods = &toplevel_decoration_methods,
	.event_count = toplevel_decoration_events.len, .events = &toplevel_decoration_events,
};

// --- pointer-constraints-v1 & relative-pointer-v1 ---

Interface*[*] constraints_lock_types @local    = { &zwp_locked_pointer_v1_interface, null, null, null };
Interface*[*] constraints_confine_types @local = { &zwp_confined_pointer_v1_interface, null, null, null };

Message[*] pointer_constraints_methods @local = {
	{ "destroy", "", null },
	{ "lock_pointer", "noo?ou", &constraints_lock_types },
	{ "confine_pointer", "noo?ou", &constraints_confine_types },
};

Interface zwp_pointer_constraints_v1_interface = {
	.name = "zwp_pointer_constraints_v1", .version = 1,
	.method_count = pointer_constraints_methods.len, .methods = &pointer_constraints_methods,
};

Message[*] locked_pointer_methods @local = {
	{ "destroy", "", null },
	{ "set_cursor_position_hint", "ff", null },
	{ "set_region", "?o", null },
};
Message[*] locked_pointer_events @local = {
	{ "locked", "", null },
	{ "unlocked", "", null },
};

Interface zwp_locked_pointer_v1_interface = {
	.name = "zwp_locked_pointer_v1", .version = 1,
	.method_count = locked_pointer_methods.len, .methods = &locked_pointer_methods,
	.event_count = locked_pointer_events.len, .events = &locked_pointer_events,
};

Message[*] confined_pointer_methods @local = {
	{ "destroy", "", null },
	{ "set_region", "?o", null },
};
Message[*] confined_pointer_events @local = {
	{ "confined", "", null },
	{ "unconfined", "", null },
};

Interface zwp_confined_pointer_v1_interface = {
	.name = "zwp_confined_pointer_v1", .version = 1,
	.method_count = confined_pointer_methods.len, .methods = &confined_pointer_methods,
	.event_count = confined_pointer_events.len, .events = &confined_pointer_events,
};

Interface*[*] relative_get_pointer_types @local = { &zwp_relative_pointer_v1_interface, null };

Message[*] relative_manager_methods @local = {
	{ "destroy", "", null },
	{ "get_relative_pointer", "no", &relative_get_pointer_types },
};

Interface zwp_relative_pointer_manager_v1_interface = {
	.name = "zwp_relative_pointer_manager_v1", .version = 1,
	.method_count = relative_manager_methods.len, .methods = &relative_manager_methods,
};

Message[*] relative_pointer_methods @local = { { "destroy", "", null } };
Message[*] relative_pointer_events @local  = { { "relative_motion", "uuffff", null } };

Interface zwp_relative_pointer_v1_interface = {
	.name = "zwp_relative_pointer_v1", .version = 1,
	.method_count = relative_pointer_methods.len, .methods = &relative_pointer_methods,
	.event_count = relative_pointer_events.len, .events = &relative_pointer_events,
};

<* Patch core wl_* interface pointers into extension protocol message tables. *>
fn void patch_protocol_interfaces(WlApi* api)
{
	get_xdg_surface_types[1]          = api.wl_surface_interface;
	viewport_get_types[1]             = api.wl_surface_interface;
	get_popup_types[1]                = api.wl_surface_interface;
	show_window_menu_types[0]         = api.wl_seat_interface;
	move_types[0]                     = api.wl_seat_interface;
	resize_edge_types[0]              = api.wl_seat_interface;
	set_fullscreen_types[0]           = api.wl_output_interface;
	grab_types[0]                     = api.wl_seat_interface;
	cursor_shape_get_pointer_types[1] = api.wl_pointer_interface;
	constraints_lock_types[1]         = api.wl_surface_interface;
	constraints_lock_types[2]         = api.wl_pointer_interface;
	constraints_confine_types[1]      = api.wl_surface_interface;
	constraints_confine_types[2]      = api.wl_pointer_interface;
	relative_get_pointer_types[1]     = api.wl_pointer_interface;
}
