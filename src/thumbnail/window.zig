//! The two windows that show one client: its live preview or a blank fill, and the layered text and border overlay over it.
const std = @import("std");
const input_state = @import("../platform/input_state.zig");
const live_preview_mod = @import("../platform/live_preview.zig");
const thumbnail_windows = @import("../platform/thumbnail_windows.zig");
const window_id = @import("../platform/window_id.zig");
const geometry = @import("../util/geometry.zig");
const config_mod = @import("../config.zig");
const state = @import("state.zig");
const overlay = @import("overlay.zig");
const stack = @import("../notifications/stack.zig");
const scout = @import("../clients/scout.zig");
const auto_colors_mod = @import("../clients/auto_colors.zig");
const log = @import("../log.zig");

const LivePreview = live_preview_mod.LivePreview;
const Size = geometry.Size;
const ThumbnailState = config_mod.ThumbnailState;
const slog = log.Scoped("thumbnail");

/// The owned strings the render cache borrows, so only replaceText may swap them.
pub const OwnedText = enum { character_name, system_name, group_badge_label };

/// Whether ThumbnailSet is waiting to show or hide a thumbnail together with others, which costs far less than one at a time.
pub const ShowHold = union(enum) {
    none,
    held,
    /// What show was last asked for while held.
    asked: bool,
};

pub const ThumbnailWindow = struct {
    windows: thumbnail_windows.Pair,
    /// Null while the thumbnail is blank, or its preview waits to start again; only applyLivePreview and dropLivePreview set it.
    live_preview: ?LivePreview = null,
    /// The roster client it shows.
    source_window: window_id.WindowId,
    /// Owned; freed by freeStrings, or by replaceText on a rename.
    character_name: []const u8,
    /// Owned; the roster client's system as last drawn, which ThumbnailSet replaces when it differs.
    system_name: []const u8,
    /// The roster client's revision when ThumbnailSet last took up its changes.
    seen_revision: u32 = 0,
    needs_render: bool = false,
    /// Only ThumbnailSet starts and ends it.
    show_hold: ShowHold = .none,
    /// Set by drag/thumbnail.zig for as long as either of its windows is dragged.
    is_dragged: bool = false,
    /// Only ThumbnailSet.setHovered writes it.
    is_hovered: bool = false,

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

    /// `allocator`: the one its strings and render cache were made with.
    pub fn deinit(self: *ThumbnailWindow, allocator: std.mem.Allocator) void {
        self.render_cache.deinit(allocator);
        // The live preview goes before the window it draws into.
        if (self.live_preview) |*preview| preview.deinit();
        self.windows.deinit();
        self.freeStrings(allocator);
    }

    /// Part of deinit, on its own for a thumbnail whose creation fails partway.
    pub fn freeStrings(self: *const ThumbnailWindow, allocator: std.mem.Allocator) void {
        allocator.free(self.character_name);
        allocator.free(self.system_name);
        allocator.free(self.cached_group_badge_label);
    }

    /// Covers every config-derived cached_* field but the group badge label.
    pub fn refreshConfigCache(self: *ThumbnailWindow, config: *const config_mod.Config, auto_colors: *auto_colors_mod.Store) void {
        const colors = config.thumbnailColors();
        self.cached_system_color = auto_colors.systemNameColor(config, colors, self.system_name);
        const is_logged_in = !scout.isGenericCharacterName(self.character_name);
        self.cached_character_color = if (is_logged_in) auto_colors.characterNameColor(config, colors, self.character_name) else null;
        self.cached_display_name = config.displayName(self.character_name);
        self.cached_border_colors = if (is_logged_in) auto_colors.characterBorderColors(config, colors, self.character_name) else null;
        self.cached_is_thumbnail_hidden = config.isThumbnailHidden(self.character_name);
        self.cached_thumbnail_size = config.characterSize(self.character_name);
        self.cached_opacity = config.characterOpacity(self.character_name);
        self.cached_shows_live_preview = config.showsLivePreview(self.character_name);
        const own_border = if (self.cached_border_colors) |border_colors| border_colors.active_border_color else null;
        const blank_color = config.blankThumbnailColor(self.character_name, own_border orelse config.focusedBorderColor());
        const has_blank_color_changed = blank_color != self.cached_blank_color;
        self.cached_blank_color = blank_color;
        // Painted only when the window is, so a login, which takes up the character's own colour, would keep the old fill.
        if (has_blank_color_changed and self.live_preview == null) self.windows.repaint(self.cached_blank_color);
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
    pub fn containsPoint(self: *const ThumbnailWindow, screen: geometry.Point) bool {
        if (!self.windows.isShown()) return false;
        const rect = self.windows.screenRect() orelse return false;
        return rect.containsPoint(screen);
    }

    pub fn isUnderCursor(self: *const ThumbnailWindow) bool {
        const cursor = input_state.cursorPosition() orelse return false;
        return self.containsPoint(cursor);
    }

    /// Only noted while show_hold is set, for ThumbnailSet to apply.
    pub fn show(self: *ThumbnailWindow, is_shown: bool) void {
        if (self.show_hold == .none) return self.windows.show(is_shown);
        self.show_hold = .{ .asked = is_shown };
    }

    /// Whether its last render meant it to be on screen.
    pub fn isRenderedShown(self: *const ThumbnailWindow) bool {
        const settings = self.render_cache.settings orelse return false;
        return settings.shows_thumbnail;
    }

    pub fn moveTo(self: *ThumbnailWindow, x: i32, y: i32, size: ?Size) void {
        self.windows.moveTo(x, y, size);
    }

    /// Updates the live preview's rect at once, since the batch won't; false once the batch has failed.
    pub fn deferPlace(self: *ThumbnailWindow, batch: *thumbnail_windows.Batch, x: i32, y: i32, size: ?Size) bool {
        if (!batch.place(&self.windows, x, y, size)) return false;
        if (size) |s| self.resizeLivePreview(s);
        return true;
    }

    /// The overlay follows on its next render.
    pub fn resize(self: *ThumbnailWindow, size: Size) void {
        self.windows.resize(size);
        self.resizeLivePreview(size);
    }

    /// Starts or stops the live preview to match cached_shows_live_preview.
    pub fn applyLivePreview(self: *ThumbnailWindow) !void {
        if (!self.cached_shows_live_preview) return self.dropLivePreview();
        if (self.live_preview != null) return;

        const size = self.windows.clientSize() orelse return error.GetClientRectFailed;
        self.live_preview = try .init(self.windows.picture(), self.source_window, size);
        // Black from the next repaint, not now, so the fill shows until the preview's first frame.
        self.windows.setBackground(0);
    }

    pub fn dropLivePreview(self: *ThumbnailWindow) void {
        const preview = if (self.live_preview) |*running| running else return;
        // Under the preview first, so black never shows between it going and the fill being painted.
        self.windows.repaint(self.cached_blank_color);
        preview.deinit();
        self.live_preview = null;
    }

    /// Whether the live preview should run but an earlier start failed.
    pub fn isMissingLivePreview(self: *const ThumbnailWindow) bool {
        return self.cached_shows_live_preview and self.live_preview == null;
    }

    /// Whether the live preview runs but no longer shows the client; asks the OS.
    pub fn hasLostLivePreview(self: *const ThumbnailWindow) bool {
        const preview = self.live_preview orelse return false;
        return preview.isLost();
    }

    /// Starts the live preview afresh, for one that's missing or lost.
    pub fn repairLivePreview(self: *ThumbnailWindow) void {
        if (self.live_preview != null) {
            slog.warn("Restarting the live preview of '{s}', which no longer showed its client", .{self.character_name});
            self.dropLivePreview();
        }
        self.applyLivePreview() catch |err| {
            slog.debug("Failed to start the live preview of '{s}' again, retrying on the next forced scan: {}", .{ self.character_name, err });
            return;
        };
        slog.info("Started the live preview of '{s}' again", .{self.character_name});
    }

    fn resizeLivePreview(self: *ThumbnailWindow, size: Size) void {
        if (self.live_preview) |*preview| preview.resize(size);
    }
};
