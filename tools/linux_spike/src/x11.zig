//! The Xlib, XComposite, XRender and XDamage declarations the spike uses, mirroring their C headers.
pub const Display = opaque {};
pub const Visual = opaque {};
pub const Screen = opaque {};
pub const XID = c_ulong;
pub const Window = XID;
pub const Atom = XID;
pub const Pixmap = XID;
pub const Colormap = XID;
pub const Picture = XID;
pub const Damage = XID;
pub const Time = c_ulong;
pub const Bool = c_int;
pub const Status = c_int;

pub const None: XID = 0;
pub const CurrentTime: Time = 0;
pub const AnyPropertyType: Atom = 0;
pub const XA_ATOM: Atom = 4;
pub const XA_CARDINAL: Atom = 6;
pub const XA_WINDOW: Atom = 33;
pub const XA_STRING: Atom = 31;

pub const KeyPress = 2;
pub const ButtonPress = 4;
pub const Expose = 12;
pub const DestroyNotify = 17;
pub const MapNotify = 19;
pub const ConfigureNotify = 22;
pub const PropertyNotify = 28;
pub const ClientMessage = 33;

pub const KeyPressMask: c_long = 1 << 0;
pub const ButtonPressMask: c_long = 1 << 2;
pub const ExposureMask: c_long = 1 << 15;
pub const StructureNotifyMask: c_long = 1 << 17;
pub const SubstructureNotifyMask: c_long = 1 << 19;
pub const SubstructureRedirectMask: c_long = 1 << 20;
pub const PropertyChangeMask: c_long = 1 << 22;

pub const LockMask: c_uint = 1 << 1;
pub const Mod2Mask: c_uint = 1 << 4;
pub const GrabModeAsync = 1;
pub const XK_F12: c_ulong = 0xFFC9;

pub const InputOutput: c_uint = 1;
pub const TrueColor = 4;
pub const AllocNone = 0;
pub const CWBackPixel: c_ulong = 1 << 1;
pub const CWBorderPixel: c_ulong = 1 << 3;
pub const CWOverrideRedirect: c_ulong = 1 << 9;
pub const CWEventMask: c_ulong = 1 << 11;
pub const CWColormap: c_ulong = 1 << 13;
pub const PropModeReplace = 0;

pub const CompositeRedirectAutomatic = 0;
pub const PictOpSrc = 1;
pub const XDamageReportNonEmpty = 3;
pub const XDamageNotify = 0;

pub const XAnyEvent = extern struct {
    type: c_int,
    serial: c_ulong,
    send_event: Bool,
    display: ?*Display,
    window: Window,
};

pub const XKeyEvent = extern struct {
    type: c_int,
    serial: c_ulong,
    send_event: Bool,
    display: ?*Display,
    window: Window,
    root: Window,
    subwindow: Window,
    time: Time,
    x: c_int,
    y: c_int,
    x_root: c_int,
    y_root: c_int,
    state: c_uint,
    keycode: c_uint,
    same_screen: Bool,
};

pub const XButtonEvent = extern struct {
    type: c_int,
    serial: c_ulong,
    send_event: Bool,
    display: ?*Display,
    window: Window,
    root: Window,
    subwindow: Window,
    time: Time,
    x: c_int,
    y: c_int,
    x_root: c_int,
    y_root: c_int,
    state: c_uint,
    button: c_uint,
    same_screen: Bool,
};

pub const XPropertyEvent = extern struct {
    type: c_int,
    serial: c_ulong,
    send_event: Bool,
    display: ?*Display,
    window: Window,
    atom: Atom,
    time: Time,
    state: c_int,
};

pub const XConfigureEvent = extern struct {
    type: c_int,
    serial: c_ulong,
    send_event: Bool,
    display: ?*Display,
    event: Window,
    window: Window,
    x: c_int,
    y: c_int,
    width: c_int,
    height: c_int,
    border_width: c_int,
    above: Window,
    override_redirect: Bool,
};

pub const XClientMessageEvent = extern struct {
    type: c_int,
    serial: c_ulong,
    send_event: Bool,
    display: ?*Display,
    window: Window,
    message_type: Atom,
    format: c_int,
    data: extern union { b: [20]u8, s: [10]c_short, l: [5]c_long },
};

pub const XRectangle = extern struct { x: c_short, y: c_short, width: c_ushort, height: c_ushort };

pub const XDamageNotifyEvent = extern struct {
    type: c_int,
    serial: c_ulong,
    send_event: Bool,
    display: ?*Display,
    drawable: XID,
    damage: Damage,
    level: c_int,
    more: Bool,
    timestamp: Time,
    area: XRectangle,
    geometry: XRectangle,
};

pub const XEvent = extern union {
    type: c_int,
    xany: XAnyEvent,
    xkey: XKeyEvent,
    xbutton: XButtonEvent,
    xproperty: XPropertyEvent,
    xconfigure: XConfigureEvent,
    xclient: XClientMessageEvent,
    xdamage: XDamageNotifyEvent,
    pad: [24]c_long,
};

pub const XErrorEvent = extern struct {
    type: c_int,
    display: ?*Display,
    resourceid: XID,
    serial: c_ulong,
    error_code: u8,
    request_code: u8,
    minor_code: u8,
};

pub const XWindowAttributes = extern struct {
    x: c_int,
    y: c_int,
    width: c_int,
    height: c_int,
    border_width: c_int,
    depth: c_int,
    visual: ?*Visual,
    root: Window,
    class: c_int,
    bit_gravity: c_int,
    win_gravity: c_int,
    backing_store: c_int,
    backing_planes: c_ulong,
    backing_pixel: c_ulong,
    save_under: Bool,
    colormap: Colormap,
    map_installed: Bool,
    map_state: c_int,
    all_event_masks: c_long,
    your_event_mask: c_long,
    do_not_propagate_mask: c_long,
    override_redirect: Bool,
    screen: ?*Screen,
};

pub const XSetWindowAttributes = extern struct {
    background_pixmap: Pixmap = None,
    background_pixel: c_ulong = 0,
    border_pixmap: Pixmap = None,
    border_pixel: c_ulong = 0,
    bit_gravity: c_int = 0,
    win_gravity: c_int = 0,
    backing_store: c_int = 0,
    backing_planes: c_ulong = 0,
    backing_pixel: c_ulong = 0,
    save_under: Bool = 0,
    event_mask: c_long = 0,
    do_not_propagate_mask: c_long = 0,
    override_redirect: Bool = 0,
    colormap: Colormap = None,
    cursor: XID = None,
};

pub const XVisualInfo = extern struct {
    visual: ?*Visual,
    visualid: c_ulong,
    screen: c_int,
    depth: c_int,
    class: c_int,
    red_mask: c_ulong,
    green_mask: c_ulong,
    blue_mask: c_ulong,
    colormap_size: c_int,
    bits_per_rgb: c_int,
};

pub const XRenderPictFormat = opaque {};
/// 16.16 fixed point.
pub const XFixed = i32;
pub const XTransform = extern struct { matrix: [3][3]XFixed };

pub const XErrorHandler = *const fn (?*Display, *XErrorEvent) callconv(.c) c_int;

pub extern "X11" fn XOpenDisplay(name: ?[*:0]const u8) ?*Display;
pub extern "X11" fn XCloseDisplay(display: *Display) c_int;
pub extern "X11" fn XDefaultScreen(display: *Display) c_int;
pub extern "X11" fn XRootWindow(display: *Display, screen: c_int) Window;
pub extern "X11" fn XDefaultVisual(display: *Display, screen: c_int) *Visual;
pub extern "X11" fn XDefaultDepth(display: *Display, screen: c_int) c_int;
pub extern "X11" fn XInternAtom(display: *Display, name: [*:0]const u8, only_if_exists: Bool) Atom;
pub extern "X11" fn XGetWindowProperty(display: *Display, window: Window, property: Atom, long_offset: c_long, long_length: c_long, delete: Bool, req_type: Atom, actual_type: *Atom, actual_format: *c_int, item_count: *c_ulong, bytes_after: *c_ulong, prop: *?[*]u8) c_int;
pub extern "X11" fn XChangeProperty(display: *Display, window: Window, property: Atom, type: Atom, format: c_int, mode: c_int, data: [*]const u8, element_count: c_int) c_int;
pub extern "X11" fn XFree(data: ?*anyopaque) c_int;
pub extern "X11" fn XSelectInput(display: *Display, window: Window, mask: c_long) c_int;
pub extern "X11" fn XNextEvent(display: *Display, event: *XEvent) c_int;
pub extern "X11" fn XSendEvent(display: *Display, window: Window, propagate: Bool, mask: c_long, event: *XEvent) Status;
pub extern "X11" fn XFlush(display: *Display) c_int;
pub extern "X11" fn XSync(display: *Display, discard: Bool) c_int;
pub extern "X11" fn XKeysymToKeycode(display: *Display, keysym: c_ulong) u8;
pub extern "X11" fn XGrabKey(display: *Display, keycode: c_int, modifiers: c_uint, grab_window: Window, owner_events: Bool, pointer_mode: c_int, keyboard_mode: c_int) c_int;
pub extern "X11" fn XGetWindowAttributes(display: *Display, window: Window, attributes: *XWindowAttributes) Status;
pub extern "X11" fn XMatchVisualInfo(display: *Display, screen: c_int, depth: c_int, class: c_int, info: *XVisualInfo) Status;
pub extern "X11" fn XCreateColormap(display: *Display, window: Window, visual: *Visual, alloc: c_int) Colormap;
pub extern "X11" fn XCreateWindow(display: *Display, parent: Window, x: c_int, y: c_int, width: c_uint, height: c_uint, border_width: c_uint, depth: c_int, class: c_uint, visual: *Visual, value_mask: c_ulong, attributes: *XSetWindowAttributes) Window;
pub extern "X11" fn XDestroyWindow(display: *Display, window: Window) c_int;
pub extern "X11" fn XMapRaised(display: *Display, window: Window) c_int;
pub extern "X11" fn XStoreName(display: *Display, window: Window, name: [*:0]const u8) c_int;
pub extern "X11" fn XFreePixmap(display: *Display, pixmap: Pixmap) c_int;
pub extern "X11" fn XSetErrorHandler(handler: ?XErrorHandler) ?XErrorHandler;

pub extern "Xcomposite" fn XCompositeQueryExtension(display: *Display, event_base: *c_int, error_base: *c_int) Bool;
pub extern "Xcomposite" fn XCompositeRedirectWindow(display: *Display, window: Window, update: c_int) void;
pub extern "Xcomposite" fn XCompositeNameWindowPixmap(display: *Display, window: Window) Pixmap;

pub extern "Xrender" fn XRenderFindVisualFormat(display: *Display, visual: *const Visual) ?*XRenderPictFormat;
pub extern "Xrender" fn XRenderCreatePicture(display: *Display, drawable: XID, format: *const XRenderPictFormat, value_mask: c_ulong, attributes: ?*const anyopaque) Picture;
pub extern "Xrender" fn XRenderFreePicture(display: *Display, picture: Picture) void;
pub extern "Xrender" fn XRenderSetPictureTransform(display: *Display, picture: Picture, transform: *XTransform) void;
pub extern "Xrender" fn XRenderSetPictureFilter(display: *Display, picture: Picture, filter: [*:0]const u8, params: ?[*]XFixed, param_count: c_int) void;
pub extern "Xrender" fn XRenderComposite(display: *Display, op: c_int, src: Picture, mask: Picture, dst: Picture, src_x: c_int, src_y: c_int, mask_x: c_int, mask_y: c_int, dst_x: c_int, dst_y: c_int, width: c_uint, height: c_uint) void;

pub extern "Xdamage" fn XDamageQueryExtension(display: *Display, event_base: *c_int, error_base: *c_int) Bool;
pub extern "Xdamage" fn XDamageCreate(display: *Display, drawable: XID, level: c_int) Damage;
pub extern "Xdamage" fn XDamageDestroy(display: *Display, damage: Damage) void;
pub extern "Xdamage" fn XDamageSubtract(display: *Display, damage: Damage, repair: XID, parts: XID) void;

pub fn toFixed(value: f64) XFixed {
    return @intFromFloat(value * 65536.0);
}
