// EVE-Maj patch: the Xlib declarations the X11 window backend uses, mirroring Xlib.h's.
pub const Display = opaque {};
pub const XID = c_ulong;
pub const Window = XID;
pub const Atom = XID;
pub const Cursor = XID;
pub const Pixmap = XID;
pub const Colormap = XID;
pub const KeySym = XID;
pub const Time = c_ulong;
pub const Bool = c_int;
pub const Status = c_int;

pub const None: XID = 0;
pub const CurrentTime: Time = 0;
pub const Success = 0;
pub const AnyPropertyType: Atom = 0;
pub const XA_ATOM: Atom = 4;
pub const XA_STRING: Atom = 31;
pub const XA_WM_CLASS: Atom = 67;
pub const PropModeReplace = 0;
pub const CopyFromParent = 0;
pub const InputOutput: c_uint = 1;
pub const NotifyNormal = 0;

pub const KeyPress = 2;
pub const KeyRelease = 3;
pub const ButtonPress = 4;
pub const ButtonRelease = 5;
pub const MotionNotify = 6;
pub const LeaveNotify = 8;
pub const FocusIn = 9;
pub const FocusOut = 10;
pub const Expose = 12;
pub const ConfigureNotify = 22;
pub const SelectionRequest = 30;
pub const SelectionNotify = 31;
pub const ClientMessage = 33;

pub const NoEventMask: c_long = 0;
pub const KeyPressMask: c_long = 1 << 0;
pub const KeyReleaseMask: c_long = 1 << 1;
pub const ButtonPressMask: c_long = 1 << 2;
pub const ButtonReleaseMask: c_long = 1 << 3;
pub const LeaveWindowMask: c_long = 1 << 5;
pub const PointerMotionMask: c_long = 1 << 6;
pub const ExposureMask: c_long = 1 << 15;
pub const StructureNotifyMask: c_long = 1 << 17;
pub const SubstructureNotifyMask: c_long = 1 << 19;
pub const SubstructureRedirectMask: c_long = 1 << 20;
pub const FocusChangeMask: c_long = 1 << 21;
pub const PropertyChangeMask: c_long = 1 << 22;

pub const CWBackPixel: c_ulong = 1 << 1;
pub const CWEventMask: c_ulong = 1 << 11;

pub const ShiftMask: c_uint = 1 << 0;
pub const ControlMask: c_uint = 1 << 2;
pub const Mod1Mask: c_uint = 1 << 3;
pub const Mod4Mask: c_uint = 1 << 6;
pub const Button1 = 1;
pub const Button2 = 2;
pub const Button3 = 3;

pub const PMinSize: c_long = 1 << 4;
pub const PMaxSize: c_long = 1 << 5;

/// The cursor font's glyphs, from X11/cursorfont.h.
pub const XC_X_cursor: c_uint = 0;
pub const XC_bottom_left_corner: c_uint = 12;
pub const XC_bottom_right_corner: c_uint = 14;
pub const XC_crosshair: c_uint = 34;
pub const XC_fleur: c_uint = 52;
pub const XC_hand2: c_uint = 60;
pub const XC_left_ptr: c_uint = 68;
pub const XC_sb_h_double_arrow: c_uint = 108;
pub const XC_sb_v_double_arrow: c_uint = 116;
pub const XC_xterm: c_uint = 152;

pub const XAnyEvent = extern struct {
    type: c_int,
    serial: c_ulong,
    send_event: Bool,
    display: ?*Display,
    window: Window,
};

pub const XExposeEvent = extern struct {
    type: c_int,
    serial: c_ulong,
    send_event: Bool,
    display: ?*Display,
    window: Window,
    x: c_int,
    y: c_int,
    width: c_int,
    height: c_int,
    count: c_int,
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
    data: [5]c_long,
};

pub const XMotionEvent = extern struct {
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
    is_hint: u8,
    same_screen: Bool,
};

pub const XCrossingEvent = extern struct {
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
    mode: c_int,
    detail: c_int,
    same_screen: Bool,
    focus: Bool,
    state: c_uint,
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

pub const XSelectionRequestEvent = extern struct {
    type: c_int,
    serial: c_ulong,
    send_event: Bool,
    display: ?*Display,
    owner: Window,
    requestor: Window,
    selection: Atom,
    target: Atom,
    property: Atom,
    time: Time,
};

pub const XSelectionEvent = extern struct {
    type: c_int,
    serial: c_ulong,
    send_event: Bool,
    display: ?*Display,
    requestor: Window,
    selection: Atom,
    target: Atom,
    property: Atom,
    time: Time,
};

pub const XEvent = extern union {
    type: c_int,
    xany: XAnyEvent,
    xexpose: XExposeEvent,
    xconfigure: XConfigureEvent,
    xclient: XClientMessageEvent,
    xmotion: XMotionEvent,
    xcrossing: XCrossingEvent,
    xbutton: XButtonEvent,
    xkey: XKeyEvent,
    xselectionrequest: XSelectionRequestEvent,
    xselection: XSelectionEvent,
    pad: [24]c_long,
};

pub const XSetWindowAttributes = extern struct {
    background_pixmap: Pixmap,
    background_pixel: c_ulong,
    border_pixmap: Pixmap,
    border_pixel: c_ulong,
    bit_gravity: c_int,
    win_gravity: c_int,
    backing_store: c_int,
    backing_planes: c_ulong,
    backing_pixel: c_ulong,
    save_under: Bool,
    event_mask: c_long,
    do_not_propagate_mask: c_long,
    override_redirect: Bool,
    colormap: Colormap,
    cursor: Cursor,
};

pub const XSizeHints = extern struct {
    flags: c_long,
    x: c_int,
    y: c_int,
    width: c_int,
    height: c_int,
    min_width: c_int,
    min_height: c_int,
    max_width: c_int,
    max_height: c_int,
    width_inc: c_int,
    height_inc: c_int,
    min_aspect: [2]c_int,
    max_aspect: [2]c_int,
    base_width: c_int,
    base_height: c_int,
    win_gravity: c_int,
};

pub const XColor = extern struct {
    pixel: c_ulong,
    red: c_ushort,
    green: c_ushort,
    blue: c_ushort,
    flags: u8,
    pad: u8,
};

pub extern "X11" fn XOpenDisplay(name: ?[*:0]const u8) ?*Display;
pub extern "X11" fn XCloseDisplay(display: *Display) c_int;
pub extern "X11" fn XDefaultScreen(display: *Display) c_int;
pub extern "X11" fn XDefaultRootWindow(display: *Display) Window;
pub extern "X11" fn XConnectionNumber(display: *Display) c_int;
pub extern "X11" fn XInternAtom(display: *Display, name: [*:0]const u8, only_if_exists: Bool) Atom;
pub extern "X11" fn XkbSetDetectableAutoRepeat(display: *Display, detectable: Bool, supported: ?*Bool) Bool;
pub extern "X11" fn XCreateWindow(display: *Display, parent: Window, x: c_int, y: c_int, width: c_uint, height: c_uint, border_width: c_uint, depth: c_int, class: c_uint, visual: ?*anyopaque, value_mask: c_ulong, attributes: *XSetWindowAttributes) Window;
pub extern "X11" fn XDestroyWindow(display: *Display, window: Window) c_int;
pub extern "X11" fn XMapWindow(display: *Display, window: Window) c_int;
pub extern "X11" fn XFlush(display: *Display) c_int;
pub extern "X11" fn XPending(display: *Display) c_int;
pub extern "X11" fn XNextEvent(display: *Display, event: *XEvent) c_int;
pub extern "X11" fn XSendEvent(display: *Display, window: Window, propagate: Bool, event_mask: c_long, event: *XEvent) Status;
pub extern "X11" fn XStoreName(display: *Display, window: Window, name: [*:0]const u8) c_int;
pub extern "X11" fn XChangeProperty(display: *Display, window: Window, property: Atom, type: Atom, format: c_int, mode: c_int, data: [*]const u8, element_count: c_int) c_int;
pub extern "X11" fn XGetWindowProperty(display: *Display, window: Window, property: Atom, long_offset: c_long, long_length: c_long, delete: Bool, req_type: Atom, actual_type: *Atom, actual_format: *c_int, item_count: *c_ulong, bytes_after: *c_ulong, prop: *?[*]u8) c_int;
pub extern "X11" fn XFree(data: ?*anyopaque) c_int;
pub extern "X11" fn XSetWMProtocols(display: *Display, window: Window, protocols: [*]Atom, count: c_int) Status;
pub extern "X11" fn XSetWMNormalHints(display: *Display, window: Window, hints: *XSizeHints) void;
pub extern "X11" fn XIconifyWindow(display: *Display, window: Window, screen: c_int) Status;
pub extern "X11" fn XQueryPointer(display: *Display, window: Window, root: *Window, child: *Window, root_x: *c_int, root_y: *c_int, window_x: *c_int, window_y: *c_int, mask: *c_uint) Bool;
pub extern "X11" fn XUngrabPointer(display: *Display, time: Time) c_int;
pub extern "X11" fn XDefineCursor(display: *Display, window: Window, cursor: Cursor) c_int;
pub extern "X11" fn XCreateFontCursor(display: *Display, shape: c_uint) Cursor;
pub extern "X11" fn XFreeCursor(display: *Display, cursor: Cursor) c_int;
pub extern "X11" fn XCreateBitmapFromData(display: *Display, drawable: XID, data: [*]const u8, width: c_uint, height: c_uint) Pixmap;
pub extern "X11" fn XCreatePixmapCursor(display: *Display, source: Pixmap, mask: Pixmap, foreground: *XColor, background: *XColor, x: c_uint, y: c_uint) Cursor;
pub extern "X11" fn XFreePixmap(display: *Display, pixmap: Pixmap) c_int;
pub extern "X11" fn XLookupKeysym(event: *XKeyEvent, index: c_int) KeySym;
pub extern "X11" fn XLookupString(event: *XKeyEvent, buffer: [*]u8, buffer_length: c_int, keysym: ?*KeySym, compose_status: ?*anyopaque) c_int;
pub extern "X11" fn XConvertSelection(display: *Display, selection: Atom, target: Atom, property: Atom, requestor: Window, time: Time) c_int;
pub extern "X11" fn XSetSelectionOwner(display: *Display, selection: Atom, owner: Window, time: Time) c_int;
pub extern "X11" fn XGetSelectionOwner(display: *Display, selection: Atom) Window;
pub extern "X11" fn XResourceManagerString(display: *Display) ?[*:0]const u8;
