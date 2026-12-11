//! The Xlib declarations the app uses, mirroring their C headers.
pub const Display = opaque {};
pub const XID = c_ulong;
pub const Window = XID;
pub const Atom = XID;
pub const Time = c_ulong;
pub const Bool = c_int;
pub const KeySym = XID;
pub const KeyCode = u8;

pub const Success = 0;
pub const AnyPropertyType: Atom = 0;
pub const XA_ATOM: Atom = 4;
pub const XA_CARDINAL: Atom = 6;
pub const XA_WINDOW: Atom = 33;

pub const KeyPress = 2;
pub const KeyRelease = 3;
pub const DestroyNotify = 17;
pub const UnmapNotify = 18;
pub const MapNotify = 19;
pub const PropertyNotify = 28;
pub const ClientMessage = 33;

pub const CurrentTime: Time = 0;

pub const ShiftMask: c_uint = 1 << 0;
pub const LockMask: c_uint = 1 << 1;
pub const ControlMask: c_uint = 1 << 2;
pub const Mod1Mask: c_uint = 1 << 3;
pub const Mod2Mask: c_uint = 1 << 4;
pub const Mod4Mask: c_uint = 1 << 6;
pub const GrabModeAsync = 1;
pub const BadAccess = 10;

pub const NoEventMask: c_long = 0;
pub const StructureNotifyMask: c_long = 1 << 17;
pub const SubstructureNotifyMask: c_long = 1 << 19;
pub const SubstructureRedirectMask: c_long = 1 << 20;
pub const PropertyChangeMask: c_long = 1 << 22;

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

/// Also the shape of XUnmapEvent's and XMapEvent's leading fields, through `window`.
pub const XDestroyWindowEvent = extern struct {
    type: c_int,
    serial: c_ulong,
    send_event: Bool,
    display: ?*Display,
    event: Window,
    window: Window,
};

/// `data` as its `l` member, the one EWMH messages use.
pub const XClientMessageEvent = extern struct {
    type: c_int,
    serial: c_ulong,
    send_event: Bool,
    display: ?*Display,
    window: Window,
    message_type: Atom,
    format: c_int,
    data: [5]c_long,
};

pub const XEvent = extern union {
    type: c_int,
    xany: XAnyEvent,
    xkey: XKeyEvent,
    xproperty: XPropertyEvent,
    xdestroywindow: XDestroyWindowEvent,
    xclient: XClientMessageEvent,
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

pub const XErrorHandler = *const fn (?*Display, *XErrorEvent) callconv(.c) c_int;

pub extern "X11" fn XOpenDisplay(name: ?[*:0]const u8) ?*Display;
pub extern "X11" fn XCloseDisplay(display: *Display) c_int;
pub extern "X11" fn XDefaultScreen(display: *Display) c_int;
pub extern "X11" fn XRootWindow(display: *Display, screen: c_int) Window;
pub extern "X11" fn XConnectionNumber(display: *Display) c_int;
pub extern "X11" fn XInternAtom(display: *Display, name: [*:0]const u8, only_if_exists: Bool) Atom;
pub extern "X11" fn XGetWindowProperty(display: *Display, window: Window, property: Atom, long_offset: c_long, long_length: c_long, delete: Bool, req_type: Atom, actual_type: *Atom, actual_format: *c_int, item_count: *c_ulong, bytes_after: *c_ulong, prop: *?[*]u8) c_int;
pub extern "X11" fn XGetGeometry(display: *Display, drawable: XID, root: *Window, x: *c_int, y: *c_int, width: *c_uint, height: *c_uint, border_width: *c_uint, depth: *c_uint) c_int;
pub extern "X11" fn XFree(data: ?*anyopaque) c_int;
pub extern "X11" fn XSelectInput(display: *Display, window: Window, mask: c_long) c_int;
pub extern "X11" fn XPending(display: *Display) c_int;
pub extern "X11" fn XNextEvent(display: *Display, event: *XEvent) c_int;
pub extern "X11" fn XSendEvent(display: *Display, window: Window, propagate: Bool, event_mask: c_long, event: *XEvent) c_int;
pub extern "X11" fn XGrabKey(display: *Display, keycode: c_int, modifiers: c_uint, grab_window: Window, owner_events: Bool, pointer_mode: c_int, keyboard_mode: c_int) c_int;
pub extern "X11" fn XUngrabKey(display: *Display, keycode: c_int, modifiers: c_uint, grab_window: Window) c_int;
pub extern "X11" fn XKeysymToKeycode(display: *Display, keysym: KeySym) KeyCode;
pub extern "X11" fn XkbSetDetectableAutoRepeat(display: *Display, detectable: Bool, supported: ?*Bool) Bool;
pub extern "X11" fn XSync(display: *Display, discard: Bool) c_int;
pub extern "X11" fn XFlush(display: *Display) c_int;
pub extern "X11" fn XSetErrorHandler(handler: ?XErrorHandler) ?XErrorHandler;
