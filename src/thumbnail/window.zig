//! The two windows that show one client: its DWM thumbnail or a blank fill, and the layered text and border overlay over it.
const std = @import("std");
const win32 = @import("../platform/win32.zig");
const gdi_overlay = @import("../platform/gdi_overlay.zig");
const topmost = @import("../platform/topmost.zig");
const window_id = @import("../platform/window_id.zig");
const window_event = @import("../platform/window_event.zig");
const config_mod = @import("../config.zig");
const state = @import("state.zig");
const overlay = @import("overlay.zig");
const stack = @import("../notifications/stack.zig");
const scout = @import("../clients/scout.zig");
const auto_colors_mod = @import("../clients/auto_colors.zig");
const connections_mod = @import("../map/connections.zig");
const log = @import("../log.zig");

const AutoColorStore = auto_colors_mod.AutoColorStore;
const ThumbnailState = config_mod.ThumbnailState;
const slog = log.Scoped("thumbnail");

/// Shared with the hover zoom's windows.
pub const WINDOW_CLASS_NAME = "EVE_THUMBNAIL_CLASS";
pub const TEXT_WINDOW_CLASS_NAME = "EVE_TEXT_OVERLAY_CLASS";
/// The window property on both windows that holds the source client's HWND.
const SOURCE_HWND_PROP = "SOURCE_HWND";

/// The owned strings the render cache borrows, so only replaceText may swap them.
pub const OwnedText = enum { character_name, system_name, group_badge_label };

pub const ThumbnailWindow = struct {
    hwnd: win32.HWND,
    /// The layered text and border overlay.
    text_hwnd: win32.HWND,
    /// Null while the thumbnail is blank; only applyLivePreview and dropLivePreview set it.
    thumbnail_id: ?win32.HTHUMBNAIL = null,
    /// The roster client it shows.
    source_window: window_id.WindowId,
    /// Owned; ThumbnailSet frees it when it removes or renames the thumbnail.
    character_name: []const u8,
    /// Owned; the roster client's system as last drawn, which ThumbnailSet replaces when it differs.
    system_name: []const u8,
    /// The roster client's revision when ThumbnailSet last took up its changes.
    seen_revision: u32 = 0,
    /// Empty while system_name_text.show_connections is off, or system_name isn't on the gate map; only ThumbnailSet.updateConnections writes it.
    connections: connections_mod.Connections = .{},
    needs_render: bool = false,
    /// Set by drag/thumbnail.zig for as long as either of its windows is dragged.
    is_dragged: bool = false,

    render_cache: overlay.RenderCache = .{},

    /// Follows ThumbnailSet.visibility, except while the region tool hides it.
    visibility_state: state.VisibilityState = .visible,

    cached_system_color: u32 = 0,
    /// The character's own name colour, else its unique one; null for neither, or while not logged in.
    cached_character_color: ?u32 = null,
    /// Borrows from config or character_name.
    cached_display_name: []const u8 = "",
    cached_border_colors: ?config_mod.CharacterBorderColors = null,
    cached_is_thumbnail_hidden: bool = false,
    cached_thumbnail_size: ?config_mod.CharacterThumbnailSize = null,
    cached_opacity: u8 = 255,
    cached_shows_live_preview: bool = true,
    cached_blank_color: u32 = 0,
    /// Owned; the badge-enabled groups this character is in, comma-joined ("1, 3"), or "" for none.
    cached_group_badge_label: []const u8,

    /// Sole writer of the config-derived cached_* fields, all but the group badge label.
    pub fn refreshConfigCache(self: *ThumbnailWindow, config: *const config_mod.Config, auto_colors: *AutoColorStore) void {
        self.cached_system_color = systemColor(config, auto_colors, self.system_name);
        const is_logged_in = !scout.isGenericCharacterName(self.character_name);
        self.cached_character_color = if (is_logged_in) auto_colors.characterNameColor(config, self.character_name) else null;
        self.cached_display_name = config.getDisplayName(self.character_name);
        self.cached_border_colors = if (is_logged_in) auto_colors.characterBorderColors(config, self.character_name) else null;
        self.cached_is_thumbnail_hidden = config.isThumbnailHidden(self.character_name);
        self.cached_thumbnail_size = config.getCharacterSize(self.character_name);
        self.cached_opacity = config.getCharacterOpacity(self.character_name);
        self.cached_shows_live_preview = config.showsLivePreview(self.character_name);
        const own_border = if (self.cached_border_colors) |colors| colors.active_border_color else null;
        self.cached_blank_color = config.getBlankThumbnailColor(self.character_name, own_border orelse config.focusedBorderColor());
    }

    /// Takes ownership of `new_text`; drops the render cache that borrows the old string before freeing it.
    pub fn replaceText(self: *ThumbnailWindow, allocator: std.mem.Allocator, comptime text: OwnedText, new_text: []const u8) void {
        self.render_cache.settings = null;
        const slot = switch (text) {
            .character_name => blk: {
                self.render_cache.character_name.dimensions = null;
                break :blk &self.character_name;
            },
            .system_name => blk: {
                self.render_cache.system_name.dimensions = null;
                break :blk &self.system_name;
            },
            .group_badge_label => blk: {
                self.render_cache.group_badge.dimensions = null;
                break :blk &self.cached_group_badge_label;
            },
        };
        const old_text = slot.*;
        slot.* = new_text;
        allocator.free(old_text);
    }

    pub fn isFocused(self: *const ThumbnailWindow, active_source: ?window_id.WindowId) bool {
        return self.source_window == active_source;
    }

    /// Only a style-lookup key (stateVisual), never stored; `alerts` are its client's.
    pub fn effectiveRenderState(self: *const ThumbnailWindow, active_source: ?window_id.WindowId, alerts: *const stack.NotificationStack) ThumbnailState {
        return state.renderState(.{
            .is_dragged = self.is_dragged,
            .has_alert = !alerts.isEmpty(),
            .is_focused = self.isFocused(active_source),
            .is_minimized = self.source_window.isMinimized(),
        });
    }

    /// Always recorded, even while isShown keeps it up, so the hide applies once the alert or drag ends.
    pub fn setVisibility(self: *ThumbnailWindow, new_visibility: state.VisibilityState) void {
        if (self.visibility_state != new_visibility) {
            slog.debug("Visibility transition for '{s}': {} -> {}", .{ self.character_name, self.visibility_state, new_visibility });
        }
        self.visibility_state = new_visibility;
    }

    pub fn isVisible(self: *const ThumbnailWindow) bool {
        return self.visibility_state.isVisible();
    }

    /// Whether it's on screen: visible, or hidden but kept up by a revealing alert of its client's, or a drag.
    pub fn isShown(self: *const ThumbnailWindow, alerts: *const stack.NotificationStack) bool {
        return self.isVisible() or alerts.revealsThumbnail() or self.is_dragged;
    }

    /// Whether `screen`, a point on the screen, lands on the thumbnail while it's on screen.
    pub fn containsPoint(self: *const ThumbnailWindow, screen: window_event.Point) bool {
        if (!win32.isWindowVisible(self.hwnd)) return false;
        var rect: win32.RECT = undefined;
        if (!win32.toBool(win32.GetWindowRect(self.hwnd, &rect))) return false;
        return screen.x >= rect.left and screen.x < rect.right and screen.y >= rect.top and screen.y < rect.bottom;
    }

    pub fn show(self: *const ThumbnailWindow, is_shown: bool) void {
        // Never activated: becoming the foreground window would take focus from the client.
        const show_command: c_int = if (is_shown) win32.SW_SHOWNA else win32.SW_HIDE;
        // Every render calls this, and ShowWindow is a slow kernel call even when nothing changes.
        if (win32.isWindowVisible(self.hwnd) != is_shown) topmost.show(self.hwnd, show_command);
        if (win32.isWindowVisible(self.text_hwnd) != is_shown) topmost.show(self.text_hwnd, show_command);
    }

    /// Keeps the text overlay above the thumbnail.
    pub fn moveTo(self: *const ThumbnailWindow, x: i32, y: i32, size: ?Size) void {
        const width = if (size) |s| s.width else 0;
        const height = if (size) |s| s.height else 0;
        const size_flag: u32 = if (size == null) win32.SWP_NOSIZE else 0;
        _ = win32.SetWindowPos(self.hwnd, win32.HWND_NOTOPMOST, x, y, width, height, size_flag | win32.SWP_NOZORDER | win32.SWP_NOACTIVATE);
        _ = win32.SetWindowPos(self.text_hwnd, win32.HWND_TOPMOST, x, y, width, height, size_flag | win32.SWP_NOACTIVATE);
        topmost.restoreCeiling();
    }

    /// Updates the DWM thumbnail's rect at once, since DeferWindowPos won't.
    pub fn deferPlace(self: *const ThumbnailWindow, hdwp: win32.HDWP, x: i32, y: i32, size: ?Size) ?win32.HDWP {
        const width = if (size) |s| s.width else 0;
        const height = if (size) |s| s.height else 0;
        const size_flag: u32 = if (size == null) win32.SWP_NOSIZE else 0;
        const after_thumbnail = win32.DeferWindowPos(hdwp, self.hwnd, win32.HWND_NOTOPMOST, x, y, width, height, size_flag | win32.SWP_NOZORDER | win32.SWP_NOACTIVATE) orelse return null;
        const after_text = win32.DeferWindowPos(after_thumbnail, self.text_hwnd, win32.HWND_TOPMOST, x, y, width, height, size_flag | win32.SWP_NOACTIVATE) orelse return null;
        if (size) |s| self.setThumbnailRect(s);
        return after_text;
    }

    /// text_hwnd follows on its next render, through UpdateLayeredWindow.
    pub fn resize(self: *const ThumbnailWindow, size: Size) void {
        // HWND_TOP doesn't compile against the non-allowzero HWND; SWP_NOZORDER ignores it anyway.
        _ = win32.SetWindowPos(self.hwnd, win32.HWND_NOTOPMOST, 0, 0, size.width, size.height, win32.SWP_NOMOVE | win32.SWP_NOZORDER | win32.SWP_NOACTIVATE);
        self.setThumbnailRect(size);
    }

    /// Registers or drops the DWM preview to match cached_shows_live_preview, and repaints the fill under it.
    pub fn applyLivePreview(self: *ThumbnailWindow) !void {
        defer _ = win32.InvalidateRect(self.hwnd, null, win32.TRUE);
        if (!self.cached_shows_live_preview) return self.dropLivePreview();
        if (self.thumbnail_id != null) return;

        var rect: win32.RECT = undefined;
        if (!win32.toBool(win32.GetClientRect(self.hwnd, &rect))) return error.GetClientRectFailed;
        var thumbnail_id: win32.HTHUMBNAIL = undefined;
        if (win32.DwmRegisterThumbnail(self.hwnd, self.source_window.toHwnd(), &thumbnail_id) != 0) return error.DwmRegisterThumbnailFailed;
        errdefer _ = win32.DwmUnregisterThumbnail(thumbnail_id);

        const properties = thumbnailProperties(.{ .width = rect.right, .height = rect.bottom }, win32.DWM_TNP_VISIBLE | win32.DWM_TNP_RECTDESTINATION | win32.DWM_TNP_SOURCECLIENTAREAONLY);
        if (win32.DwmUpdateThumbnailProperties(thumbnail_id, &properties) != 0) return error.DwmUpdateThumbnailPropertiesFailed;
        self.thumbnail_id = thumbnail_id;
    }

    pub fn dropLivePreview(self: *ThumbnailWindow) void {
        const id = self.thumbnail_id orelse return;
        _ = win32.DwmUnregisterThumbnail(id);
        self.thumbnail_id = null;
    }

    /// For hwnd's WM_ERASEBKGND; black under a live preview, where it only shows before DWM's first frame.
    pub fn fillBackground(self: *const ThumbnailWindow, hdc: win32.HDC) void {
        const color = if (self.thumbnail_id == null) self.cached_blank_color else 0;
        var rect: win32.RECT = undefined;
        if (!win32.toBool(win32.GetClientRect(self.hwnd, &rect))) {
            slog.debug("Failed to read the size of '{s}' to fill its background", .{self.character_name});
            return;
        }
        const brush: win32.HBRUSH = @ptrCast(win32.GetStockObject(win32.DC_BRUSH) orelse {
            slog.debug("Failed to get the DC brush to fill the background of '{s}'", .{self.character_name});
            return;
        });
        _ = win32.SetDCBrushColor(hdc, gdi_overlay.toColorRef(color));
        _ = win32.FillRect(hdc, &rect, brush);
    }

    fn setThumbnailRect(self: *const ThumbnailWindow, size: Size) void {
        const id = self.thumbnail_id orelse return;
        const properties = thumbnailProperties(size, win32.DWM_TNP_RECTDESTINATION);
        _ = win32.DwmUpdateThumbnailProperties(id, &properties);
    }
};

pub const Size = struct { width: i32, height: i32 };

pub const CreateOptions = struct {
    position: config_mod.Position,
    size: Size,
    opacity: u8,
    is_click_through: bool,
};

pub const Handles = struct {
    hwnd: win32.HWND,
    text_hwnd: win32.HWND,
};

/// Passed in, since input handling sits above thumbnail/.
pub const Procs = struct {
    thumbnail: win32.WNDPROC,
    text: win32.WNDPROC,
};

/// Kept apart from the text class's, so a retry after that one failed doesn't register this twice.
var g_has_registered_thumbnail_class: bool = false;
/// Set once TEXT_WINDOW_CLASS_NAME registers.
var g_has_registered_text_class: bool = false;

/// Once per process, since window classes outlive any one ThumbnailSet.
pub fn registerClasses(instance: win32.HINSTANCE, window_procedures: Procs) !void {
    if (!g_has_registered_thumbnail_class) {
        // Black, not white COLOR_WINDOW: shows through whenever DWM has no live thumbnail frame to composite.
        const thumbnail_background_brush = win32.CreateSolidBrush(0x00000000) orelse return error.CreateBrushFailed;
        // Owned by the class once registered.
        gdi_overlay.registerWindowClass(instance, window_procedures.thumbnail, WINDOW_CLASS_NAME, thumbnail_background_brush) catch |err| {
            _ = win32.DeleteObject(thumbnail_background_brush);
            return err;
        };
        g_has_registered_thumbnail_class = true;
    }
    if (!g_has_registered_text_class) {
        // No background brush for a layered window.
        try gdi_overlay.registerWindowClass(instance, window_procedures.text, TEXT_WINDOW_CLASS_NAME, null);
        g_has_registered_text_class = true;
    }
}

/// Both windows stay hidden until the first render shows them; applyLivePreview adds the DWM preview.
pub fn create(allocator: std.mem.Allocator, instance: win32.HINSTANCE, source_hwnd: win32.HWND, character_name: []const u8, options: CreateOptions) !Handles {
    const position = options.position;
    const size = options.size;
    const window_title = try allocator.dupeSentinel(u8, character_name, 0);
    defer allocator.free(window_title);

    // Both windows, since the topmost text_hwnd is the one that gets mouse messages.
    const click_through_style: win32.DWORD = if (options.is_click_through) win32.WS_EX_TRANSPARENT else 0;

    const hwnd = win32.CreateWindowExA(
        win32.WS_EX_TOPMOST | win32.WS_EX_TOOLWINDOW | win32.WS_EX_LAYERED | win32.WS_EX_NOACTIVATE | click_through_style,
        WINDOW_CLASS_NAME,
        window_title.ptr,
        win32.WS_POPUP,
        position.x,
        position.y,
        size.width,
        size.height,
        null,
        null,
        instance,
        null,
    ) orelse return error.CreateWindowFailed;
    errdefer _ = win32.DestroyWindow(hwnd);

    if (!win32.toBool(win32.SetLayeredWindowAttributes(hwnd, 0, options.opacity, win32.LWA_ALPHA))) return error.SetLayeredWindowAttributesFailed;

    // Its own error name, since the error is the log's only clue to which window failed.
    const text_hwnd = win32.CreateWindowExA(
        win32.WS_EX_LAYERED | win32.WS_EX_TOPMOST | win32.WS_EX_TOOLWINDOW | win32.WS_EX_NOACTIVATE | click_through_style,
        TEXT_WINDOW_CLASS_NAME,
        window_title.ptr,
        win32.WS_POPUP,
        position.x,
        position.y,
        size.width,
        size.height,
        null,
        null,
        instance,
        null,
    ) orelse return error.CreateTextWindowFailed;
    errdefer _ = win32.DestroyWindow(text_hwnd);

    // Clicks resolve the source client through SOURCE_HWND; each window's userdata points at the other for drags.
    if (!win32.toBool(win32.SetPropA(hwnd, SOURCE_HWND_PROP, source_hwnd))) return error.SetPropFailed;
    if (!win32.toBool(win32.SetPropA(text_hwnd, SOURCE_HWND_PROP, source_hwnd))) return error.SetPropFailed;
    try link(hwnd, text_hwnd);
    try link(text_hwnd, hwnd);

    return .{ .hwnd = hwnd, .text_hwnd = text_hwnd };
}

/// Shows the text overlay once its first render is in place, so it never flashes up empty.
pub fn showText(handles: Handles, position: config_mod.Position, size: Size) void {
    _ = win32.SetWindowPos(handles.text_hwnd, win32.HWND_TOPMOST, position.x, position.y, size.width, size.height, win32.SWP_NOACTIVATE);
    _ = win32.ShowWindow(handles.text_hwnd, win32.SW_SHOWNA);
    topmost.restoreCeiling();
    _ = win32.UpdateWindow(handles.text_hwnd);
}

/// The client a thumbnail or its text overlay shows, from the property create sets; null for any other window.
pub fn sourceHwnd(hwnd: win32.HWND) ?win32.HWND {
    return @ptrCast(win32.GetPropA(hwnd, SOURCE_HWND_PROP) orelse return null);
}

/// Render cache GDI objects first, and the DWM thumbnail before the window it draws into.
pub fn destroy(thumbnail: *const ThumbnailWindow) void {
    thumbnail.render_cache.deinit();
    if (thumbnail.thumbnail_id) |id| _ = win32.DwmUnregisterThumbnail(id);
    destroyHandles(.{ .hwnd = thumbnail.hwnd, .text_hwnd = thumbnail.text_hwnd });
}

pub fn destroyHandles(handles: Handles) void {
    _ = win32.DestroyWindow(handles.text_hwnd);
    _ = win32.DestroyWindow(handles.hwnd);
}

/// The configured colour while `system_name` is empty, i.e. unknown.
pub fn systemColor(config: *const config_mod.Config, auto_colors: *AutoColorStore, system_name: []const u8) u32 {
    if (system_name.len == 0) return config.shownColors().system_name_color;
    return auto_colors.systemNameColor(config, system_name);
}

/// rcSource stays zeroed, meaning the whole source window.
pub fn thumbnailProperties(size: Size, flags: u32) win32.DWM_THUMBNAIL_PROPERTIES {
    return .{
        .dwFlags = flags,
        .rcDestination = .{ .left = 0, .top = 0, .right = size.width, .bottom = size.height },
        .rcSource = .{ .left = 0, .top = 0, .right = 0, .bottom = 0 },
        .opacity = 255,
        .fVisible = win32.TRUE,
        .fSourceClientAreaOnly = win32.TRUE,
    };
}

/// Stores `other` in `hwnd`'s userdata; only the last error tells a previous 0 from a failure.
fn link(hwnd: win32.HWND, other: win32.HWND) !void {
    win32.SetLastError(0);
    if (win32.SetWindowLongPtrA(hwnd, win32.GWLP_USERDATA, win32.hwndToUserData(other)) == 0 and win32.GetLastError() != 0) return error.SetWindowLongPtrFailed;
}
