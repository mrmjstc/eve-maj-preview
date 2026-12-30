//! The Xlib, Composite, Render, Damage, XFixes and XRandR declarations the app uses, mirroring their C headers.
pub const Display = opaque {};
pub const Visual = opaque {};
pub const Screen = opaque {};
/// A resource of any kind, as XErrorEvent names one; each kind has an enum of its own, whose `none` is C's None.
pub const XID = c_ulong;
pub const Window = enum(XID) {
    none = 0,
    _,

    pub fn drawable(self: Window) Drawable {
        return @fromBackingInt(@backingInt(self));
    }

    /// For a client message's data.
    pub fn toLong(self: Window) c_long {
        return @intCast(@backingInt(self));
    }
};
pub const Pixmap = enum(XID) {
    none = 0,
    _,

    pub fn drawable(self: Pixmap) Drawable {
        return @fromBackingInt(@backingInt(self));
    }
};
/// What a request can draw on, either a Window or a Pixmap.
pub const Drawable = enum(XID) { _ };
pub const Atom = enum(XID) {
    none = 0,
    _,

    /// For a client message's data.
    pub fn toLong(self: Atom) c_long {
        return @intCast(@backingInt(self));
    }
};
pub const Colormap = enum(XID) { none = 0, _ };
pub const Cursor = enum(XID) { none = 0, _ };
pub const Picture = enum(XID) { none = 0, _ };
pub const Damage = enum(XID) { _ };
pub const XserverRegion = enum(XID) { none = 0, _ };
pub const Time = c_ulong;
pub const Bool = c_int;
pub const Status = c_int;
pub const KeySym = c_ulong;
pub const KeyCode = u8;
pub const GC = *opaque {};
/// Names a table of XSaveContext's, kept on the client side.
pub const XContext = c_int;

pub const Success = 0;
pub const AnyPropertyType: Atom = .none;
pub const XA_ATOM: Atom = @fromBackingInt(4);
pub const XA_CARDINAL: Atom = @fromBackingInt(6);
pub const XA_STRING: Atom = @fromBackingInt(31);
pub const XA_WM_CLASS: Atom = @fromBackingInt(67);
pub const XA_WM_TRANSIENT_FOR: Atom = @fromBackingInt(68);
pub const XA_WINDOW: Atom = @fromBackingInt(33);

pub const KeyPress = 2;
pub const KeyRelease = 3;
pub const ButtonPress = 4;
pub const ButtonRelease = 5;
pub const MotionNotify = 6;
pub const EnterNotify = 7;
pub const LeaveNotify = 8;
pub const FocusOut = 10;
pub const Expose = 12;
pub const CreateNotify = 16;
pub const DestroyNotify = 17;
pub const UnmapNotify = 18;
pub const MapNotify = 19;
pub const ReparentNotify = 21;
pub const ConfigureNotify = 22;
pub const PropertyNotify = 28;
pub const SelectionClear = 29;
pub const SelectionRequest = 30;
pub const SelectionNotify = 31;
pub const ClientMessage = 33;

pub const CurrentTime: Time = 0;

pub const ShiftMask: c_uint = 1 << 0;
pub const LockMask: c_uint = 1 << 1;
pub const ControlMask: c_uint = 1 << 2;
pub const Mod1Mask: c_uint = 1 << 3;
pub const Mod2Mask: c_uint = 1 << 4;
pub const Mod4Mask: c_uint = 1 << 6;
pub const Button1 = 1;
pub const Button3 = 3;
pub const Button4 = 4;
pub const Button5 = 5;
pub const Button1Mask: c_uint = 1 << 8;
pub const Button2Mask: c_uint = 1 << 9;
pub const Button3Mask: c_uint = 1 << 10;
pub const GrabModeAsync = 1;
pub const GrabSuccess = 0;
pub const BadAccess = 10;

pub const XC_bottom_right_corner: c_uint = 14;
pub const XC_crosshair: c_uint = 34;
pub const XC_fleur: c_uint = 52;
pub const XC_hand2: c_uint = 60;
pub const XC_left_ptr: c_uint = 68;
pub const XC_question_arrow: c_uint = 92;
pub const XC_sb_h_double_arrow: c_uint = 108;
pub const XC_sb_v_double_arrow: c_uint = 116;
pub const XC_top_right_corner: c_uint = 136;
pub const XC_xterm: c_uint = 152;

pub const InputOutput: c_uint = 1;
pub const TrueColor = 4;
pub const AllocNone = 0;
pub const ZPixmap = 2;
pub const LSBFirst = 0;
pub const CWBorderPixel: c_ulong = 1 << 3;
pub const CWColormap: c_ulong = 1 << 13;
pub const CWBackPixel: c_ulong = 1 << 1;
pub const CWOverrideRedirect: c_ulong = 1 << 9;
pub const CWEventMask: c_ulong = 1 << 11;
pub const CWSibling: c_uint = 1 << 5;
pub const CWStackMode: c_uint = 1 << 6;
pub const Below = 1;
pub const IsUnmapped = 0;
pub const IsViewable = 2;
pub const PropModeReplace = 0;
pub const PropModeAppend = 2;
pub const PropertyNewValue = 0;
pub const ShapeBounding = 0;
pub const ShapeInput = 2;

pub const CompositeRedirectAutomatic = 0;
pub const CompositeRedirectManual = 1;
pub const PictOpSrc = 1;
pub const PictOpOver = 3;
pub const PictStandardARGB32 = 0;
pub const XDamageReportNonEmpty = 3;
pub const XDamageNotify = 0;
/// XRRSelectInput's mask bits.
pub const RRScreenChangeNotifyMask: c_int = 1 << 0;
pub const RRCrtcChangeNotifyMask: c_int = 1 << 1;
pub const RROutputChangeNotifyMask: c_int = 1 << 2;
pub const RRResourceChangeNotifyMask: c_int = 1 << 6;
/// XRandR's events, numbered from the extension's first event, as XRRQueryExtension gives it.
pub const RRScreenChangeNotify = 0;
pub const RRNotify = 1;

pub const NoEventMask: c_long = 0;
pub const KeyPressMask: c_long = 1 << 0;
pub const ButtonPressMask: c_long = 1 << 2;
pub const ButtonReleaseMask: c_long = 1 << 3;
pub const LeaveWindowMask: c_long = 1 << 5;
pub const PointerMotionMask: c_long = 1 << 6;
pub const ExposureMask: c_long = 1 << 15;
pub const FocusChangeMask: c_long = 1 << 21;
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

pub const XSelectionClearEvent = extern struct {
    type: c_int,
    serial: c_ulong,
    send_event: Bool,
    display: ?*Display,
    window: Window,
    selection: Atom,
    time: Time,
};

pub const XRectangle = extern struct { x: c_short, y: c_short, width: c_ushort, height: c_ushort };

pub const XDamageNotifyEvent = extern struct {
    type: c_int,
    serial: c_ulong,
    send_event: Bool,
    display: ?*Display,
    drawable: Drawable,
    damage: Damage,
    level: c_int,
    more: Bool,
    timestamp: Time,
    area: XRectangle,
    geometry: XRectangle,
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

pub const XWindowChanges = extern struct {
    x: c_int = 0,
    y: c_int = 0,
    width: c_int = 0,
    height: c_int = 0,
    border_width: c_int = 0,
    sibling: Window = .none,
    stack_mode: c_int = 0,
};

/// Only the fields `flags` names are read, so the rest default to zero.
pub const XSizeHints = extern struct {
    flags: c_long = 0,
    x: c_int = 0,
    y: c_int = 0,
    width: c_int = 0,
    height: c_int = 0,
    min_width: c_int = 0,
    min_height: c_int = 0,
    max_width: c_int = 0,
    max_height: c_int = 0,
    width_inc: c_int = 0,
    height_inc: c_int = 0,
    min_aspect: [2]c_int = .{ 0, 0 },
    max_aspect: [2]c_int = .{ 0, 0 },
    base_width: c_int = 0,
    base_height: c_int = 0,
    win_gravity: c_int = 0,
};
pub const PPosition: c_long = 1 << 2;
pub const PMinSize: c_long = 1 << 4;
pub const PMaxSize: c_long = 1 << 5;

/// Only the fields `flags` names are read, so the rest default to zero.
pub const XWMHints = extern struct {
    flags: c_long = 0,
    input: Bool = 0,
    initial_state: c_int = 0,
    icon_pixmap: Pixmap = .none,
    icon_window: Window = .none,
    icon_x: c_int = 0,
    icon_y: c_int = 0,
    icon_mask: Pixmap = .none,
    window_group: XID = 0,
};
pub const InputHint: c_long = 1 << 0;

pub const XEvent = extern union {
    type: c_int,
    xany: XAnyEvent,
    xkey: XKeyEvent,
    xbutton: XButtonEvent,
    xmotion: XMotionEvent,
    xproperty: XPropertyEvent,
    xdestroywindow: XDestroyWindowEvent,
    xclient: XClientMessageEvent,
    xconfigure: XConfigureEvent,
    xdamage: XDamageNotifyEvent,
    xselectionrequest: XSelectionRequestEvent,
    xselection: XSelectionEvent,
    xselectionclear: XSelectionClearEvent,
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

/// Only the fields a value mask names are read, so the rest default to zero.
pub const XSetWindowAttributes = extern struct {
    background_pixmap: Pixmap = .none,
    background_pixel: c_ulong = 0,
    border_pixmap: Pixmap = .none,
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
    colormap: Colormap = .none,
    cursor: Cursor = .none,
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

/// Filled by XInitImage; `data` stays the caller's, as nothing here calls XDestroyImage.
pub const XImage = extern struct {
    width: c_int,
    height: c_int,
    xoffset: c_int = 0,
    format: c_int,
    data: ?[*]u8,
    byte_order: c_int,
    bitmap_unit: c_int,
    bitmap_bit_order: c_int,
    bitmap_pad: c_int,
    depth: c_int,
    bytes_per_line: c_int,
    bits_per_pixel: c_int,
    red_mask: c_ulong,
    green_mask: c_ulong,
    blue_mask: c_ulong,
    obdata: ?*anyopaque = null,
    f: [6]?*anyopaque = @splat(null),
};

pub const XRenderPictFormat = opaque {};
/// 16.16 fixed point.
pub const XFixed = i32;
pub const XTransform = extern struct { matrix: [3][3]XFixed };
/// Premultiplied, each channel up to 0xFFFF.
pub const XRenderColor = extern struct { red: c_ushort = 0, green: c_ushort = 0, blue: c_ushort = 0, alpha: c_ushort = 0 };

/// Freed with the list XRRGetMonitors returned.
pub const XRRMonitorInfo = extern struct {
    name: Atom,
    primary: Bool,
    automatic: Bool,
    noutput: c_int,
    x: c_int,
    y: c_int,
    width: c_int,
    height: c_int,
    mwidth: c_int,
    mheight: c_int,
    outputs: ?*XID,
};

pub const XErrorHandler = *const fn (?*Display, *XErrorEvent) callconv(.c) c_int;

/// A window's width or height as Xlib takes it; the server refuses a zero-sized window.
pub fn dimensionOf(length: i32) c_uint {
    return @intCast(@max(length, 1));
}

pub extern "X11" fn XOpenDisplay(name: ?[*:0]const u8) ?*Display;
pub extern "X11" fn XCloseDisplay(display: *Display) c_int;
pub extern "X11" fn XDefaultScreen(display: *Display) c_int;
pub extern "X11" fn XRootWindow(display: *Display, screen: c_int) Window;
pub extern "X11" fn XConnectionNumber(display: *Display) c_int;
pub extern "X11" fn XInternAtom(display: *Display, name: [*:0]const u8, only_if_exists: Bool) Atom;
pub extern "X11" fn XGetWindowProperty(display: *Display, window: Window, property: Atom, long_offset: c_long, long_length: c_long, delete: Bool, requested_type: Atom, actual_type: *Atom, actual_format: *c_int, item_count: *c_ulong, bytes_after: *c_ulong, data: *?[*]u8) c_int;
pub extern "X11" fn XGetGeometry(display: *Display, drawable: Drawable, root: *Window, x: *c_int, y: *c_int, width: *c_uint, height: *c_uint, border_width: *c_uint, depth: *c_uint) c_int;
pub extern "X11" fn XFree(data: ?*anyopaque) c_int;
pub extern "X11" fn XSelectInput(display: *Display, window: Window, mask: c_long) c_int;
pub extern "X11" fn XPending(display: *Display) c_int;
pub extern "X11" fn XNextEvent(display: *Display, event: *XEvent) c_int;
pub extern "X11" fn XSendEvent(display: *Display, window: Window, propagate: Bool, event_mask: c_long, event: *XEvent) c_int;
pub extern "X11" fn XGrabKey(display: *Display, keycode: c_int, modifiers: c_uint, grab_window: Window, owner_events: Bool, pointer_mode: c_int, keyboard_mode: c_int) c_int;
pub extern "X11" fn XUngrabKey(display: *Display, keycode: c_int, modifiers: c_uint, grab_window: Window) c_int;
pub extern "X11" fn XGrabButton(display: *Display, button: c_uint, modifiers: c_uint, grab_window: Window, owner_events: Bool, event_mask: c_uint, pointer_mode: c_int, keyboard_mode: c_int, confine_to: Window, cursor: Cursor) c_int;
pub extern "X11" fn XUngrabButton(display: *Display, button: c_uint, modifiers: c_uint, grab_window: Window) c_int;
pub extern "X11" fn XKeysymToKeycode(display: *Display, keysym: KeySym) KeyCode;
pub extern "X11" fn XkbSetDetectableAutoRepeat(display: *Display, detectable: Bool, supported: ?*Bool) Bool;
pub extern "X11" fn XSync(display: *Display, discard: Bool) c_int;
pub extern "X11" fn XFlush(display: *Display) c_int;
pub extern "X11" fn XSetErrorHandler(handler: ?XErrorHandler) ?XErrorHandler;
pub extern "X11" fn XGetWindowAttributes(display: *Display, window: Window, attributes: *XWindowAttributes) c_int;
pub extern "X11" fn XDefaultVisual(display: *Display, screen: c_int) *Visual;
pub extern "X11" fn XDefaultDepth(display: *Display, screen: c_int) c_int;
pub extern "X11" fn XCreateWindow(display: *Display, parent: Window, x: c_int, y: c_int, width: c_uint, height: c_uint, border_width: c_uint, depth: c_int, class: c_uint, visual: *Visual, value_mask: c_ulong, attributes: *XSetWindowAttributes) Window;
pub extern "X11" fn XDestroyWindow(display: *Display, window: Window) c_int;
pub extern "X11" fn XMapWindow(display: *Display, window: Window) c_int;
pub extern "X11" fn XStoreName(display: *Display, window: Window, name: [*:0]const u8) c_int;
pub extern "X11" fn XGetSelectionOwner(display: *Display, selection: Atom) Window;
pub extern "X11" fn XSetSelectionOwner(display: *Display, selection: Atom, owner: Window, time: Time) c_int;
pub extern "X11" fn XConvertSelection(display: *Display, selection: Atom, target: Atom, property: Atom, requestor: Window, time: Time) c_int;
pub extern "X11" fn XGrabServer(display: *Display) c_int;
pub extern "X11" fn XUngrabServer(display: *Display) c_int;
pub extern "X11" fn XCheckTypedWindowEvent(display: *Display, window: Window, event_type: c_int, event: *XEvent) Bool;
pub extern "X11" fn XCreateSimpleWindow(display: *Display, parent: Window, x: c_int, y: c_int, width: c_uint, height: c_uint, border_width: c_uint, border: c_ulong, background: c_ulong) Window;
pub extern "X11" fn XQueryExtension(display: *Display, name: [*:0]const u8, major_opcode: *c_int, first_event: *c_int, first_error: *c_int) Bool;
pub extern "X11" fn XSetWMHints(display: *Display, window: Window, hints: *const XWMHints) c_int;
pub extern "X11" fn XSetTransientForHint(display: *Display, window: Window, owner: Window) c_int;
pub extern "X11" fn XSetWMNormalHints(display: *Display, window: Window, hints: *const XSizeHints) void;
pub extern "X11" fn XSetWMProtocols(display: *Display, window: Window, protocols: [*]const Atom, count: c_int) Status;
pub extern "X11" fn XLookupKeysym(event: *XKeyEvent, index: c_int) KeySym;
pub extern "X11" fn XLookupString(event: *XKeyEvent, buffer: [*]u8, buffer_length: c_int, keysym: ?*KeySym, compose_status: ?*anyopaque) c_int;
pub extern "X11" fn XMatchVisualInfo(display: *Display, screen: c_int, depth: c_int, class: c_int, info: *XVisualInfo) c_int;
pub extern "X11" fn XCreateColormap(display: *Display, window: Window, visual: *Visual, allocate: c_int) Colormap;
pub extern "X11" fn XFreeColormap(display: *Display, colormap: Colormap) c_int;
pub extern "X11" fn XCreateGC(display: *Display, drawable: Drawable, value_mask: c_ulong, values: ?*anyopaque) ?GC;
pub extern "X11" fn XFreeGC(display: *Display, gc: GC) c_int;
pub extern "X11" fn XInitImage(image: *XImage) c_int;
pub extern "X11" fn XPutImage(display: *Display, drawable: Drawable, gc: GC, image: *XImage, source_x: c_int, source_y: c_int, destination_x: c_int, destination_y: c_int, width: c_uint, height: c_uint) c_int;
pub extern "X11" fn XCreatePixmap(display: *Display, drawable: Drawable, width: c_uint, height: c_uint, depth: c_uint) Pixmap;
pub extern "X11" fn XFreePixmap(display: *Display, pixmap: Pixmap) c_int;
pub extern "X11" fn XUnmapWindow(display: *Display, window: Window) c_int;
pub extern "X11" fn XMoveWindow(display: *Display, window: Window, x: c_int, y: c_int) c_int;
pub extern "X11" fn XResizeWindow(display: *Display, window: Window, width: c_uint, height: c_uint) c_int;
pub extern "X11" fn XMoveResizeWindow(display: *Display, window: Window, x: c_int, y: c_int, width: c_uint, height: c_uint) c_int;
pub extern "X11" fn XRaiseWindow(display: *Display, window: Window) c_int;
pub extern "X11" fn XConfigureWindow(display: *Display, window: Window, value_mask: c_uint, changes: *XWindowChanges) c_int;
/// `children` comes back bottom to top, freed with XFree.
pub extern "X11" fn XQueryTree(display: *Display, window: Window, root: *Window, parent: *Window, children: *?[*]Window, child_count: *c_uint) Status;
/// XUniqueContext, which the header defines as this.
pub extern "X11" fn XrmUniqueQuark() XContext;
pub extern "X11" fn XSaveContext(display: *Display, resource: XID, context: XContext, data: ?*const anyopaque) c_int;
/// 0 once found.
pub extern "X11" fn XFindContext(display: *Display, resource: XID, context: XContext, data: *?*anyopaque) c_int;
pub extern "X11" fn XDeleteContext(display: *Display, resource: XID, context: XContext) c_int;
pub extern "X11" fn XSetWindowBackground(display: *Display, window: Window, background_pixel: c_ulong) c_int;
pub extern "X11" fn XClearArea(display: *Display, window: Window, x: c_int, y: c_int, width: c_uint, height: c_uint, exposures: Bool) c_int;
pub extern "X11" fn XChangeProperty(display: *Display, window: Window, property: Atom, type: Atom, format: c_int, mode: c_int, data: [*]const u8, element_count: c_int) c_int;
pub extern "X11" fn XTranslateCoordinates(display: *Display, source: Window, destination: Window, source_x: c_int, source_y: c_int, destination_x: *c_int, destination_y: *c_int, child: *Window) Bool;
pub extern "X11" fn XResourceManagerString(display: *Display) ?[*:0]const u8;
pub extern "X11" fn XDisplayWidth(display: *Display, screen: c_int) c_int;
pub extern "X11" fn XDisplayHeight(display: *Display, screen: c_int) c_int;
pub extern "X11" fn XIconifyWindow(display: *Display, window: Window, screen: c_int) Status;
pub extern "X11" fn XQueryPointer(display: *Display, window: Window, root: *Window, child: *Window, root_x: *c_int, root_y: *c_int, window_x: *c_int, window_y: *c_int, mask: *c_uint) Bool;
pub extern "X11" fn XQueryKeymap(display: *Display, keys: *[32]u8) c_int;
pub extern "X11" fn XGrabPointer(display: *Display, grab_window: Window, owner_events: Bool, event_mask: c_uint, pointer_mode: c_int, keyboard_mode: c_int, confine_to: Window, cursor: Cursor, time: Time) c_int;
pub extern "X11" fn XUngrabPointer(display: *Display, time: Time) c_int;
pub extern "X11" fn XGrabKeyboard(display: *Display, grab_window: Window, owner_events: Bool, pointer_mode: c_int, keyboard_mode: c_int, time: Time) c_int;
pub extern "X11" fn XUngrabKeyboard(display: *Display, time: Time) c_int;
/// `shape`: one of the cursor font's glyphs, the XC_ constants.
pub extern "X11" fn XCreateFontCursor(display: *Display, shape: c_uint) Cursor;
pub extern "X11" fn XDefineCursor(display: *Display, window: Window, cursor: Cursor) c_int;
pub extern "X11" fn XUndefineCursor(display: *Display, window: Window) c_int;
pub extern "X11" fn XFreeCursor(display: *Display, cursor: Cursor) c_int;
pub extern "X11" fn XDeleteProperty(display: *Display, window: Window, property: Atom) c_int;

pub extern "Xcomposite" fn XCompositeQueryExtension(display: *Display, event_base: *c_int, error_base: *c_int) Bool;
pub extern "Xcomposite" fn XCompositeRedirectWindow(display: *Display, window: Window, update: c_int) void;
pub extern "Xcomposite" fn XCompositeRedirectSubwindows(display: *Display, window: Window, update: c_int) void;
pub extern "Xcomposite" fn XCompositeNameWindowPixmap(display: *Display, window: Window) Pixmap;

pub extern "Xrender" fn XRenderFindVisualFormat(display: *Display, visual: *const Visual) ?*XRenderPictFormat;
pub extern "Xrender" fn XRenderFindStandardFormat(display: *Display, format: c_int) ?*XRenderPictFormat;
pub extern "Xrender" fn XRenderCreatePicture(display: *Display, drawable: Drawable, format: *const XRenderPictFormat, value_mask: c_ulong, attributes: ?*const anyopaque) Picture;
pub extern "Xrender" fn XRenderCreateSolidFill(display: *Display, color: *const XRenderColor) Picture;
pub extern "Xrender" fn XRenderFreePicture(display: *Display, picture: Picture) void;
pub extern "Xrender" fn XRenderFillRectangle(display: *Display, operation: c_int, destination: Picture, color: *const XRenderColor, x: c_int, y: c_int, width: c_uint, height: c_uint) void;
pub extern "Xrender" fn XRenderSetPictureTransform(display: *Display, picture: Picture, transform: *XTransform) void;
pub extern "Xrender" fn XRenderSetPictureFilter(display: *Display, picture: Picture, filter: [*:0]const u8, parameters: ?[*]XFixed, parameter_count: c_int) void;
pub extern "Xrender" fn XRenderComposite(display: *Display, operation: c_int, source: Picture, mask: Picture, destination: Picture, source_x: c_int, source_y: c_int, mask_x: c_int, mask_y: c_int, destination_x: c_int, destination_y: c_int, width: c_uint, height: c_uint) void;

pub extern "Xdamage" fn XDamageQueryExtension(display: *Display, event_base: *c_int, error_base: *c_int) Bool;
pub extern "Xdamage" fn XDamageCreate(display: *Display, drawable: Drawable, level: c_int) Damage;
pub extern "Xdamage" fn XDamageDestroy(display: *Display, damage: Damage) void;
pub extern "Xdamage" fn XDamageSubtract(display: *Display, damage: Damage, repair: XserverRegion, parts: XserverRegion) void;

pub extern "Xfixes" fn XFixesCreateRegion(display: *Display, rectangles: ?[*]XRectangle, rectangle_count: c_int) XserverRegion;
pub extern "Xfixes" fn XFixesDestroyRegion(display: *Display, region: XserverRegion) void;
pub extern "Xfixes" fn XFixesSetWindowShapeRegion(display: *Display, window: Window, shape_kind: c_int, x_offset: c_int, y_offset: c_int, region: XserverRegion) void;

pub extern "Xrandr" fn XRRGetMonitors(display: *Display, window: Window, get_active: Bool, monitor_count: *c_int) ?[*]XRRMonitorInfo;
pub extern "Xrandr" fn XRRFreeMonitors(monitors: [*]XRRMonitorInfo) void;
pub extern "Xrandr" fn XRRQueryExtension(display: *Display, event_base: *c_int, error_base: *c_int) Bool;
pub extern "Xrandr" fn XRRSelectInput(display: *Display, window: Window, mask: c_int) void;
