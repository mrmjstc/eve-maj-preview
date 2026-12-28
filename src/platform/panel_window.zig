//! A window redrawn into a bitmap, as every panel and menu the app draws is; a layered popup or framed window on Windows, an ARGB window on X11.
const std = @import("std");
const builtin = @import("builtin");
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

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/panel_window.zig"),
    .linux => @import("x11/panel_window.zig"),
    .macos => @import("macos/panel_window.zig"),
    else => @compileError("Unsupported OS"),
};

/// A normal window gets the OS's frame and its rounded corners; X11's is undecorated, so a panel draws its own.
pub const HAS_NATIVE_FRAME: bool = impl.HAS_NATIVE_FRAME;
/// The OS puts its own close, minimize and maximize buttons on a normal window's title bar, so the panel draws none.
pub const HAS_SYSTEM_BUTTONS: bool = impl.HAS_SYSTEM_BUTTONS;
/// Whether followAboveOverlays can keep a panel over the thumbnails and other panels; X11's window managers keep those on top.
pub const ABOVE_OVERLAYS_IS_SUPPORTED: bool = impl.ABOVE_OVERLAYS_IS_SUPPORTED;
/// Pixels to a unit, which panels measure and draw themselves in; a panel's place, like all else on the screen, is in pixels.
pub const CONTENT_SCALE: u31 = impl.CONTENT_SCALE;
/// A panel's font before its first ensure.
pub const UNMADE_FONT: text.CachedFont = .{ .scale = CONTENT_SCALE };
/// What panels make their windows with: Windows' module handle, nothing on X11.
pub const Instance = impl.Instance;

/// Must stay put once attachOwner has run, as its window's input finds it by address.
pub const PanelWindow = struct {
    impl: impl.PanelWindow,
    allocator: std.mem.Allocator,
    /// Made by ensureFont.
    regular_font: text.CachedFont = UNMADE_FONT,
    /// Made by ensureSmallFont.
    small_font: text.CachedFont = UNMADE_FONT,
    /// The frame present last showed, for isUnchanged; null before the first and while hidden.
    last_signature: ?u64 = null,
    /// Where the settings or the user last put it, which showAt doesn't change.
    home: Point,
    /// Where showAt put it; null while it's at home.
    shown_at: ?Point = null,
    /// Its home is new, or the monitors changed, and panels/panel_place.zig hasn't checked one against the other since.
    is_place_unchecked: bool = true,

    /// A borderless overlay at `rect`, its corner in pixels and its size in units; hidden until its first present.
    pub fn init(allocator: std.mem.Allocator, instance: Instance, class_name: [*:0]const u8, title: [*:0]const u8, rect: geometry.Rect, is_topmost: bool) !PanelWindow {
        return .{ .impl = try .init(instance, class_name, title, pixelRect(rect), is_topmost), .allocator = allocator, .home = rect.topLeft() };
    }

    /// A normal window on the taskbar that draws its own title bar; `client_rect` is the area the panel draws, like init's `rect`.
    pub fn initNative(allocator: std.mem.Allocator, instance: Instance, class_name: [*:0]const u8, title: [*:0]const u8, client_rect: geometry.Rect, is_topmost: bool) !PanelWindow {
        return .{ .impl = try .initNative(instance, class_name, title, pixelRect(client_rect), is_topmost), .allocator = allocator, .home = client_rect.topLeft() };
    }

    pub fn deinit(self: *PanelWindow) void {
        self.impl.deinit();
        self.regular_font.deinit(self.allocator);
        self.small_font.deinit(self.allocator);
    }

    /// Routes the window's input to `owner`'s PanelClass `handle`; call once both are where they stay.
    pub fn attachOwner(self: *const PanelWindow, owner: *anyopaque) !void {
        return self.impl.attachOwner(owner);
    }

    /// The allocator the panel was made with, for its owner to use too.
    pub fn panelAllocator(self: *const PanelWindow) std.mem.Allocator {
        return self.allocator;
    }

    /// The client area's, in units; negative before an overlay's first frame.
    pub fn clientSize(self: *const PanelWindow) Size {
        return self.impl.clientSize().scaledDown(CONTENT_SCALE);
    }

    /// For a normal window's resized event, which its owner hands back; false if the size didn't change.
    pub fn setClientSize(self: *PanelWindow, new_size: Size) bool {
        const pixels = new_size.scaledUp(CONTENT_SCALE);
        const size = self.impl.clientSize();
        if (pixels.width == size.width and pixels.height == size.height) return false;
        self.impl.setClientSize(pixels);
        return true;
    }

    /// Made by ensureFont.
    pub fn font(self: *const PanelWindow) *const text.CachedFont {
        return &self.regular_font;
    }

    /// A smaller font for headers and secondary text, made by ensureSmallFont.
    pub fn smallFont(self: *const PanelWindow) *const text.CachedFont {
        return &self.small_font;
    }

    /// Makes `font` match these settings, recreating it after a live-previewed change.
    pub fn ensureFont(self: *PanelWindow, context: []const u8, name: []const u8, size: i32, weight: fonts.Weight) !void {
        try self.regular_font.ensure(self.allocator, context, name, size, weight);
    }

    /// Like ensureFont, for smallFont.
    pub fn ensureSmallFont(self: *PanelWindow, context: []const u8, name: []const u8, size: i32, weight: fonts.Weight) !void {
        try self.small_font.ensure(self.allocator, context, name, size, weight);
    }

    /// Whether followPosition has nothing to do for `place`, so a home elsewhere is where the user left it.
    pub fn isSettledAt(self: *const PanelWindow, place: Point) bool {
        const placed = self.impl.placedAt();
        return placed.x == place.x and placed.y == place.y;
    }

    /// Moves the panel when its configured position changes.
    pub fn followPosition(self: *PanelWindow, x: i32, y: i32) void {
        const place: Point = .{ .x = x, .y = y };
        if (self.isSettledAt(place)) return;
        // Already there when the settings only saved the user's own drag.
        if (self.shown_at == null and self.home.x == x and self.home.y == y) {
            self.impl.setPlaced(place);
            return;
        }
        self.impl.followPosition(x, y);
        self.home = place;
        self.shown_at = null;
        self.is_place_unchecked = true;
    }

    /// Moves the panel under the user's drag, keeping its place in the stacking order.
    pub fn dragTo(self: *PanelWindow, x: i32, y: i32) void {
        self.impl.moveTo(x, y);
        _ = self.noteMoved(.{ .x = x, .y = y });
    }

    /// After a move or resize the OS ran itself, which dragTo doesn't see; false if the panel is still where showAt put it.
    pub fn noteMoved(self: *PanelWindow, top_left: Point) bool {
        if (self.shown_at) |shown| {
            if (shown.x == top_left.x and shown.y == top_left.y) return false;
        }
        self.home = top_left;
        self.shown_at = null;
        // Left where the user put it, even past a monitor's edge.
        self.is_place_unchecked = false;
        return true;
    }

    /// Shows the panel at `place` without changing its home, for while that's off every monitor; its home as `place` puts it back.
    pub fn showAt(self: *PanelWindow, place: Point) void {
        self.impl.moveTo(place.x, place.y);
        self.shown_at = if (place.x == self.home.x and place.y == self.home.y) null else place;
    }

    /// Puts a new window where the user had left the one it replaces, which followPosition keeps until the settings change.
    pub fn leaveAt(self: *PanelWindow, place: Point) void {
        self.impl.moveTo(place.x, place.y);
        _ = self.noteMoved(place);
    }

    /// Resizes a normal window when its configured client size changes; a maximized one waits until it's restored.
    pub fn followSize(self: *PanelWindow, width: i32, height: i32) void {
        const pixels = pixelSize(width, height);
        self.impl.followSize(pixels.width, pixels.height);
    }

    /// Only touches the window when `is_topmost` changes, so it can be called every frame.
    pub fn followTopmost(self: *PanelWindow, is_topmost: bool) void {
        self.impl.followTopmost(is_topmost);
    }

    /// Keeps one topmost panel over the thumbnails and other panels as they raise themselves; call it every frame, after followTopmost.
    pub fn followAboveOverlays(self: *PanelWindow, is_above: bool) void {
        self.impl.followAboveOverlays(is_above);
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

    /// Where the OS's buttons are on a normal window, in units; null where the panel draws its own.
    pub fn systemButtons(self: *const PanelWindow) ?geometry.Rect {
        if (!HAS_SYSTEM_BUTTONS) return null;
        const pixels = self.impl.systemButtons() orelse return null;
        return pixels.scaledDown(CONTENT_SCALE);
    }

    /// As the taskbar shows it.
    pub fn setTitle(self: *const PanelWindow, title: [:0]const u8) void {
        self.impl.setTitle(title);
    }

    /// Brings a normal window forward with the keyboard, restored if it was minimized.
    pub fn takeKeyboard(self: *const PanelWindow) !void {
        return self.impl.takeKeyboard();
    }

    /// Over the other windows, leaving the keyboard where it is; a panel kept above the overlays still covers it.
    pub fn bringForward(self: *const PanelWindow) void {
        self.impl.bringForward();
    }

    /// Whether `signature` matches the last frame shown, so there's nothing to redraw; keeps the window shown either way.
    pub fn isUnchanged(self: *PanelWindow, signature: u64) bool {
        if (self.last_signature != signature) return false;
        self.impl.show();
        return true;
    }

    /// Sizes the window and its bitmap to `width`×`height` units, and returns the bitmap cleared for drawing.
    pub fn beginFrame(self: *PanelWindow, width: i32, height: i32) !*OverlayBitmap {
        const bitmap = try self.sizeFrame(width, height);
        bitmap.clear();
        return bitmap;
    }

    /// Like beginFrame, filled with `argb` rather than cleared, for a panel whose background covers it all anyway.
    pub fn beginFrameFilled(self: *PanelWindow, width: i32, height: i32, argb: u32) !*OverlayBitmap {
        const bitmap = try self.sizeFrame(width, height);
        bitmap.fill(argb);
        return bitmap;
    }

    fn sizeFrame(self: *PanelWindow, width: i32, height: i32) !*OverlayBitmap {
        const pixels = pixelSize(width, height);
        const bitmap = try self.impl.sizeFrame(pixels.width, pixels.height);
        bitmap.scale = CONTENT_SCALE;
        return bitmap;
    }

    /// Shows the frame drawn since beginFrame; `signature` identifies it for isUnchanged.
    pub fn present(self: *PanelWindow, opacity: u8, signature: u64) void {
        self.last_signature = signature;
        self.impl.present(opacity);
    }

    /// For a normal window's paint event.
    pub fn paint(self: *const PanelWindow) void {
        self.impl.paint();
    }

    /// Frees the frame's bitmap, so the panel shows again only once it's redrawn.
    pub fn hide(self: *PanelWindow) void {
        self.impl.hide();
        self.last_signature = null;
    }

    /// On the screen, in pixels; null, logged, if the window's position can't be read.
    pub fn bounds(self: *const PanelWindow) ?geometry.Rect {
        return self.impl.bounds();
    }

    /// Null, logged, if the window's position can't be read.
    pub fn topLeft(self: *const PanelWindow) ?Point {
        const rect = self.bounds() orelse return null;
        return rect.topLeft();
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

    /// `screen` in the window's client area, in units.
    pub fn clientPoint(self: *const PanelWindow, screen: Point) Point {
        return self.impl.clientPoint(screen).scaledDown(CONTENT_SCALE);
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

    /// Restarts the timer if it's running; each firing arrives as a timer event with `id`, until stopTimer or deinit.
    pub fn startTimer(self: *const PanelWindow, id: usize, interval_ms: u32) !void {
        return self.impl.startTimer(id, interval_ms);
    }

    pub fn stopTimer(self: *const PanelWindow, id: usize) void {
        self.impl.stopTimer(id);
    }

    /// The client area a normal window keeps to while the user resizes it.
    pub fn setMinimumSize(self: *PanelWindow, width: i32, height: i32) void {
        const pixels = pixelSize(width, height);
        self.impl.setMinimumSize(pixels.width, pixels.height);
    }

    /// setMinimumSize's size with Windows' frame around it, for WM_GETMINMAXINFO; null without a native frame.
    pub fn minimumOuterSize(self: *const PanelWindow) ?Size {
        return self.impl.minimumOuterSize();
    }

    /// Of the screen the window is on; null on X11, or if it can't be read, which the Windows backend logs.
    pub fn refreshHz(self: *const PanelWindow) ?u32 {
        return self.impl.refreshHz();
    }
};

/// Hands its panels' input, its points and sizes in units, to `handle` on their attached owners; `register(instance)` once, before the first panel.
pub fn PanelClass(comptime Owner: type, comptime class_name: [*:0]const u8, comptime handle: fn (*Owner, WindowEvent) bool) type {
    const Scaled = struct {
        fn handleScaled(owner: *Owner, event: WindowEvent) bool {
            return handle(owner, event.scaledDown(CONTENT_SCALE));
        }
    };
    return impl.PanelClass(Owner, class_name, Scaled.handleScaled);
}

/// How far right of a normal window's corner at `top_left` its client area starts, for an overlay taking that area's place; 0 on X11 and macOS.
pub fn frameInset(top_left: Point) i32 {
    return impl.frameInset(top_left);
}

/// The shown panels' rects, but `except`'s, for snapping to them; as many as `buffer` holds.
pub fn shownBounds(except: OwnWindow, buffer: []geometry.Rect) []geometry.Rect {
    return impl.shownBounds(except, buffer);
}

fn pixelSize(width: i32, height: i32) Size {
    const units: Size = .{ .width = width, .height = height };
    return units.scaledUp(CONTENT_SCALE);
}

fn pixelRect(rect: geometry.Rect) geometry.Rect {
    const pixels = rect.size().scaledUp(CONTENT_SCALE);
    return .fromSized(.{ .left = rect.left, .top = rect.top, .width = pixels.width, .height = pixels.height });
}
