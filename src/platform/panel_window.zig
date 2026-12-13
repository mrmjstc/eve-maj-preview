//! A panel redrawn into a bitmap, shared by the client list, the History, Map and Intel panels and their menus: its window, font, bitmap and redraw skipping; on Windows a layered popup or a framed window, on X11 an ARGB window.
const std = @import("std");
const builtin = @import("builtin");
const win32 = @import("win32.zig");
const fonts = @import("fonts.zig");
const overlay_bitmap = @import("overlay_bitmap.zig");
const text = @import("text.zig");
const window_event = @import("window_event.zig");
const window_id = @import("window_id.zig");
const geometry = @import("../util/geometry.zig");

const OverlayBitmap = overlay_bitmap.OverlayBitmap;
const OwnWindow = window_id.OwnWindow;
const Point = geometry.Point;
const Size = geometry.Size;
const WindowEvent = window_event.WindowEvent;
const WindowId = window_id.WindowId;

const impl = switch (builtin.os.tag) {
    .windows => @import("windows/panel_window.zig"),
    .linux => @import("x11/panel_window.zig"),
    else => @compileError("Unsupported OS"),
};

/// A normal window gets the OS's frame and its rounded corners; X11's is undecorated, so a panel draws its own.
pub const HAS_NATIVE_FRAME: bool = impl.HAS_NATIVE_FRAME;
/// What panels make their windows with: Windows' module handle, nothing on X11.
pub const Instance = impl.Instance;

/// Must stay put once attachOwner has run, as its window's input finds it by address.
pub const PanelWindow = struct {
    impl: impl.PanelWindow,

    /// A borderless overlay at `rect`, hidden until its first present.
    pub fn init(allocator: std.mem.Allocator, instance: Instance, class_name: [*:0]const u8, title: [*:0]const u8, rect: geometry.Rect, is_topmost: bool) !PanelWindow {
        return .{ .impl = try .init(allocator, instance, class_name, title, rect, is_topmost) };
    }

    /// A normal window on the taskbar that draws its own title bar; `client_rect` is the area the panel draws.
    pub fn initNative(allocator: std.mem.Allocator, instance: Instance, class_name: [*:0]const u8, title: [*:0]const u8, client_rect: geometry.Rect, is_topmost: bool) !PanelWindow {
        return .{ .impl = try .initNative(allocator, instance, class_name, title, client_rect, is_topmost) };
    }

    pub fn deinit(self: *PanelWindow) void {
        self.impl.deinit();
    }

    /// Routes the window's input to `owner`'s PanelClass `handle`; call once both are where they stay.
    pub fn attachOwner(self: *const PanelWindow, owner: *anyopaque) !void {
        return self.impl.attachOwner(owner);
    }

    /// What the panel draws with, too.
    pub fn panelAllocator(self: *const PanelWindow) std.mem.Allocator {
        return self.impl.allocator;
    }

    /// The client area's; negative before an overlay's first frame.
    pub fn clientSize(self: *const PanelWindow) Size {
        return .{ .width = self.impl.width, .height = self.impl.height };
    }

    /// For a normal window's resized event, which its owner hands back; false if the size didn't change.
    pub fn setClientSize(self: *PanelWindow, new_size: Size) bool {
        if (new_size.width == self.impl.width and new_size.height == self.impl.height) return false;
        self.impl.width = new_size.width;
        self.impl.height = new_size.height;
        return true;
    }

    /// Made by ensureFont.
    pub fn font(self: *const PanelWindow) *const text.CachedFont {
        return &self.impl.font;
    }

    /// A smaller font for headers and secondary text, made by ensureSmallFont.
    pub fn smallFont(self: *const PanelWindow) *const text.CachedFont {
        return &self.impl.small_font;
    }

    /// Makes `font` match these settings, recreating it after a live-previewed change.
    pub fn ensureFont(self: *PanelWindow, context: []const u8, name: []const u8, size: i32, weight: fonts.FontWeight) !void {
        try self.impl.ensureFont(context, name, size, weight);
    }

    /// Like ensureFont, for smallFont.
    pub fn ensureSmallFont(self: *PanelWindow, context: []const u8, name: []const u8, size: i32, weight: fonts.FontWeight) !void {
        try self.impl.ensureSmallFont(context, name, size, weight);
    }

    /// Moves the panel when its configured position changes.
    pub fn followPosition(self: *PanelWindow, x: i32, y: i32) void {
        self.impl.followPosition(x, y);
    }

    /// Moves the panel under the user's drag, keeping its place in the stacking order; followPosition then sees the saved position as reached.
    pub fn dragTo(self: *PanelWindow, x: i32, y: i32) void {
        self.impl.dragTo(x, y);
    }

    /// Resizes a normal window when its configured client size changes; a maximized one waits until it's restored.
    pub fn followSize(self: *PanelWindow, width: i32, height: i32) void {
        self.impl.followSize(width, height);
    }

    /// Only touches the window when `is_topmost` changes, so it can be called every frame.
    pub fn followTopmost(self: *PanelWindow, is_topmost: bool) void {
        self.impl.followTopmost(is_topmost);
    }

    /// Back above the other topmost windows, such as a panel that raised itself over this popup.
    pub fn raiseTopmost(self: *const PanelWindow) void {
        self.impl.raiseTopmost();
    }

    /// Minimized counts as shown.
    pub fn isShown(self: *const PanelWindow) bool {
        return self.impl.isShown();
    }

    pub fn isMaximized(self: *const PanelWindow) bool {
        return self.impl.isMaximized();
    }

    pub fn minimize(self: *const PanelWindow) void {
        self.impl.minimize();
    }

    pub fn toggleMaximized(self: *const PanelWindow) void {
        self.impl.toggleMaximized();
    }

    /// Arrives as close_requested once the current input is handled, as the OS's own close does.
    pub fn requestClose(self: *const PanelWindow) void {
        self.impl.requestClose();
    }

    /// As the taskbar shows it.
    pub fn setTitle(self: *const PanelWindow, title: [:0]const u8) void {
        self.impl.setTitle(title);
    }

    /// Brings a normal window forward with the keyboard.
    pub fn takeKeyboard(self: *const PanelWindow) !void {
        return self.impl.takeKeyboard();
    }

    /// Whether `signature` matches the last frame shown, so there's nothing to redraw; keeps the window shown either way.
    pub fn isUnchanged(self: *PanelWindow, signature: u64) bool {
        return self.impl.isUnchanged(signature);
    }

    /// Sizes the window and its bitmap to `width`×`height`, and returns the bitmap cleared for drawing.
    pub fn beginFrame(self: *PanelWindow, width: i32, height: i32) !*OverlayBitmap {
        return self.impl.beginFrame(width, height);
    }

    /// Like beginFrame, filled with `argb` rather than cleared, for a panel whose background covers it all anyway.
    pub fn beginFrameFilled(self: *PanelWindow, width: i32, height: i32, argb: u32) !*OverlayBitmap {
        return self.impl.beginFrameFilled(width, height, argb);
    }

    /// Shows the frame drawn since beginFrame; `signature` identifies it for isUnchanged.
    pub fn present(self: *PanelWindow, opacity: u8, signature: u64) void {
        self.impl.present(opacity, signature);
    }

    /// For a normal window's paint event.
    pub fn paint(self: *const PanelWindow) void {
        self.impl.paint();
    }

    pub fn hide(self: *PanelWindow) void {
        self.impl.hide();
    }

    /// On the screen; null, logged, if the window's position can't be read.
    pub fn bounds(self: *const PanelWindow) ?geometry.Rect {
        return self.impl.bounds();
    }

    /// Null, logged, if the window's position can't be read.
    pub fn topLeft(self: *const PanelWindow) ?Point {
        return self.impl.topLeft();
    }

    /// Stable while the panel lives, for the diagnostics that key its drawn text on it.
    pub fn recordKey(self: *const PanelWindow) usize {
        return self.impl.recordKey();
    }

    /// The window input arrives on, as snapping and drags name it.
    pub fn ownWindow(self: *const PanelWindow) OwnWindow {
        return self.impl.ownWindow();
    }

    pub fn windowId(self: *const PanelWindow) WindowId {
        return self.impl.windowId();
    }

    pub fn setClickThrough(self: *const PanelWindow, is_click_through: bool) void {
        self.impl.setClickThrough(is_click_through);
    }

    /// `screen` in the window's client pixels.
    pub fn clientPoint(self: *const PanelWindow, screen: Point) Point {
        return self.impl.clientPoint(screen);
    }

    /// Asks for one pointer_leave when the pointer next leaves; false if it couldn't be armed.
    pub fn trackPointerLeave(self: *const PanelWindow) bool {
        return self.impl.trackPointerLeave();
    }

    /// Sends the pointer's moves and release here even outside the window, until releasePointer.
    pub fn capturePointer(self: *const PanelWindow) void {
        self.impl.capturePointer();
    }

    /// Ends capturePointer, which sends this window a capture_lost.
    pub fn releasePointer(self: *const PanelWindow) void {
        self.impl.releasePointer();
    }

    /// Restarts the timer if it's running; each firing arrives as a timer event with `id`.
    pub fn startTimer(self: *const PanelWindow, id: usize, interval_ms: u32) !void {
        return self.impl.startTimer(id, interval_ms);
    }

    pub fn stopTimer(self: *const PanelWindow, id: usize) void {
        self.impl.stopTimer(id);
    }

    /// The client area a normal window keeps to while the user resizes it.
    pub fn setMinimumSize(self: *PanelWindow, width: i32, height: i32) void {
        self.impl.setMinimumSize(width, height);
    }

    /// setMinimumSize's size with Windows' frame around it, for WM_GETMINMAXINFO; null without a native frame.
    pub fn minimumOuterSize(self: *const PanelWindow) ?geometry.Size {
        return self.impl.minimumOuterSize();
    }

    /// Of the screen the window is on; null on X11, or if it can't be read, which the Windows backend logs.
    pub fn refreshHz(self: *const PanelWindow) ?u32 {
        return self.impl.refreshHz();
    }
};

/// Hands its panels' input to `handle` on their attached owners; `register(instance)` once, before the first panel.
pub fn PanelClass(comptime Owner: type, comptime class_name: [*:0]const u8, comptime handle: fn (*Owner, WindowEvent) bool) type {
    return impl.PanelClass(Owner, class_name, handle);
}

/// The shown panels' rects, but `except`'s, for snapping to them; as many as `buffer` holds.
pub fn shownBounds(except: OwnWindow, buffer: []geometry.Rect) []geometry.Rect {
    return impl.shownBounds(except, buffer);
}

/// Windows only: a normal window's WM_NCCALCSIZE, which gives the caption's room to the client area.
pub fn calcClientArea(hwnd: win32.HWND, wParam: win32.WPARAM, lParam: win32.LPARAM) win32.LRESULT {
    return impl.calcClientArea(hwnd, wParam, lParam);
}

/// Windows only: a normal window's WM_NCHITTEST for its frame; HTCLIENT away from it.
pub fn hitTestFrame(hwnd: win32.HWND, wParam: win32.WPARAM, lParam: win32.LPARAM) win32.LRESULT {
    return impl.hitTestFrame(hwnd, wParam, lParam);
}

/// Windows only: what attachOwner stored on `hwnd`, which must be an `Owner`; null before then and once the panel is torn down.
pub fn ownerOf(comptime Owner: type, hwnd: win32.HWND) ?*Owner {
    return impl.ownerOf(Owner, hwnd);
}
