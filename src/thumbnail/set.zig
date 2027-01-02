//! Owns the thumbnail for every tracked EVE client: keeps the set in step with Scout, shows which is focused and which are hidden, and renders them each tick.
const std = @import("std");
const input_state = @import("../platform/input_state.zig");
const clock = @import("../platform/clock.zig");
const thumbnail_windows = @import("../platform/thumbnail_windows.zig");
const window_id = @import("../platform/window_id.zig");
const live_preview = @import("../platform/live_preview.zig");
const geometry = @import("../util/geometry.zig");
const config_mod = @import("../config.zig");
const types = @import("../config/types.zig");
const scout = @import("../clients/scout.zig");
const exclusions_mod = @import("../clients/exclusions.zig");
const roster_mod = @import("../clients/roster.zig");
const auto_colors_mod = @import("../clients/auto_colors.zig");
const overlays = @import("../drag/overlays.zig");
const spaces = @import("../layout/spaces.zig");
const placement = @import("../layout/placement.zig");
const monitors = @import("../layout/monitors.zig");
const state = @import("state.zig");
const window = @import("window.zig");
const arrange = @import("arrange.zig");
const preview_pace_mod = @import("preview_pace.zig");
const renderer_mod = @import("renderer.zig");
const look = @import("look.zig");
const log = @import("../log.zig");

const LivePreview = live_preview.LivePreview;
const OwnWindow = window_id.OwnWindow;
const PreviewPace = preview_pace_mod.PreviewPace;
const Roster = roster_mod.Roster;
const slog = log.Scoped("thumbnail_set");

pub const ThumbnailWindow = window.ThumbnailWindow;

/// How many forced scans go by per check for a lost preview, which is slow; where a restart loses them all, any one shows it.
const SCANS_PER_PREVIEW_CHECK = if (live_preview.ARE_LOST_TOGETHER) 5 else 1;

/// A right-button drag in progress.
pub const DragGrab = struct {
    /// Whichever of a thumbnail's two windows was grabbed.
    grabbed: OwnWindow,
    offset_x: i32,
    offset_y: i32,
};

pub const ThumbnailSet = struct {
    allocator: std.mem.Allocator,
    /// Searched linearly: there are only ever a few dozen.
    thumbnails: std.ArrayList(ThumbnailWindow),
    /// Borrowed from `store`, which runtime changes go through, reaching the running and saved copies.
    config: *const config_mod.Config,
    /// Borrowed; outlives the thumbnail set.
    store: *config_mod.ProfileStore,
    /// Borrowed from App, which keeps it across a thumbnail set rebuild.
    exclusions: *const exclusions_mod.Exclusions,
    /// Borrowed from App, which keeps it across a thumbnail set rebuild.
    check_marks: *const exclusions_mod.Exclusions,
    renderer: renderer_mod.Renderer,
    drag_overlays: overlays.DragOverlays,
    /// Set by drag/thumbnail.zig from the press to the drop, so a rebuild drops a drag in progress.
    drag_grab: ?DragGrab = null,
    /// The roster's active window as the thumbnails last showed it; only reconcileThumbnailStates writes it.
    drawn_active: ?window_id.WindowId = null,
    /// Borrowed from App, which keeps it across a thumbnail set rebuild.
    auto_colors: *auto_colors_mod.Store,
    /// Borrowed from App, which keeps it across a thumbnail set rebuild; holds the game state the thumbnails draw.
    roster: *const Roster,
    /// Changed only by followViewMode.
    view_mode: types.ViewMode,
    /// Set-wide, so it holds with no thumbnails; each thumbnail follows it, bar those the region tool hides itself.
    visibility: state.VisibilityState = .visible,
    /// The client list's, which hides by its own settings but which the user hides and shows together with the thumbnails.
    list_visibility: state.VisibilityState = .visible,
    /// The user showed both by hand with one client running, so hide_when_one_client waits until a second has opened.
    is_one_client_forced: bool = false,
    /// The monitors the thumbnails were last placed on; only followScreens changes it after init.
    followed_screens: placement.Screens,
    /// The thumbnail repairLivePreviews last checked; only it writes it.
    probed_index: usize = 0,
    /// Forced scans since repairLivePreviews last checked a thumbnail; only it writes it.
    unchecked_scan_count: u32 = 0,
    /// Only refreshLivePreviews uses it.
    preview_pace: PreviewPace = .{},

    pub const refreshAllThumbnailConfigCaches = arrange.refreshConfigCaches;
    pub const refreshAllThumbnailVisuals = arrange.refreshVisuals;
    pub const repositionAllThumbnails = arrange.repositionAll;
    pub const resizeThumbnailIfNeeded = arrange.resizeIfNeeded;
    pub const reflowIfSpacesActive = arrange.reflowIfSpacesActive;
    pub const followScreens = arrange.followScreens;

    /// What App lends the set; each must outlive it.
    pub const Borrowed = struct {
        store: *config_mod.ProfileStore,
        exclusions: *const exclusions_mod.Exclusions,
        check_marks: *const exclusions_mod.Exclusions,
        auto_colors: *auto_colors_mod.Store,
        roster: *const Roster,
    };

    const ThumbnailStrings = struct {
        /// Owned.
        character_name: []const u8,
        /// Owned.
        system_name: []const u8,
        /// Owned.
        group_badge_label: []const u8,
    };

    /// `handler`: passed in, since input handling sits above thumbnail/.
    pub fn init(allocator: std.mem.Allocator, borrowed: Borrowed, handler: thumbnail_windows.Handler) !ThumbnailSet {
        const config = &borrowed.store.live;

        var thumbnail_set: ThumbnailSet = .{
            .allocator = allocator,
            .thumbnails = .empty,
            .auto_colors = borrowed.auto_colors,
            .roster = borrowed.roster,
            .drag_overlays = .init(allocator),
            .renderer = .init(allocator),
            .config = config,
            .store = borrowed.store,
            .exclusions = borrowed.exclusions,
            .check_marks = borrowed.check_marks,
            .view_mode = config.display.view_mode,
            .followed_screens = .current(),
        };
        thumbnail_set.resetVisibility();

        try thumbnail_windows.registerClasses(handler);
        return thumbnail_set;
    }

    pub fn deinit(self: *ThumbnailSet) void {
        thumbnail_windows.unregisterHandler();
        self.drag_overlays.deinit();
        self.renderer.deinit();

        for (self.thumbnails.items) |*thumbnail| thumbnail.deinit(self.allocator);
        self.thumbnails.deinit(self.allocator);
    }

    /// X11's: updates all the live previews that are due, for one compositor redraw; returns the ms until the next is due, or null if none waits.
    pub fn refreshLivePreviews(self: *ThumbnailSet, now: clock.Ticks) ?u32 {
        var soonest_ms: ?u32 = null;
        for (self.thumbnails.items) |*thumbnail| {
            const preview = if (thumbnail.live_preview) |*running| running else continue;
            const wait_ms = self.refreshIfDue(preview, thumbnail.isRenderedShown(), now) orelse continue;
            soonest_ms = @min(soonest_ms orelse wait_ms, wait_ms);
        }
        const zoomed = if (self.renderer.hover_zoom.live_preview) |*running| running else return soonest_ms;
        const wait_ms = self.refreshIfDue(zoomed, true, now) orelse return soonest_ms;
        return @min(soonest_ms orelse wait_ms, wait_ms);
    }

    /// X11's: hands the event to the live previews, then to the pairs' Handler.
    pub fn handleNativeEvent(self: *ThumbnailSet, event: thumbnail_windows.NativeEvent) void {
        for (self.thumbnails.items) |*thumbnail| {
            if (thumbnail.live_preview) |*preview| preview.handleNativeEvent(event);
        }
        self.renderer.hover_zoom.handleNativeEvent(event);
        thumbnail_windows.handleNativeEvent(event);
    }

    /// Draws a thumbnail's or the hover zoom's overlay again, after X11 lost it.
    pub fn redrawExposed(self: *ThumbnailSet, own: OwnWindow) void {
        const thumbnail = self.thumbnailByWindow(own) orelse return self.redrawExposedZoom(own);
        // The picture's live preview redraws itself.
        if (own == thumbnail.windows.picture()) return;
        thumbnail.render_cache.invalidate();
        self.renderThumbnailLogged(thumbnail, "exposed");
    }

    /// For the once-a-second forced scan: starts the missing previews, and every lost one once the thumbnail whose turn it is has lost its own.
    pub fn repairLivePreviews(self: *ThumbnailSet) void {
        const thumbnails = self.thumbnails.items;
        for (thumbnails) |*thumbnail| {
            if (thumbnail.isMissingLivePreview()) thumbnail.repairLivePreview();
        }

        self.unchecked_scan_count += 1;
        if (thumbnails.len == 0 or self.unchecked_scan_count < SCANS_PER_PREVIEW_CHECK) return;
        self.unchecked_scan_count = 0;
        self.probed_index = (self.probed_index + 1) % thumbnails.len;
        if (!thumbnails[self.probed_index].hasLostLivePreview()) return;
        for (thumbnails) |*thumbnail| {
            if (thumbnail.hasLostLivePreview()) thumbnail.repairLivePreview();
        }
    }

    /// Redraws `thumbnail` alone, and only when its hover changes.
    pub fn setHovered(self: *ThumbnailSet, thumbnail: *ThumbnailWindow, is_hovered: bool) void {
        if (thumbnail.is_hovered == is_hovered) return;
        thumbnail.is_hovered = is_hovered;
        self.renderThumbnailLogged(thumbnail, "hover");
    }

    /// Clears hovers the cursor has left and hides the zoom; also per tick, as a hidden or moved thumbnail sends no pointer leave.
    pub fn checkHover(self: *ThumbnailSet) void {
        // The zoom first, so clearing the hover doesn't redraw a zoom about to hide.
        self.renderer.hover_zoom.check(self.config, self.thumbnails.items);
        for (self.thumbnails.items) |*thumbnail| {
            if (thumbnail.is_hovered and !thumbnail.isUnderCursor()) self.setHovered(thumbnail, false);
        }
    }

    pub fn isHoverZoomShown(self: *const ThumbnailSet) bool {
        return self.renderer.hover_zoom.source_window != null;
    }

    pub fn showHoverZoom(self: *ThumbnailSet, thumbnail: *const ThumbnailWindow) void {
        self.renderer.hover_zoom.show(self.allocator, &self.renderer.tools, thumbnail, self.config);
    }

    pub fn hideHoverZoom(self: *ThumbnailSet) void {
        self.renderer.hover_zoom.hide();
    }

    /// Goes last in a batch that raises thumbnails, so none is ever composited above the zoom.
    pub fn deferRaiseHoverZoom(self: *const ThumbnailSet, batch: *thumbnail_windows.Batch) bool {
        return self.renderer.hover_zoom.deferRaise(batch);
    }

    /// Once, when a drag starts; `dragging` is either window of the dragged thumbnail.
    pub fn showDragOverlays(self: *ThumbnailSet, dragging: OwnWindow) void {
        const dragged_character = if (self.thumbnailByWindow(dragging)) |thumbnail| thumbnail.character_name else null;
        self.drag_overlays.show(&self.renderer.tools.font_cache, self.config, dragging, dragged_character);
    }

    pub fn hideDragOverlays(self: *ThumbnailSet) void {
        self.drag_overlays.hide();
    }

    /// Cached for the drag by showDragOverlays; null when the ghost outlines aren't shown.
    pub fn dragGhostGroups(self: *const ThumbnailSet) ?[]const overlays.GhostGroup {
        return self.drag_overlays.ghostGroups();
    }

    pub fn renderThumbnail(self: *ThumbnailSet, thumbnail: *ThumbnailWindow) !void {
        const marks: look.Marks = .{
            .is_excluded_from_cycle = self.exclusions.contains(thumbnail.character_name),
            .is_checked = self.check_marks.contains(thumbnail.character_name),
        };
        try self.renderer.render(self.config, thumbnail, self.roster.readingsOf(thumbnail.source_window), marks, self.roster.active);
    }

    /// Logs a failure, with `context` in the message, instead of propagating it.
    pub fn renderThumbnailLogged(self: *ThumbnailSet, thumbnail: *ThumbnailWindow, context: []const u8) void {
        self.renderThumbnail(thumbnail) catch |err| {
            slog.err("Failed to render thumbnail for '{s}' ({s}): {}", .{ thumbnail.character_name, context, err });
        };
    }

    pub fn hasThumbnail(self: *const ThumbnailSet, source: window_id.WindowId) bool {
        return self.indexOfSource(source) != null;
    }

    /// Our own windows only; a source window closing is Scout's to report.
    pub fn removeDestroyedOverlay(self: *ThumbnailSet, destroyed: OwnWindow) void {
        const index = self.indexOfWindow(destroyed) orelse return;
        slog.info("Window closed (event), removing thumbnail for {s}", .{self.thumbnails.items[index].character_name});
        self.removeThumbnailAt(index);
    }

    /// Don't keep the pointer across anything that adds or removes thumbnails.
    pub fn thumbnailBySource(self: *ThumbnailSet, source: window_id.WindowId) ?*ThumbnailWindow {
        return &self.thumbnails.items[self.indexOfSource(source) orelse return null];
    }

    /// By either of its own windows; don't keep the pointer across anything that adds or removes thumbnails.
    pub fn thumbnailByWindow(self: *ThumbnailSet, own: OwnWindow) ?*ThumbnailWindow {
        return &self.thumbnails.items[self.indexOfWindow(own) orelse return null];
    }

    /// Polled on demand, since a hotkey press carries no window of its own; where thumbnails overlap, the first in the set wins.
    pub fn thumbnailUnderCursor(self: *const ThumbnailSet) ?*ThumbnailWindow {
        const cursor = input_state.cursorPosition() orelse {
            slog.warn("Failed to get the cursor position to find the thumbnail under it", .{});
            return null;
        };
        for (self.thumbnails.items) |*thumbnail| {
            if (thumbnail.containsPoint(cursor)) return thumbnail;
        }
        return null;
    }

    /// After the character's group membership changed.
    pub fn refreshGroupBadge(self: *const ThumbnailSet, thumbnail: *ThumbnailWindow) void {
        const new_label = look.groupBadgeLabel(self.allocator, self.config, thumbnail.character_name) catch |err| {
            slog.err("Failed to build group badge label for '{s}': {}", .{ thumbnail.character_name, err });
            return;
        };
        thumbnail.replaceText(self.allocator, .group_badge_label, new_label);
    }

    pub fn isListShown(self: *const ThumbnailSet) bool {
        return self.list_visibility.isVisible();
    }

    /// Whether the thumbnails or the client list, whichever the view mode has, are shown.
    pub fn isAnyShown(self: *const ThumbnailSet) bool {
        return (self.view_mode.showsThumbnails() and self.visibility.isVisible()) or (self.view_mode.showsClientList() and self.isListShown());
    }

    /// As a new set starts: shown, unless the auto-hide hides it; what the user hid or showed by hand is forgotten.
    pub fn resetVisibility(self: *ThumbnailSet) void {
        const is_eve_focused = self.isEveWindowForeground();
        self.is_one_client_forced = false;
        self.visibility = state.VisibilityState.visible.afterAutoHide(self.autoHide(&self.config.thumbnail, is_eve_focused));
        self.list_visibility = .visible;
        self.applyListAutoVisibility(is_eve_focused);
        for (self.thumbnails.items) |*thumbnail| thumbnail.setVisibility(self.visibility);
    }

    /// Hides the thumbnails and the client list, or shows both once neither is shown; hiding by hand persists through focus changes.
    pub fn toggleVisibility(self: *ThumbnailSet) void {
        self.is_one_client_forced = !self.isAnyShown();
        self.visibility = if (self.is_one_client_forced) .visible else .hidden_manual;
        self.list_visibility = self.visibility;
        slog.info("Toggling the visibility of the thumbnails and client list: {}", .{self.visibility});

        for (self.thumbnails.items) |*thumbnail| {
            thumbnail.setVisibility(self.visibility);
            self.renderHeld(thumbnail, "visibility toggle");
        }
        self.applyHeldShows();
    }

    /// The thumbnails' hide timer fired, so no EVE window has had focus for their hide_debounce_ms.
    pub fn autoHideAfterFocusLoss(self: *ThumbnailSet) void {
        slog.debug("Hide debounce timer fired", .{});

        // Checked again, since the setting or focus may have changed while the timer ran.
        const is_eve_focused = self.isEveWindowForeground();
        self.visibility = self.visibility.afterAutoHide(self.autoHide(&self.config.thumbnail, is_eve_focused));
        for (self.thumbnails.items) |*thumbnail| {
            if (self.applyAutoVisibility(thumbnail, is_eve_focused)) self.renderHeld(thumbnail, "auto-hide");
        }
        self.applyHeldShows();
    }

    /// The list takes it up on its next render.
    pub fn applyListAutoVisibility(self: *ThumbnailSet, is_eve_focused: bool) void {
        self.list_visibility = self.list_visibility.afterAutoHide(self.autoHide(&self.config.list_view, is_eve_focused));
    }

    /// Returns whether it changed.
    pub fn applyAutoVisibility(self: *const ThumbnailSet, thumbnail: *ThumbnailWindow, is_eve_focused: bool) bool {
        const target = thumbnail.visibility_state.afterAutoHide(self.autoHide(&self.config.thumbnail, is_eve_focused));
        if (thumbnail.visibility_state == target) return false;
        thumbnail.setVisibility(target);
        return true;
    }

    /// Records the ones it hid in `hidden`, so showThumbnails restores only those.
    pub fn hideVisibleThumbnails(self: *ThumbnailSet, allocator: std.mem.Allocator, hidden: *std.ArrayList(OwnWindow)) void {
        for (self.thumbnails.items) |*thumbnail| {
            if (!thumbnail.isVisible()) continue;
            thumbnail.setVisibility(.hidden_manual);
            hidden.append(allocator, thumbnail.windows.picture()) catch |err| {
                slog.err("Failed to remember a hidden thumbnail to show again: {}", .{err});
            };
            self.renderHeld(thumbnail, "hide");
        }
        self.applyHeldShows();
    }

    pub fn showThumbnails(self: *ThumbnailSet, hidden: []const OwnWindow) void {
        for (hidden) |own| {
            const thumbnail = self.thumbnailByWindow(own) orelse continue;
            thumbnail.setVisibility(.visible);
            self.renderHeld(thumbnail, "show");
        }
        self.applyHeldShows();
    }

    /// Takes up the roster's active window and client count: redraws the thumbnails focus left and reached, and auto-hides or shows them and the client list.
    pub fn reconcileThumbnailStates(self: *ThumbnailSet) void {
        const old_active = self.drawn_active;
        const active = self.roster.active;
        self.drawn_active = active;
        const active_changed = old_active != active;
        const is_eve_focused = if (active) |focused| self.roster.contains(focused) else false;
        if (self.roster.hasSeveralClients()) self.is_one_client_forced = false;
        const thumbnail_hide = self.autoHide(&self.config.thumbnail, is_eve_focused);
        self.visibility = self.visibility.afterTick(thumbnail_hide);
        self.list_visibility = self.list_visibility.afterTick(self.autoHide(&self.config.list_view, is_eve_focused));

        for (self.thumbnails.items) |*thumbnail| {
            const target = thumbnail.visibility_state.afterTick(thumbnail_hide);
            if (thumbnail.visibility_state != target) {
                thumbnail.setVisibility(target);
                thumbnail.needs_render = true;
            }

            if (active_changed and (thumbnail.source_window == old_active or thumbnail.source_window == active)) {
                thumbnail.needs_render = true;
            }
        }
    }

    pub fn isEveWindowForeground(self: *const ThumbnailSet) bool {
        const foreground = window_id.WindowId.foreground() orelse return false;
        return self.roster.contains(foreground);
    }

    /// Takes up the roster's changes first; past `max_immediate`, the rest stay dirty for the next tick.
    pub fn renderDirtyThumbnails(self: *ThumbnailSet, max_immediate: ?usize) void {
        self.followRoster();
        var rendered_count: usize = 0;
        for (self.thumbnails.items) |*thumbnail| {
            if (!thumbnail.needs_render) continue;

            if (max_immediate) |cap| {
                if (rendered_count >= cap) continue;
            }

            self.renderHeld(thumbnail, "dirty thumbnail");
            thumbnail.needs_render = false;
            rendered_count += 1;
        }
        if (rendered_count > 0) self.applyHeldShows();
    }

    /// The client whose thumbnail is being dragged; only one is at a time.
    pub fn draggedSource(self: *const ThumbnailSet) ?window_id.WindowId {
        for (self.thumbnails.items) |*thumbnail| {
            if (thumbnail.is_dragged) return thumbnail.source_window;
        }
        return null;
    }

    /// A hash of every thumbnail's window rect, which changes whenever one moves, resizes, appears or goes.
    pub fn placementHash(self: *const ThumbnailSet) u64 {
        var hasher: std.hash.Wyhash = .init(0);
        for (self.thumbnails.items) |*thumbnail| {
            // A failed read hashes as an empty rect, which only costs the dialog a redraw.
            const rect: geometry.Rect = thumbnail.windows.screenRect() orelse .{ .left = 0, .top = 0, .right = 0, .bottom = 0 };
            hasher.update(std.mem.asBytes(&thumbnail.windows.pictureId()));
            hasher.update(std.mem.asBytes(&rect));
        }
        return hasher.final();
    }

    /// Applies `view_mode` in place: a mode without thumbnails drops them all, and populate brings them back for a mode with them.
    pub fn followViewMode(self: *ThumbnailSet, view_mode: types.ViewMode) void {
        if (self.view_mode == view_mode) return;
        self.view_mode = view_mode;
        slog.info("Switched to view mode {s}", .{@tagName(view_mode)});
        if (view_mode.showsThumbnails()) return;
        for (self.thumbnails.items) |*thumbnail| thumbnail.deinit(self.allocator);
        self.thumbnails.clearRetainingCapacity();
    }

    /// Reflows once at the end, since createThumbnail sizes each against the count so far.
    pub fn populate(self: *ThumbnailSet, eve_windows: []const scout.EveWindow) void {
        if (!self.addMissingThumbnails(eve_windows)) return;
        if (arrange.hasCountDependentLayout(self)) self.repositionAllThumbnails();
        self.applyHeldShows();
    }

    pub fn update(self: *ThumbnailSet, eve_windows: []const scout.EveWindow, closed_windows: []const scout.ClosedWindow, name_changes: []const scout.NameChange) void {
        var needs_reflow = self.cleanupClosedThumbnails(closed_windows);
        self.updateThumbnailStates();
        needs_reflow = self.applyNameChanges(name_changes) or needs_reflow;

        const created_new = self.addMissingThumbnails(eve_windows);
        needs_reflow = (created_new and arrange.hasCountDependentLayout(self)) or needs_reflow;

        // One reflow for all three triggers above.
        if (needs_reflow) self.repositionAllThumbnails();

        self.renderDirtyThumbnails(null);
        // A new one is held until it's placed and drawn.
        if (created_new) self.applyHeldShows();
    }

    pub fn saveThumbnailPosition(self: *ThumbnailSet, own: OwnWindow) void {
        const thumbnail = self.thumbnailByWindow(own) orelse return;
        const entry = positionOf(thumbnail) orelse return;
        self.store.setCharacterPositions(&.{entry});
    }

    /// After a group drag: every thumbnail's position, in one profile write.
    pub fn saveAllThumbnailPositions(self: *const ThumbnailSet) void {
        var entries: std.ArrayList(config_mod.ProfileStore.CharacterPosition) = .empty;
        defer entries.deinit(self.allocator);
        for (self.thumbnails.items) |*thumbnail| {
            const entry = positionOf(thumbnail) orelse continue;
            entries.append(self.allocator, entry) catch |err| {
                slog.err("Failed to collect thumbnail positions to save: {}", .{err});
                return;
            };
        }
        self.store.setCharacterPositions(entries.items);
    }

    /// Returns the ms until a stale `preview` is due, or null once it's up to date.
    fn refreshIfDue(self: *ThumbnailSet, preview: *LivePreview, is_shown: bool, now: clock.Ticks) ?u32 {
        if (!preview.isStale()) return null;
        const wait_ms = self.preview_pace.msUntilDue(if (is_shown) self.config.thumbnail.preview_frame_rate else null, now);
        if (wait_ms > 0) return wait_ms;
        preview.refresh();
        self.preview_pace.noteRead(is_shown, now);
        return null;
    }

    fn redrawExposedZoom(self: *ThumbnailSet, own: OwnWindow) void {
        const zoom = &self.renderer.hover_zoom;
        if (!zoom.ownsOverlay(own)) return;
        const thumbnail = self.thumbnailBySource(zoom.source_window orelse return) orelse return;
        const settings = thumbnail.render_cache.settings orelse return;
        zoom.renderOverlay(&self.renderer.tools, thumbnail, settings, self.config);
    }

    /// Returns whether a reflow is needed to refill the spaces.
    fn cleanupClosedThumbnails(self: *ThumbnailSet, closed_windows: []const scout.ClosedWindow) bool {
        // By source window, not name: multiple windows can share a name (e.g. "EVE").
        var removed_any = false;
        for (closed_windows) |closed| {
            const index = self.indexOfSource(closed.window) orelse continue;
            slog.info("Cleaning up closed thumbnail for {s}", .{self.thumbnails.items[index].character_name});
            self.removeThumbnailAt(index);
            removed_any = true;
        }
        return removed_any and spaces.anyActive(self.config);
    }

    /// Reconciles focus and the client count, then marks thumbnails dirty whose session timer moved on.
    fn updateThumbnailStates(self: *ThumbnailSet) void {
        self.reconcileThumbnailStates();

        const now: clock.Ticks = .now();
        for (self.thumbnails.items) |*thumbnail| {
            if (thumbnail.is_dragged) continue;

            if (thumbnail.render_cache.settings) |cached| {
                const session_minutes = self.roster.readingsOf(thumbnail.source_window).sessionMinutes(now);
                if (cached.shows_session_timer and cached.session_minutes != (session_minutes orelse 0)) thumbnail.needs_render = true;
            }
        }
    }

    /// `settings`: the section with hide_when_no_eve_focus and hide_when_one_client.
    fn autoHide(self: *const ThumbnailSet, settings: anytype, is_eve_focused: bool) state.AutoHide {
        return .{
            .hides_without_focus = settings.hide_when_no_eve_focus,
            .is_eve_focused = is_eve_focused,
            .hides_with_one_client = settings.hide_when_one_client and !self.is_one_client_forced,
            .has_several_clients = self.roster.hasSeveralClients(),
        };
    }

    /// Logins, logouts and renames; returns whether the layout needs a reflow.
    fn applyNameChanges(self: *ThumbnailSet, name_changes: []const scout.NameChange) bool {
        var has_login_change = false;
        for (name_changes) |change| {
            const thumbnail = self.thumbnailBySource(change.window) orelse continue;

            const was_generic = scout.isGenericCharacterName(change.old_name);
            const is_now_generic = scout.isGenericCharacterName(change.new_name);
            // Either direction can move a thumbnail to another space, or change its rank in one.
            if (was_generic != is_now_generic) has_login_change = true;

            self.rename(thumbnail, change.new_name) catch |err| {
                slog.err("Failed to rename the thumbnail for '{s}': {}", .{ change.new_name, err });
                continue;
            };

            if (was_generic and !is_now_generic) self.onLogin(thumbnail);

            self.renderThumbnailLogged(thumbnail, "name change");
            slog.info("Updated thumbnail for {s}", .{thumbnail.character_name});
        }

        if (!spaces.anyActive(self.config)) return false;
        return has_login_change;
    }

    fn removeThumbnailAt(self: *ThumbnailSet, index: usize) void {
        var removed = self.thumbnails.orderedRemove(index);
        removed.deinit(self.allocator);
    }

    /// renderThumbnailLogged, leaving it to applyHeldShows to show or hide it; drawn at once where a hidden window can't be drawn.
    fn renderHeld(self: *ThumbnailSet, thumbnail: *ThumbnailWindow, context: []const u8) void {
        if (thumbnail_windows.DRAWS_WHILE_HIDDEN and thumbnail.show_hold == .none) thumbnail.show_hold = .held;
        self.renderThumbnailLogged(thumbnail, context);
    }

    /// Shows and hides every held thumbnail at once, so they don't pop in or out one by one.
    fn applyHeldShows(self: *ThumbnailSet) void {
        const are_changed_together = self.applyHeldShowsTogether();
        for (self.thumbnails.items) |*thumbnail| {
            const hold = thumbnail.show_hold;
            thumbnail.show_hold = .none;
            if (are_changed_together) continue;
            switch (hold) {
                .none, .held => {},
                .asked => |is_shown| thumbnail.show(is_shown),
            }
        }
    }

    /// False if the batch failed, which changes none.
    fn applyHeldShowsTogether(self: *const ThumbnailSet) bool {
        var batch: ?thumbnail_windows.Batch = null;
        var shows_any = false;
        for (self.thumbnails.items) |*thumbnail| {
            const is_shown = switch (thumbnail.show_hold) {
                .none, .held => continue,
                .asked => |is_shown| is_shown,
            };
            if (thumbnail.windows.isShownAs(is_shown)) continue;
            if (batch == null) batch = arrange.beginDefer(self) orelse return false;
            const is_queued = if (is_shown) batch.?.show(&thumbnail.windows) else batch.?.hide(&thumbnail.windows);
            if (!is_queued) return false;
            shows_any = shows_any or is_shown;
        }
        var queued = batch orelse return true;
        if (shows_any and !self.deferRaiseHoverZoom(&queued)) return false;
        queued.end();
        return true;
    }

    fn indexOfSource(self: *const ThumbnailSet, source: window_id.WindowId) ?usize {
        for (self.thumbnails.items, 0..) |*thumbnail, i| {
            if (thumbnail.source_window == source) return i;
        }
        return null;
    }

    fn indexOfWindow(self: *const ThumbnailSet, own: OwnWindow) ?usize {
        for (self.thumbnails.items, 0..) |*thumbnail, i| {
            if (thumbnail.windows.owns(own)) return i;
        }
        return null;
    }

    /// Keeps the old name if copying fails.
    fn rename(self: *const ThumbnailSet, thumbnail: *ThumbnailWindow, name: []const u8) !void {
        thumbnail.replaceText(self.allocator, .character_name, try self.allocator.dupe(u8, name));
        thumbnail.refreshConfigCache(self.config, self.auto_colors);
        self.refreshGroupBadge(thumbnail);
    }

    /// The client went from the login screen to a character: the thumbnail goes to its saved spot, while App moves the client's own window.
    fn onLogin(self: *ThumbnailSet, thumbnail: *ThumbnailWindow) void {
        const name = thumbnail.character_name;
        // A space ignores the saved spot; applyNameChanges' reflow places it instead.
        if (spaces.spaceFor(self.config, name) != null) return;
        const saved_position = self.config.characterPosition(name) orelse {
            slog.debug("No saved thumbnail position for {s}, keeping current location", .{name});
            return;
        };
        // Sized first, so the check against the monitors uses the size it will have.
        self.resizeThumbnailIfNeeded(thumbnail, null);
        var position = saved_position;
        if (thumbnail.windows.clientSize()) |size| {
            const saved: geometry.Rect = .fromSized(.{ .left = position.x, .top = position.y, .width = size.width, .height = size.height });
            if (placement.pulledOnScreen(saved, self.followed_screens.slice())) |shown| {
                slog.info("Saved position of '{s}' ({}, {}) is off every monitor, showing it at ({}, {})", .{ name, position.x, position.y, shown.x, shown.y });
                position = shown;
            }
        } else {
            slog.warn("Failed to read the size of '{s}' to check it lands on a monitor", .{name});
        }
        thumbnail.moveTo(position.x, position.y, null);
        slog.info("Moved {s} thumbnail to saved position: ({}, {})", .{ name, position.x, position.y });
    }

    /// Redraws each thumbnail whose client changed, copying its system only when it differs, since replaceText drops the measured text sizes.
    fn followRoster(self: *ThumbnailSet) void {
        for (self.thumbnails.items) |*thumbnail| {
            const client = self.roster.byWindow(thumbnail.source_window) orelse continue;
            if (client.revision == thumbnail.seen_revision) continue;
            if (!std.mem.eql(u8, thumbnail.system_name, client.system_name)) {
                const copy = self.allocator.dupe(u8, client.system_name) catch |err| {
                    slog.err("Failed to copy the system '{s}' for '{s}': {}", .{ client.system_name, thumbnail.character_name, err });
                    continue;
                };
                thumbnail.replaceText(self.allocator, .system_name, copy);
                thumbnail.cached_system_color = self.auto_colors.systemNameColor(self.config, self.config.thumbnailColors(), copy);
                self.shareSystemColor(thumbnail);
            }
            thumbnail.needs_render = true;
            thumbnail.seen_revision = client.revision;
        }
    }

    /// A client entering a system whose colour was evicted picks a new one, which the thumbnails already there then take up.
    fn shareSystemColor(self: *ThumbnailSet, source: *const ThumbnailWindow) void {
        for (self.thumbnails.items) |*other| {
            if (other.cached_system_color == source.cached_system_color) continue;
            if (!std.ascii.eqlIgnoreCase(other.system_name, source.system_name)) continue;
            other.cached_system_color = source.cached_system_color;
            other.needs_render = true;
        }
    }

    /// None for a view mode without thumbnails; returns whether any were created, logging and skipping failures.
    fn addMissingThumbnails(self: *ThumbnailSet, eve_windows: []const scout.EveWindow) bool {
        if (!self.view_mode.showsThumbnails()) return false;
        var created_new = false;

        for (eve_windows) |eve_window| {
            if (self.hasThumbnail(eve_window.window)) continue;

            const system_name = if (self.roster.byWindow(eve_window.window)) |client| client.system_name else "";
            self.createThumbnail(&eve_window, system_name) catch |err| {
                slog.err("Failed to create thumbnail for '{s}': {}", .{ eve_window.character_name, err });
                continue;
            };
            created_new = true;
        }

        return created_new;
    }

    fn dupeThumbnailStrings(self: *const ThumbnailSet, character_name: []const u8, system_name: []const u8) !ThumbnailStrings {
        const allocator = self.allocator;
        const character_name_copy = try allocator.dupe(u8, character_name);
        errdefer allocator.free(character_name_copy);
        const system_name_copy = try allocator.dupe(u8, system_name);
        errdefer allocator.free(system_name_copy);
        const group_badge_label_copy = try look.groupBadgeLabel(allocator, self.config, character_name);
        errdefer allocator.free(group_badge_label_copy);

        return .{
            .character_name = character_name_copy,
            .system_name = system_name_copy,
            .group_badge_label = group_badge_label_copy,
        };
    }

    /// The caller supplies the windows and owns the result's strings.
    fn newThumbnailRecord(self: *const ThumbnailSet, eve_window: *const scout.EveWindow, initial_system_name: []const u8, windows: thumbnail_windows.Pair) !ThumbnailWindow {
        const strings = try self.dupeThumbnailStrings(eve_window.character_name, initial_system_name);
        var thumbnail: ThumbnailWindow = .{
            .windows = windows,
            .source_window = eve_window.window,
            .character_name = strings.character_name,
            .system_name = strings.system_name,
            .cached_group_badge_label = strings.group_badge_label,
            .show_hold = if (thumbnail_windows.DRAWS_WHILE_HIDDEN) .held else .none,
            .visibility_state = self.visibility.afterAutoHide(self.autoHide(&self.config.thumbnail, self.isEveWindowForeground())),
        };
        thumbnail.refreshConfigCache(self.config, self.auto_colors);
        return thumbnail;
    }

    /// Reconciles focus afterwards, since the new client's window may already be the foreground one.
    fn addThumbnail(self: *ThumbnailSet, thumbnail: ThumbnailWindow) !void {
        try self.thumbnails.append(self.allocator, thumbnail);
        self.reconcileThumbnailStates();
    }

    fn createThumbnail(self: *ThumbnailSet, eve_window: *const scout.EveWindow, initial_system_name: []const u8) !void {
        const name = eve_window.character_name;
        const monitor_placement = monitors.resolveMonitorPlacement(&self.config.display);
        const monitor_bounds = if (monitor_placement) |resolved| resolved.bounds else null;
        const scale = geometry.dpiToScale(monitors.dpiForMonitor(if (monitor_placement) |resolved| resolved.monitor else null));
        const place = try arrange.newPlace(self, name, monitor_bounds, scale);
        const position = place.position;

        var windows: thumbnail_windows.Pair = try .init(self.allocator, .{
            .title = name,
            .x = position.x,
            .y = position.y,
            .size = place.size,
            .opacity = self.config.characterOpacity(name),
            .is_click_through = self.config.interaction.click_through,
            .source = eve_window.window,
        });
        errdefer windows.deinit();
        // Its monitor's DPI may not be the one it was placed for, and Windows reports that only when a window moves.
        const size = if (place.is_space_cell) place.size else arrange.handPlacedSize(self, name, geometry.dpiToScale(windows.dpi()));
        if (!std.meta.eql(size, place.size)) windows.resize(size);

        var thumbnail = try self.newThumbnailRecord(eve_window, initial_system_name, windows);
        errdefer thumbnail.freeStrings(self.allocator);
        try thumbnail.applyLivePreview();
        errdefer thumbnail.dropLivePreview();
        // Before rendering, which can fail after filling the cache.
        errdefer thumbnail.render_cache.deinit(self.allocator);
        try self.renderThumbnail(&thumbnail);
        if (thumbnail.show_hold == .none and thumbnail.isRenderedShown()) thumbnail.windows.showOverlayAt(.fromSized(.{ .left = position.x, .top = position.y, .width = size.width, .height = size.height }));

        try self.addThumbnail(thumbnail);

        slog.info("Created thumbnail for {s}", .{name});
    }

    fn positionOf(thumbnail: *const ThumbnailWindow) ?config_mod.ProfileStore.CharacterPosition {
        const rect = thumbnail.windows.screenRect() orelse {
            slog.warn("Failed to get the position of '{s}' to save it", .{thumbnail.character_name});
            return null;
        };
        return .{ .name = thumbnail.character_name, .position = rect.topLeft() };
    }
};
