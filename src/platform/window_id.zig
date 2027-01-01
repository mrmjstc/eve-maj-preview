//! Windows as shared code holds them, an HWND on Windows and an X11 Window on Linux, and what shared code asks of them.
const builtin = @import("builtin");
const geometry = @import("../util/geometry.zig");

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/window_id.zig"),
    .linux => @import("x11/window_id.zig"),
    else => @compileError("Unsupported OS"),
};

/// How minimizing and restoring look.
pub const Transition = enum {
    /// Animated as the user's OS settings say.
    system,
    /// Windows only: the window's animation stays off until a `.system` transition or restoreAnimation; X11's window manager animates by its own settings.
    instant,
};

pub const ActivateOptions = struct {
    /// Windows only: locks the foreground once the switch lands, until a click or an Alt press.
    locks: bool = false,
    transition: Transition = .system,
};

/// A top-level window, usually another app's: a plain value that compares, hashes and copies like an integer, never 0 for a real window.
pub const WindowId = enum(usize) {
    _,

    pub fn fromInt(value: usize) WindowId {
        return @fromBackingInt(value);
    }

    pub fn toInt(self: WindowId) usize {
        return @backingInt(self);
    }

    /// False once the window has closed.
    pub fn exists(self: WindowId) bool {
        return impl.exists(self);
    }

    pub fn isMinimized(self: WindowId) bool {
        return impl.isMinimized(self);
    }

    pub fn isMaximized(self: WindowId) bool {
        return impl.isMaximized(self);
    }

    /// Where the whole window sits on screen, frame included; null, for the caller to log, if it can't be read.
    pub fn frameRect(self: WindowId) ?geometry.Rect {
        return impl.frameRect(self);
    }

    /// Inside the frame, in pixels; null, for the caller to log, if it can't be read.
    pub fn clientSize(self: WindowId) ?geometry.Size {
        return impl.clientSize(self);
    }

    /// Asks the window's app to close it, as its close button would; the app may still refuse.
    pub fn requestClose(self: WindowId) !void {
        return impl.requestClose(self);
    }

    /// Asynchronous on both OSes; on Windows a frozen client's waits until it recovers, and is dropped if the user switches to it first.
    pub fn minimize(self: WindowId, transition: Transition) !void {
        return impl.minimize(self, transition);
    }

    /// Always ends at the window's normal size and place, even if it was maximized before it was minimized.
    pub fn restore(self: WindowId, transition: Transition) !void {
        return impl.restore(self, transition);
    }

    /// Moves the frame's top-left, and gives the frame `frame_size` unless that's null, without activating or restacking it.
    pub fn moveTo(self: WindowId, top_left: geometry.Point, frame_size: ?geometry.Size) !void {
        return impl.moveTo(self, top_left, frame_size);
    }

    /// Brings another app's window forward with the keyboard, unminimized; a maximized one stays maximized.
    pub fn activate(self: WindowId, options: ActivateOptions) !void {
        return impl.activate(self, options);
    }

    /// Undoes what an `.instant` transition left on the window.
    pub fn restoreAnimation(self: WindowId) void {
        impl.restoreAnimation(self);
    }

    /// Brings it forward with the keyboard, for the app's own windows or to hand the keyboard back.
    pub fn takeForeground(self: WindowId) !void {
        return impl.takeForeground(self);
    }

    /// One of the app's own windows.
    pub fn isOwn(self: WindowId) bool {
        return impl.isOwn(self);
    }

    /// Null unless it's one of the app's own windows.
    pub fn ownWindow(self: WindowId) ?OwnWindow {
        if (!self.isOwn()) return null;
        return .fromInt(self.toInt());
    }

    /// Topmost, leaving out the shell's windows, which belong above the thumbnails; never on X11.
    pub fn isTopmostApp(self: WindowId) bool {
        return impl.isTopmostApp(self);
    }

    /// Puts Explorer's taskbar or tray flyout over the panels once it has focus; nothing for another window, or on X11.
    pub fn raiseTaskbar(self: WindowId) void {
        impl.raiseTaskbar(self);
    }

    /// Undoes raiseTaskbar as this client takes focus, so the taskbar doesn't stay over the game; nothing on X11.
    pub fn putTaskbarBehind(self: WindowId) void {
        impl.putTaskbarBehind(self);
    }

    /// The desktop, or on X11 a panel of the desktop's, which focus can land on without the user switching apps.
    pub fn isDesktopShell(self: WindowId) bool {
        return impl.isDesktopShell(self);
    }

    /// The window with focus, a client's or not; null when none has.
    pub fn foreground() ?WindowId {
        return impl.foreground();
    }
};

/// One of the app's own windows, as input arrives on it; a plain value like WindowId, never 0 for a real window.
pub const OwnWindow = enum(usize) {
    _,

    pub fn fromInt(value: usize) OwnWindow {
        return @fromBackingInt(value);
    }

    pub fn toInt(self: OwnWindow) usize {
        return @backingInt(self);
    }

    /// The same window as a WindowId, for code that keys on either kind.
    pub fn windowId(self: OwnWindow) WindowId {
        return .fromInt(self.toInt());
    }

    /// Asks for one pointer_leave when the pointer next leaves it; false if it couldn't be armed.
    pub fn trackPointerLeave(self: OwnWindow) bool {
        return impl.trackPointerLeave(self);
    }
};

/// Lifts the foreground lock ActivateOptions.locks took, which Windows keeps when focus leaves EVE other than by a click or Alt; nothing on X11.
pub fn unlockForeground() void {
    impl.unlockForeground();
}

/// Undoes raiseTaskbar at exit, when no client may take focus again; nothing on X11.
pub fn restoreTaskbar() void {
    impl.restoreTaskbar();
}
