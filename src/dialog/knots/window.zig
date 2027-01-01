//! The open configuration window: what its frames keep between them, built as it opens and freed as it closes; main thread only.
const std = @import("std");
const host_mod = @import("host.zig");
const session_mod = @import("session.zig");
const widgets_mod = @import("widgets.zig");
const bind_mod = @import("bind.zig");
const search_mod = @import("search.zig");
const find_box_mod = @import("find_box.zig");
const status_mod = @import("status.zig");
const hotkey_mod = @import("hotkey.zig");
const suggest_mod = @import("suggest.zig");
const images_mod = @import("images.zig");
const form_mod = @import("form.zig");
const profile_menu_mod = @import("profile_menu.zig");
const profiles_mod = @import("profiles.zig");
const import_dialog_mod = @import("import_dialog.zig");
const update_notice_mod = @import("update_notice.zig");
const whats_new_mod = @import("whats_new.zig");
const setup_mod = @import("setup.zig");
const backups_mod = @import("backups.zig");
const alert_head_mod = @import("tabs/alerts/head.zig");
const characters_mod = @import("tabs/characters.zig");
const chat_alerts_mod = @import("tabs/chat_alerts.zig");
const list_parts_mod = @import("tabs/client_list/parts.zig");
const client_windows_mod = @import("tabs/client_windows.zig");
const event_alerts_mod = @import("tabs/event_alerts.zig");
const hotkeys_mod = @import("tabs/hotkeys.zig");
const app_hotkeys_mod = @import("tabs/app_hotkeys.zig");
const hotkey_groups_mod = @import("tabs/hotkey_groups.zig");
const intel_parts_mod = @import("tabs/intel/parts.zig");
const map_parts_mod = @import("tabs/map/parts.zig");
const map_preview_mod = @import("tabs/map/preview.zig");
const mining_mod = @import("tabs/mining.zig");
const notification_history_mod = @import("tabs/notification_history.zig");
const performance_mod = @import("tabs/performance.zig");
const placement_mod = @import("tabs/placement.zig");
const chips_mod = @import("tabs/thumbnails/chips.zig");
const thumbnail_parts_mod = @import("tabs/thumbnails/parts.zig");
const size = @import("tabs/thumbnails/size.zig");
const stage_mod = @import("tabs/thumbnails/stage.zig");
const window_filters_mod = @import("tabs/window_filters.zig");

const Host = host_mod.Host;

/// What the window remembers from one opening to the next, e.g. the tab it was on; Host keeps it.
pub const Kept = struct {
    form: form_mod.Kept = .{},
    alert_head: alert_head_mod.Kept = .{},
    characters: characters_mod.Kept = .{},
    chat_alerts: chat_alerts_mod.Kept = .{},
    event_alerts: event_alerts_mod.Kept = .{},
    hotkey_groups: hotkey_groups_mod.Kept = .{},
    map: map_parts_mod.Kept = .{},
    intel: intel_parts_mod.Kept = .{},
    placement: placement_mod.Kept = .{},
    chips: chips_mod.Kept = .{},
    client_list: list_parts_mod.Kept = .{},
    thumbnails: thumbnail_parts_mod.Kept = .{},
    thumbnail_size: size.Kept = .{},
};

pub const Window = struct {
    allocator: std.mem.Allocator,
    /// Borrows the app's, which outlives every window.
    host: *Host,
    /// Borrows the host's.
    session: *session_mod.Session,
    /// Borrows the host's.
    kept: *Kept,
    widgets: widgets_mod.Widgets,
    bind: bind_mod.Bind,
    search: search_mod.Search,
    find_box: find_box_mod.State = .{},
    status: status_mod.Status = .{},
    hotkey: hotkey_mod.Recorder,
    suggest: suggest_mod.Suggest = .{},
    images: images_mod.Images,
    form: form_mod.State = .{},
    profile_menu: profile_menu_mod.State = .{},
    profiles: profiles_mod.State = .{},
    import_dialog: import_dialog_mod.State,
    update_notice: update_notice_mod.State = .{},
    whats_new: whats_new_mod.State = .{},
    setup: setup_mod.State = .{},
    backups: backups_mod.State = .{},
    client_windows: client_windows_mod.State = .{},
    hotkeys: hotkeys_mod.State = .{},
    app_hotkeys: app_hotkeys_mod.State = .{},
    hotkey_groups: hotkey_groups_mod.State = .{},
    placement: placement_mod.State = .{},
    intel_preview: map_preview_mod.State = .{},
    map_preview: map_preview_mod.State = .{},
    mining: mining_mod.State = .{},
    notification_history: notification_history_mod.State = .{},
    performance: performance_mod.State = .{},
    stage: stage_mod.State = .{},
    window_filters: window_filters_mod.State = .{},

    /// Fills `self` in place, since its parts point at one another; `on_capture` is the hotkey recorder's.
    pub fn init(self: *Window, host: *Host, on_capture: *const fn () void) void {
        const allocator = host.allocator;
        self.* = .{
            .allocator = allocator,
            .host = host,
            .session = &host.session,
            .kept = &host.kept,
            .widgets = .{ .search = &self.search },
            .bind = .{ .allocator = allocator, .widgets = &self.widgets },
            .search = .init(allocator),
            .hotkey = .{ .allocator = allocator, .session = &host.session, .widgets = &self.widgets, .on_capture = on_capture },
            .images = .init(allocator),
            .import_dialog = .init(allocator),
        };
    }

    pub fn deinit(self: *Window) void {
        self.window_filters.deinit();
        self.map_preview.deinit(self.allocator);
        self.intel_preview.deinit(self.allocator);
        self.hotkey_groups.deinit(self.allocator);
        self.app_hotkeys.deinit(self.allocator);
        self.performance.deinit();
        self.client_windows.deinit();
        self.backups.deinit();
        self.whats_new.deinit();
        self.setup.deinit(self.allocator);
        self.import_dialog.deinit(self.allocator);
        self.profiles.deinit(self.allocator);
        self.profile_menu.deinit(self.allocator);
        self.images.deinit();
        self.hotkey.deinit();
        self.search.deinit();
        self.bind.deinit();
    }
};
