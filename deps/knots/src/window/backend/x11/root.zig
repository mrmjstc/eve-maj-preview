// EVE-Maj patch: an X11 window backend, through Xlib, for desktops without a Wayland session.
const input_types = @import("input");
const std = @import("std");
const window = @import("window");
const drop_paths = @import("window_drop_paths");
const gpu = @import("gpu");

const keymap = @import("evdev_keymap");
const x = @import("xlib.zig");

const posix = std.posix;

/// Room at an undecorated window's edges that resizes it.
const RESIZE_BORDER: f64 = 6;
const DOUBLE_CLICK_MS: u64 = 400;
/// Lines one wheel notch scrolls, as Windows' default.
const WHEEL_LINES: f64 = 3;
/// X11's keycodes are the kernel's evdev codes plus this.
const EVDEV_OFFSET = 8;
/// _NET_WM_STATE's actions.
const STATE_REMOVE = 0;
const STATE_ADD = 1;
/// _NET_WM_MOVERESIZE's direction for a move; the edges count 0 to 7 from the top-left corner.
const MOVERESIZE_MOVE = 8;
/// _MOTIF_WM_HINTS' flag saying its decorations field is set.
const MOTIF_HINTS_DECORATIONS = 1 << 1;
const MAX_PASTE_BYTES: c_long = 1024 * 1024;

const ResizeEdge = enum(c_long) { top_left = 0, top = 1, top_right = 2, right = 3, bottom_right = 4, bottom = 5, bottom_left = 6, left = 7 };

const Atoms = struct {
    wm_protocols: x.Atom,
    wm_delete_window: x.Atom,
    net_wm_name: x.Atom,
    net_wm_state: x.Atom,
    net_wm_state_maximized_horz: x.Atom,
    net_wm_state_maximized_vert: x.Atom,
    net_wm_state_fullscreen: x.Atom,
    net_wm_moveresize: x.Atom,
    motif_wm_hints: x.Atom,
    utf8_string: x.Atom,
    clipboard: x.Atom,
    targets: x.Atom,
    paste_property: x.Atom,

    fn init(display: *x.Display) Atoms {
        return .{
            .wm_protocols = x.XInternAtom(display, "WM_PROTOCOLS", 0),
            .wm_delete_window = x.XInternAtom(display, "WM_DELETE_WINDOW", 0),
            .net_wm_name = x.XInternAtom(display, "_NET_WM_NAME", 0),
            .net_wm_state = x.XInternAtom(display, "_NET_WM_STATE", 0),
            .net_wm_state_maximized_horz = x.XInternAtom(display, "_NET_WM_STATE_MAXIMIZED_HORZ", 0),
            .net_wm_state_maximized_vert = x.XInternAtom(display, "_NET_WM_STATE_MAXIMIZED_VERT", 0),
            .net_wm_state_fullscreen = x.XInternAtom(display, "_NET_WM_STATE_FULLSCREEN", 0),
            .net_wm_moveresize = x.XInternAtom(display, "_NET_WM_MOVERESIZE", 0),
            .motif_wm_hints = x.XInternAtom(display, "_MOTIF_WM_HINTS", 0),
            .utf8_string = x.XInternAtom(display, "UTF8_STRING", 0),
            .clipboard = x.XInternAtom(display, "CLIPBOARD", 0),
            .targets = x.XInternAtom(display, "TARGETS", 0),
            .paste_property = x.XInternAtom(display, "KNOTS_PASTE", 0),
        };
    }
};

/// The display connection and what every window on it shares.
const Shared = struct {
    allocator: std.mem.Allocator,
    refs: usize = 1,
    display: *x.Display,
    screen: c_int,
    atoms: Atoms,
    /// The desktop's Xft.dpi over 96.
    scale: f32,
    wake_pipe: [2]posix.fd_t,
    external_wait: ?window.ExternalWait,
    event_filter: ?window.EventFilter,
    /// Owned; what this app last put on the clipboard, served to whoever asks for it.
    clipboard_text: []u8 = &.{},
    cursors: std.EnumArray(input_types.CursorShape, x.Cursor) = .initFill(x.None),
    blank_cursor: x.Cursor = x.None,
    first: ?*State = null,

    fn deinit(self: *Shared) void {
        for (self.cursors.values) |cursor| {
            if (cursor != x.None) _ = x.XFreeCursor(self.display, cursor);
        }
        if (self.blank_cursor != x.None) _ = x.XFreeCursor(self.display, self.blank_cursor);
        if (self.clipboard_text.len > 0) self.allocator.free(self.clipboard_text);
        _ = x.XCloseDisplay(self.display);
        closeFd(self.wake_pipe[0]);
        closeFd(self.wake_pipe[1]);
        self.allocator.destroy(self);
    }

    fn stateOf(self: *Shared, xwindow: x.Window) ?*State {
        var state = self.first;
        while (state) |current| : (state = current.next) {
            if (current.window == xwindow) return current;
        }
        return null;
    }

    fn cursorFor(self: *Shared, shape: input_types.CursorShape) x.Cursor {
        const cached = self.cursors.get(shape);
        if (cached != x.None) return cached;
        const glyph: c_uint = switch (shape) {
            .default => x.XC_left_ptr,
            .text => x.XC_xterm,
            .pointer => x.XC_hand2,
            .crosshair => x.XC_crosshair,
            .move => x.XC_fleur,
            .resize_horizontal => x.XC_sb_h_double_arrow,
            .resize_vertical => x.XC_sb_v_double_arrow,
            .resize_diagonal_nw_se => x.XC_bottom_right_corner,
            .resize_diagonal_ne_sw => x.XC_bottom_left_corner,
            .not_allowed => x.XC_X_cursor,
        };
        const cursor = x.XCreateFontCursor(self.display, glyph);
        self.cursors.set(shape, cursor);
        return cursor;
    }

    /// An empty 1×1 cursor, for hiding the pointer.
    fn blankCursor(self: *Shared, xwindow: x.Window) x.Cursor {
        if (self.blank_cursor != x.None) return self.blank_cursor;
        const bits = [1]u8{0};
        const pixmap = x.XCreateBitmapFromData(self.display, xwindow, &bits, 1, 1);
        if (pixmap == x.None) return x.None;
        defer _ = x.XFreePixmap(self.display, pixmap);
        var color = std.mem.zeroes(x.XColor);
        self.blank_cursor = x.XCreatePixmapCursor(self.display, pixmap, pixmap, &color, &color, 0, 0);
        return self.blank_cursor;
    }

    fn sendToWindowManager(self: *const Shared, xwindow: x.Window, message_type: x.Atom, data: [5]c_long) void {
        var event = std.mem.zeroes(x.XEvent);
        event.xclient = .{
            .type = x.ClientMessage,
            .serial = 0,
            .send_event = 1,
            .display = self.display,
            .window = xwindow,
            .message_type = message_type,
            .format = 32,
            .data = data,
        };
        _ = x.XSendEvent(self.display, x.XDefaultRootWindow(self.display), 0, x.SubstructureRedirectMask | x.SubstructureNotifyMask, &event);
        _ = x.XFlush(self.display);
    }
};

/// One window; on the heap, as events find it by pointer.
const State = struct {
    shared: *Shared,
    owner: ?*window.Window = null,
    next: ?*State = null,
    window: x.Window,
    /// In physical pixels.
    width: u32,
    height: u32,
    cursor_pos: [2]f64 = .{ 0, 0 },
    cursor_shape: input_types.CursorShape = .default,
    is_cursor_visible: bool = true,
    /// The edge a press would resize from, which sets the cursor; null away from the edges.
    resize_edge: ?ResizeEdge = null,
    undecorated: bool,
    resizable: bool,
    min_size: ?input_types.Size,
    max_size: ?input_types.Size,
    frame_requested: bool = false,
    should_close: bool = false,
    /// The last caption press, for a double click; ms since boot.
    caption_press_ms: ?u64 = null,
    /// Which keys are down, so a repeat the server sends shows as one.
    keys_down: std.bit_set.Array(usize, 256) = .empty,
    drop_paths_buf: [64][260]u8 = undefined,
    drop_slices: [64][]const u8 = undefined,

    fn logical(self: *const State, physical: [2]f64) [2]f64 {
        const scale: f64 = self.shared.scale;
        return .{ physical[0] / scale, physical[1] / scale };
    }

    fn displayMode(self: *const State) window.DisplayMode {
        const shared = self.shared;
        const atoms = shared.atoms;
        var actual_type: x.Atom = x.None;
        var actual_format: c_int = 0;
        var item_count: c_ulong = 0;
        var bytes_after: c_ulong = 0;
        var data: ?[*]u8 = null;
        if (x.XGetWindowProperty(shared.display, self.window, atoms.net_wm_state, 0, 64, 0, x.XA_ATOM, &actual_type, &actual_format, &item_count, &bytes_after, &data) != x.Success) return .windowed;
        const bytes = data orelse return .windowed;
        defer _ = x.XFree(bytes);
        if (actual_format != 32) return .windowed;
        const states: [*]const c_ulong = @ptrCast(@alignCast(bytes));
        var mode: window.DisplayMode = .windowed;
        for (states[0..item_count]) |state| {
            if (state == atoms.net_wm_state_fullscreen) return .fullscreen;
            if (state == atoms.net_wm_state_maximized_horz or state == atoms.net_wm_state_maximized_vert) mode = .maximized;
        }
        return mode;
    }

    fn setState(self: *const State, action: c_long, first: x.Atom, second: x.Atom) void {
        self.shared.sendToWindowManager(self.window, self.shared.atoms.net_wm_state, .{ action, @intCast(first), @intCast(second), 1, 0 });
    }

    fn toggleMaximized(self: *const State) void {
        const atoms = self.shared.atoms;
        const action: c_long = if (self.displayMode() == .maximized) STATE_REMOVE else STATE_ADD;
        self.setState(action, atoms.net_wm_state_maximized_horz, atoms.net_wm_state_maximized_vert);
    }

    fn resizeEdgeAt(self: *const State, pos: [2]f64) ?ResizeEdge {
        if (!self.undecorated or !self.resizable or self.displayMode() != .windowed) return null;
        const size = self.logical(.{ @floatFromInt(self.width), @floatFromInt(self.height) });
        const is_top = pos[1] < RESIZE_BORDER;
        const is_bottom = pos[1] >= size[1] - RESIZE_BORDER;
        const is_left = pos[0] < RESIZE_BORDER;
        const is_right = pos[0] >= size[0] - RESIZE_BORDER;
        if (is_top) return if (is_left) .top_left else if (is_right) .top_right else .top;
        if (is_bottom) return if (is_left) .bottom_left else if (is_right) .bottom_right else .bottom;
        if (is_left) return .left;
        if (is_right) return .right;
        return null;
    }

    fn applyCursor(self: *State) void {
        const shared = self.shared;
        const cursor = if (!self.is_cursor_visible) shared.blankCursor(self.window) else if (self.resize_edge) |edge| shared.cursorFor(edgeCursor(edge)) else shared.cursorFor(self.cursor_shape);
        _ = x.XDefineCursor(shared.display, self.window, cursor);
    }

    /// Hands a press on an undecorated window's edge or caption to the window manager; whether it took it.
    fn startWindowGesture(self: *State, button: *const x.XButtonEvent) bool {
        if (button.button != x.Button1) return false;
        if (self.resize_edge) |edge| {
            self.moveResize(button, @intFromEnum(edge));
            return true;
        }
        const owner = self.owner orelse return false;
        if (!self.undecorated or owner.hitRegionAt(self.cursor_pos) != .caption) return false;
        const now_ms = monotonicMs();
        const previous = self.caption_press_ms;
        self.caption_press_ms = now_ms;
        if (previous) |earlier| {
            if (now_ms -| earlier < DOUBLE_CLICK_MS) {
                self.caption_press_ms = null;
                self.toggleMaximized();
                return true;
            }
        }
        self.moveResize(button, MOVERESIZE_MOVE);
        return true;
    }

    fn moveResize(self: *const State, button: *const x.XButtonEvent, direction: c_long) void {
        const shared = self.shared;
        // The window manager grabs the pointer itself, which the press's own grab would refuse it.
        _ = x.XUngrabPointer(shared.display, x.CurrentTime);
        shared.sendToWindowManager(self.window, shared.atoms.net_wm_moveresize, .{ button.x_root, button.y_root, direction, @intCast(button.button), 1 });
    }
};

pub const Backend = struct {
    state: *State,

    const Self = @This();

    pub fn deinit(self: *const Self) void {
        const state = self.state;
        const shared = state.shared;
        var link = &shared.first;
        while (link.*) |current| : (link = &current.next) {
            if (current == state) {
                link.* = current.next;
                break;
            }
        }
        _ = x.XDestroyWindow(shared.display, state.window);
        _ = x.XFlush(shared.display);
        shared.allocator.destroy(state);
        shared.refs -= 1;
        if (shared.refs == 0) shared.deinit();
    }

    pub fn startCapture(self: *Self, owner: *window.Window) void {
        self.state.owner = owner;
    }

    pub fn pollEvents(self: *const Self, _: std.Io) void {
        dispatch(self.state.shared);
    }

    pub fn waitEvents(self: *const Self, _: std.Io) void {
        waitAndDispatch(self.state.shared, -1);
    }

    pub fn waitEventsTimeout(self: *const Self, _: std.Io, timeout_ms: u32) void {
        waitAndDispatch(self.state.shared, @intCast(@min(timeout_ms, std.math.maxInt(i32))));
    }

    pub fn postEmptyEvent(self: *const Self) void {
        const byte: [1]u8 = .{1};
        _ = std.c.write(self.state.shared.wake_pipe[1], &byte, 1);
    }

    pub fn requestFrame(self: *const Self, owner: *window.Window) void {
        if (self.state.frame_requested or !owner.isOpen()) return;
        self.state.frame_requested = true;
        self.postEmptyEvent();
    }

    pub fn isOpen(self: *const Self) bool {
        return !self.state.should_close;
    }

    pub fn close(self: *Self) void {
        self.state.should_close = true;
        self.postEmptyEvent();
    }

    pub fn getSize(self: *const Self) input_types.Size {
        const size = self.state.logical(.{ @floatFromInt(self.state.width), @floatFromInt(self.state.height) });
        return .{ .width = @intFromFloat(@round(size[0])), .height = @intFromFloat(@round(size[1])) };
    }

    pub fn getFramebufferSize(self: *const Self) input_types.Size {
        return .{ .width = self.state.width, .height = self.state.height };
    }

    pub fn computeContentScale(self: *const Self) f32 {
        return self.state.shared.scale;
    }

    pub fn getCursorPos(self: *const Self) [2]f64 {
        const shared = self.state.shared;
        var root: x.Window = undefined;
        var child: x.Window = undefined;
        var root_x: c_int = 0;
        var root_y: c_int = 0;
        var window_x: c_int = 0;
        var window_y: c_int = 0;
        var mask: c_uint = 0;
        if (x.XQueryPointer(shared.display, self.state.window, &root, &child, &root_x, &root_y, &window_x, &window_y, &mask) == 0) return self.state.cursor_pos;
        return self.state.logical(.{ @floatFromInt(window_x), @floatFromInt(window_y) });
    }

    pub fn getNativeHandle(self: *const Self, _: ?[:0]const u8) gpu.Context.WindowHandle {
        return .{ .linux = .{ .x11 = .{
            .display = @ptrCast(self.state.shared.display),
            .window = self.state.window,
        } } };
    }

    pub fn setCursorVisible(self: *Self, visible: bool) void {
        if (self.state.is_cursor_visible == visible) return;
        self.state.is_cursor_visible = visible;
        self.state.applyCursor();
    }

    /// Without an input method, typed text comes from the key presses alone.
    pub fn updateTextInput(_: *Self, _: *window.Window, _: window.TextInputState.Change) void {}

    pub fn setCursorShape(self: *Self, shape: input_types.CursorShape) void {
        if (self.state.cursor_shape == shape) return;
        self.state.cursor_shape = shape;
        self.state.applyCursor();
    }

    pub fn setTitle(self: *Self, title: []const u8) !void {
        const shared = self.state.shared;
        const terminated = try shared.allocator.dupeSentinel(u8, title, 0);
        defer shared.allocator.free(terminated);
        _ = x.XStoreName(shared.display, self.state.window, terminated.ptr);
        _ = x.XChangeProperty(shared.display, self.state.window, shared.atoms.net_wm_name, shared.atoms.utf8_string, 8, x.PropModeReplace, terminated.ptr, @intCast(terminated.len));
        _ = x.XFlush(shared.display);
    }

    pub fn setDisplayMode(self: *Self, mode: window.DisplayMode) bool {
        const state = self.state;
        const atoms = state.shared.atoms;
        const current = state.displayMode();
        if (current == mode) return true;
        if (current == .fullscreen) state.setState(STATE_REMOVE, atoms.net_wm_state_fullscreen, x.None);
        switch (mode) {
            .windowed => state.setState(STATE_REMOVE, atoms.net_wm_state_maximized_horz, atoms.net_wm_state_maximized_vert),
            .maximized => state.setState(STATE_ADD, atoms.net_wm_state_maximized_horz, atoms.net_wm_state_maximized_vert),
            .fullscreen => state.setState(STATE_ADD, atoms.net_wm_state_fullscreen, x.None),
        }
        return true;
    }

    pub fn getDisplayMode(self: *const Self) window.DisplayMode {
        return self.state.displayMode();
    }

    pub fn minimize(self: *Self) void {
        const shared = self.state.shared;
        _ = x.XIconifyWindow(shared.display, self.state.window, shared.screen);
        _ = x.XFlush(shared.display);
    }

    pub fn nativeControlsWidth(_: *const Self) f32 {
        return 0;
    }

    pub fn consumeResize(self: *Self, owner: *window.Window) ?window.ResizeEvent {
        if (!owner.resized) return null;
        owner.resized = false;
        return .{
            .logical = self.getSize(),
            .physical = self.getFramebufferSize(),
            .content_scale = self.computeContentScale(),
        };
    }

    /// Nothing is ever dropped, as the backend takes no drag and drop.
    pub fn consumeDrops(self: *Self, _: *window.Window, allocator: std.mem.Allocator, n: usize) ![][]const u8 {
        return drop_paths.copy(allocator, self.state.drop_slices[0..n]);
    }

    /// The text arrives later through pushPaste, once the clipboard's owner has sent it.
    pub fn requestPaste(self: *Self, _: *window.Window) !void {
        const shared = self.state.shared;
        if (shared.clipboard_text.len > 0 and x.XGetSelectionOwner(shared.display, shared.atoms.clipboard) == self.state.window) {
            if (self.state.owner) |owner| owner.pushPaste(shared.clipboard_text);
            return;
        }
        _ = x.XConvertSelection(shared.display, shared.atoms.clipboard, shared.atoms.utf8_string, shared.atoms.paste_property, self.state.window, x.CurrentTime);
        _ = x.XFlush(shared.display);
    }

    pub fn setClipboardText(self: *Self, _: std.mem.Allocator, text: []const u8) !bool {
        const shared = self.state.shared;
        const copy = try shared.allocator.dupe(u8, text);
        if (shared.clipboard_text.len > 0) shared.allocator.free(shared.clipboard_text);
        shared.clipboard_text = copy;
        _ = x.XSetSelectionOwner(shared.display, shared.atoms.clipboard, self.state.window, x.CurrentTime);
        _ = x.XFlush(shared.display);
        return x.XGetSelectionOwner(shared.display, shared.atoms.clipboard) == self.state.window;
    }
};

pub fn init(_: std.Io, allocator: std.mem.Allocator, cfg: window.Config) !Backend {
    const display = x.XOpenDisplay(null) orelse return error.DisplayUnavailable;
    errdefer _ = x.XCloseDisplay(display);
    // Held keys then repeat as presses alone, without a release between, so a repeat is told from a new press.
    _ = x.XkbSetDetectableAutoRepeat(display, 1, null);
    var wake_pipe: [2]posix.fd_t = undefined;
    if (std.c.pipe2(&wake_pipe, .{ .NONBLOCK = true, .CLOEXEC = true }) != 0) return error.PipeFailed;
    errdefer closeFd(wake_pipe[0]);
    errdefer closeFd(wake_pipe[1]);
    const shared = try allocator.create(Shared);
    shared.* = .{
        .allocator = allocator,
        .display = display,
        .screen = x.XDefaultScreen(display),
        .atoms = .init(display),
        .scale = desktopScale(display),
        .wake_pipe = wake_pipe,
        .external_wait = cfg.external_wait,
        .event_filter = cfg.event_filter,
        .refs = 0,
    };
    errdefer allocator.destroy(shared);
    return createWindow(shared, cfg);
}

pub fn initSecondary(primary: *const Backend, _: std.Io, _: std.mem.Allocator, cfg: window.Config) !Backend {
    return createWindow(primary.state.shared, cfg);
}

fn createWindow(shared: *Shared, cfg: window.Config) !Backend {
    const display = shared.display;
    const scale = shared.scale;
    const width: u32 = @intFromFloat(@round(@as(f32, @floatFromInt(cfg.width)) * scale));
    const height: u32 = @intFromFloat(@round(@as(f32, @floatFromInt(cfg.height)) * scale));
    const background: c_ulong = if (cfg.background) |rgb| (@as(c_ulong, rgb[0]) << 16) | (@as(c_ulong, rgb[1]) << 8) | rgb[2] else 0;
    var attributes = std.mem.zeroes(x.XSetWindowAttributes);
    attributes.background_pixel = background;
    attributes.event_mask = x.ExposureMask | x.StructureNotifyMask | x.KeyPressMask | x.KeyReleaseMask | x.ButtonPressMask | x.ButtonReleaseMask |
        x.PointerMotionMask | x.LeaveWindowMask | x.FocusChangeMask | x.PropertyChangeMask;
    const root = x.XDefaultRootWindow(display);
    const xwindow = x.XCreateWindow(display, root, 0, 0, @max(width, 1), @max(height, 1), 0, x.CopyFromParent, x.InputOutput, null, x.CWBackPixel | x.CWEventMask, &attributes);
    if (xwindow == x.None) return error.CreateWindowFailed;
    errdefer _ = x.XDestroyWindow(display, xwindow);

    var protocols = [_]x.Atom{shared.atoms.wm_delete_window};
    _ = x.XSetWMProtocols(display, xwindow, &protocols, protocols.len);
    if (cfg.decorations == .none) {
        // Flags, functions, decorations, input mode and status, as Motif's window managers read them.
        const hints = [5]c_ulong{ MOTIF_HINTS_DECORATIONS, 0, 0, 0, 0 };
        _ = x.XChangeProperty(display, xwindow, shared.atoms.motif_wm_hints, shared.atoms.motif_wm_hints, 32, x.PropModeReplace, @ptrCast(&hints), hints.len);
    }
    setSizeHints(display, xwindow, cfg, scale);
    const app_id = cfg.app_id orelse "knots";
    var class_buffer: [256]u8 = undefined;
    // The instance and class names, each ended by a NUL, which desktops match windows by.
    const class = std.mem.print(&class_buffer, "{s}\x00{s}\x00", .{ app_id, app_id }) catch "knots\x00knots\x00";
    _ = x.XChangeProperty(display, xwindow, x.XA_WM_CLASS, x.XA_STRING, 8, x.PropModeReplace, class.ptr, @intCast(class.len));

    const state = try shared.allocator.create(State);
    state.* = .{
        .shared = shared,
        .window = xwindow,
        .width = width,
        .height = height,
        .undecorated = cfg.decorations == .none,
        .resizable = cfg.resizable,
        .min_size = cfg.min_size,
        .max_size = cfg.max_size,
        .next = shared.first,
    };
    shared.first = state;
    shared.refs += 1;
    var backend: Backend = .{ .state = state };
    backend.setTitle(cfg.title) catch {};
    _ = x.XMapWindow(display, xwindow);
    _ = x.XFlush(display);
    return backend;
}

fn setSizeHints(display: *x.Display, xwindow: x.Window, cfg: window.Config, scale: f32) void {
    var hints = std.mem.zeroes(x.XSizeHints);
    if (!cfg.resizable) {
        hints.flags |= x.PMinSize | x.PMaxSize;
        hints.min_width = @intFromFloat(@round(@as(f32, @floatFromInt(cfg.width)) * scale));
        hints.min_height = @intFromFloat(@round(@as(f32, @floatFromInt(cfg.height)) * scale));
        hints.max_width = hints.min_width;
        hints.max_height = hints.min_height;
    } else {
        if (cfg.min_size) |size| {
            hints.flags |= x.PMinSize;
            hints.min_width = @intFromFloat(@round(@as(f32, @floatFromInt(size.width)) * scale));
            hints.min_height = @intFromFloat(@round(@as(f32, @floatFromInt(size.height)) * scale));
        }
        if (cfg.max_size) |size| {
            hints.flags |= x.PMaxSize;
            hints.max_width = @intFromFloat(@round(@as(f32, @floatFromInt(size.width)) * scale));
            hints.max_height = @intFromFloat(@round(@as(f32, @floatFromInt(size.height)) * scale));
        }
    }
    x.XSetWMNormalHints(display, xwindow, &hints);
}

/// The desktop's Xft.dpi over 96, or 1 when it doesn't say.
fn desktopScale(display: *x.Display) f32 {
    const resources = x.XResourceManagerString(display) orelse return 1;
    var lines = std.mem.splitScalar(u8, std.mem.span(resources), '\n');
    while (lines.next()) |line| {
        const rest = if (std.mem.startsWith(u8, line, "Xft.dpi:")) line["Xft.dpi:".len..] else continue;
        const dpi = std.fmt.parseFloat(f32, std.mem.trim(u8, rest, " \t")) catch return 1;
        return if (dpi > 0) dpi / 96 else 1;
    }
    return 1;
}

/// Through the host's own wait when it gave one, so its events run meanwhile.
fn waitAndDispatch(shared: *Shared, timeout_ms: i32) void {
    _ = x.XFlush(shared.display);
    if (x.XPending(shared.display) == 0) {
        var fds = [2]posix.pollfd{
            .{ .fd = x.XConnectionNumber(shared.display), .events = posix.POLL.IN, .revents = 0 },
            .{ .fd = shared.wake_pipe[0], .events = posix.POLL.IN, .revents = 0 },
        };
        if (shared.external_wait) |external| {
            external.wait(external.context, &fds, timeout_ms);
        } else {
            _ = posix.poll(&fds, timeout_ms) catch 0;
        }
    }
    dispatch(shared);
}

fn dispatch(shared: *Shared) void {
    drainWake(shared);
    while (x.XPending(shared.display) > 0) {
        var event: x.XEvent = undefined;
        _ = x.XNextEvent(shared.display, &event);
        handleEvent(shared, &event);
    }
    dispatchFrames(shared);
}

fn drainWake(shared: *Shared) void {
    var buffer: [64]u8 = undefined;
    while (std.c.read(shared.wake_pipe[0], &buffer, buffer.len) > 0) {}
}

fn dispatchFrames(shared: *Shared) void {
    var state = shared.first;
    while (state) |current| {
        state = current.next;
        if (!current.frame_requested) continue;
        current.frame_requested = false;
        const owner = current.owner orelse continue;
        if (owner.isOpen()) owner.stepFrame();
    }
}

fn handleEvent(shared: *Shared, event: *x.XEvent) void {
    if (shared.event_filter) |event_filter| {
        if (event_filter.filter(event_filter.context, event)) return;
    }
    if (event.type == x.SelectionRequest) return serveSelection(shared, &event.xselectionrequest);
    const state = shared.stateOf(event.xany.window) orelse return;
    const owner = state.owner orelse return;
    switch (event.type) {
        x.Expose => if (event.xexpose.count == 0) {
            state.frame_requested = true;
        },
        x.ConfigureNotify => {
            const configure = &event.xconfigure;
            const width: u32 = @intCast(@max(configure.width, 1));
            const height: u32 = @intCast(@max(configure.height, 1));
            if (width == state.width and height == state.height) return;
            state.width = width;
            state.height = height;
            owner.markResized();
            state.frame_requested = true;
        },
        x.ClientMessage => {
            const message = &event.xclient;
            if (message.message_type != shared.atoms.wm_protocols or message.data[0] != shared.atoms.wm_delete_window) return;
            owner.markClosed();
            state.should_close = true;
        },
        x.MotionNotify => {
            const motion = &event.xmotion;
            state.cursor_pos = state.logical(.{ @floatFromInt(motion.x), @floatFromInt(motion.y) });
            const edge = state.resizeEdgeAt(state.cursor_pos);
            if (edge != state.resize_edge) {
                state.resize_edge = edge;
                state.applyCursor();
            }
            owner.setCursorPos(state.cursor_pos);
        },
        x.LeaveNotify => if (event.xcrossing.mode == x.NotifyNormal) owner.pointerLeft(),
        x.ButtonPress, x.ButtonRelease => onButton(state, owner, &event.xbutton, event.type == x.ButtonPress),
        x.KeyPress, x.KeyRelease => onKey(state, owner, &event.xkey, event.type == x.KeyPress),
        x.FocusIn => {
            owner.setFocused(true);
            owner.setMods(.{});
        },
        x.FocusOut => {
            owner.setFocused(false);
            state.keys_down = .empty;
        },
        x.SelectionNotify => readPaste(shared, state, owner, &event.xselection),
        else => {},
    }
}

fn onButton(state: *State, owner: *window.Window, button: *const x.XButtonEvent, is_press: bool) void {
    const pos = state.logical(.{ @floatFromInt(button.x), @floatFromInt(button.y) });
    state.cursor_pos = pos;
    if (is_press and state.startWindowGesture(button)) return;
    switch (button.button) {
        x.Button1 => owner.setMouseButton(.left, is_press, pos),
        x.Button2 => owner.setMouseButton(.middle, is_press, pos),
        x.Button3 => owner.setMouseButton(.right, is_press, pos),
        8 => owner.setMouseButton(.back, is_press, pos),
        9 => owner.setMouseButton(.forward, is_press, pos),
        // A wheel notch arrives as a press and release of buttons 4 to 7; only the press counts.
        4 => if (is_press) owner.addScrollLines(0, -WHEEL_LINES),
        5 => if (is_press) owner.addScrollLines(0, WHEEL_LINES),
        6 => if (is_press) owner.addScrollLines(-WHEEL_LINES, 0),
        7 => if (is_press) owner.addScrollLines(WHEEL_LINES, 0),
        else => {},
    }
}

fn onKey(state: *State, owner: *window.Window, key_event: *x.XKeyEvent, is_press: bool) void {
    const mods = modsOf(key_event.state);
    owner.setMods(mods);
    if (key_event.keycode < EVDEV_OFFSET or key_event.keycode >= 256) return;
    const keycode: usize = key_event.keycode;
    const unshifted = latin1Char(@truncate(x.XLookupKeysym(key_event, 0)));
    const translated = input_types.layoutKey(keymap.translateEvdev(@intCast(keycode - EVDEV_OFFSET)), unshifted);
    if (!is_press) {
        state.keys_down.unset(keycode);
        owner.pushKey(@backingInt(translated), .release, mods);
        return;
    }
    const action: input_types.KeyAction = if (state.keys_down.isSet(keycode)) .repeat else .press;
    state.keys_down.set(keycode);
    var typed: [8]u8 = undefined;
    const length = x.XLookupString(key_event, &typed, typed.len, null, null);
    const char: ?u21 = if (length == 1) latin1Char(typed[0]) else null;
    owner.pushKeyText(@backingInt(translated), action, mods, char orelse 0);
    const typed_char = char orelse return;
    if ((mods.ctrl and !mods.alt) or mods.super) return;
    var utf8: [4]u8 = undefined;
    const encoded_length = std.unicode.utf8Encode(typed_char, &utf8) catch return;
    owner.pushText(utf8[0..encoded_length]);
}

/// A printable Latin-1 character, which XLookupString gives and is its own code point; null for a control character.
fn latin1Char(byte: u32) ?u21 {
    if (byte < 0x20 or byte == 0x7F or byte > 0xFF) return null;
    if (byte >= 0x80 and byte < 0xA0) return null;
    return @intCast(byte);
}

fn modsOf(state: c_uint) input_types.Mods {
    return .{
        .shift = state & x.ShiftMask != 0,
        .ctrl = state & x.ControlMask != 0,
        .alt = state & x.Mod1Mask != 0,
        .super = state & x.Mod4Mask != 0,
    };
}

fn edgeCursor(edge: ResizeEdge) input_types.CursorShape {
    return switch (edge) {
        .top, .bottom => .resize_vertical,
        .left, .right => .resize_horizontal,
        .top_left, .bottom_right => .resize_diagonal_nw_se,
        .top_right, .bottom_left => .resize_diagonal_ne_sw,
    };
}

/// Hands the clipboard's text to an app that asked for it, as UTF-8.
fn serveSelection(shared: *Shared, request: *const x.XSelectionRequestEvent) void {
    var reply = std.mem.zeroes(x.XEvent);
    reply.xselection = .{
        .type = x.SelectionNotify,
        .serial = 0,
        .send_event = 1,
        .display = shared.display,
        .requestor = request.requestor,
        .selection = request.selection,
        .target = request.target,
        .property = x.None,
        .time = request.time,
    };
    const property = if (request.property != x.None) request.property else request.target;
    if (request.selection == shared.atoms.clipboard) {
        if (request.target == shared.atoms.targets) {
            const targets = [_]x.Atom{ shared.atoms.targets, shared.atoms.utf8_string, x.XA_STRING };
            _ = x.XChangeProperty(shared.display, request.requestor, property, x.XA_ATOM, 32, x.PropModeReplace, @ptrCast(&targets), targets.len);
            reply.xselection.property = property;
        } else if (request.target == shared.atoms.utf8_string or request.target == x.XA_STRING) {
            _ = x.XChangeProperty(shared.display, request.requestor, property, request.target, 8, x.PropModeReplace, shared.clipboard_text.ptr, @intCast(shared.clipboard_text.len));
            reply.xselection.property = property;
        }
    }
    _ = x.XSendEvent(shared.display, request.requestor, 0, x.NoEventMask, &reply);
    _ = x.XFlush(shared.display);
}

fn readPaste(shared: *Shared, state: *State, owner: *window.Window, notify: *const x.XSelectionEvent) void {
    if (notify.property == x.None) return;
    var actual_type: x.Atom = x.None;
    var actual_format: c_int = 0;
    var item_count: c_ulong = 0;
    var bytes_after: c_ulong = 0;
    var data: ?[*]u8 = null;
    if (x.XGetWindowProperty(shared.display, state.window, notify.property, 0, MAX_PASTE_BYTES / 4, 1, x.AnyPropertyType, &actual_type, &actual_format, &item_count, &bytes_after, &data) != x.Success) return;
    const bytes = data orelse return;
    defer _ = x.XFree(bytes);
    if (actual_format != 8) return;
    owner.pushPaste(bytes[0..item_count]);
}

fn monotonicMs() u64 {
    var now: std.c.timespec = undefined;
    if (std.c.clock_gettime(.MONOTONIC, &now) != 0) return 0;
    return @as(u64, @intCast(now.sec)) * std.time.ms_per_s + @as(u64, @intCast(@divTrunc(now.nsec, std.time.ns_per_ms)));
}

fn closeFd(fd: posix.fd_t) void {
    if (fd >= 0) _ = std.c.close(fd);
}
