//! Every setting in a profile (Config), and the one module the rest of the app imports settings types and profile helpers from.
const std = @import("std");
const wire = @import("config/wire.zig");
const key_list = @import("config/key_list.zig");
const ranges = @import("config/ranges.zig");
const files = @import("config/files.zig");
const global = @import("config/global.zig");
const characters_mod = @import("config/characters.zig");
const system_colors_mod = @import("config/system_colors.zig");
const hotkeys_mod = @import("config/hotkeys.zig");
const spaces = @import("config/spaces.zig");
const migrate = @import("config/migrate.zig");
const legacy_dpi = @import("config/legacy_dpi.zig");
const chatlog = @import("config/chatlog.zig");
const activity = @import("config/activity.zig");
const notifications_mod = @import("config/notifications.zig");
const window_filters_mod = @import("config/window_filters.zig");
const chat_alerts_mod = @import("config/chat_alerts.zig");
const thumbnail_mod = @import("config/thumbnail.zig");
const display_mod = @import("config/display.zig");
const panels = @import("config/panels.zig");
const intel_mod = @import("config/intel.zig");
const behavior = @import("config/behavior.zig");
const profiles = @import("config/profiles.zig");
const store = @import("config/store.zig");
const log = @import("log.zig");

const slog = log.Scoped("config");

pub const setEnvironMap = files.setEnvironMap;
pub const environMap = files.environMap;
pub const DEFAULT_PROFILE = files.DEFAULT_PROFILE;
pub const migrateLegacyLayout = files.migrateLegacyLayout;
pub const sweepTempFiles = files.sweepTempFiles;
pub const loadProfile = profiles.load;
pub const loadExistingProfile = profiles.loadExisting;
pub const listProfiles = profiles.list;
pub const writeDefaultProfile = profiles.writeDefault;
pub const createProfile = profiles.create;
pub const copyProfile = profiles.copy;
pub const restoreProfileBackup = profiles.restoreBackup;
pub const replaceProfileWithBackup = profiles.replaceWithBackup;
pub const readProfileAccent = profiles.readAccent;
pub const readProfileBackupAccent = profiles.readBackupAccent;
pub const deleteProfileBackup = profiles.deleteBackup;
pub const deleteProfileToBackup = profiles.deleteToBackup;
pub const renameProfile = profiles.rename;
pub const backUpProfile = profiles.backUp;
pub const checkProfileDeletable = profiles.checkDeletable;
pub const listProfileBackups = profiles.listBackups;
pub const profileBackupDir = profiles.backupDir;
pub const parseBackupName = profiles.parseBackupName;
pub const profileFileName = profiles.fileNameFor;
pub const profileDisplayName = profiles.displayName;
pub const ProfileStore = store.ProfileStore;
pub const KeyList = key_list.KeyList;
pub const parseHexColor = wire.parseHexColor;

pub const GlobalConfig = global.GlobalConfig;
pub const ProtocolLinksConfig = global.ProtocolLinksConfig;
pub const CpuPriorityConfig = global.CpuPriorityConfig;
pub const Position = characters_mod.Position;
pub const WindowSize = characters_mod.WindowSize;
pub const CharacterBorderColorsConfig = characters_mod.CharacterBorderColorsConfig;
pub const CharacterThumbnailSizeConfig = characters_mod.CharacterThumbnailSizeConfig;
pub const CharacterConfig = characters_mod.CharacterConfig;
pub const buildCharacterOrderMap = characters_mod.buildCharacterOrderMap;
pub const orderMapLessThan = characters_mod.orderMapLessThan;
pub const SystemColorConfig = system_colors_mod.SystemColorConfig;
pub const HotkeyGroupConfig = hotkeys_mod.HotkeyGroupConfig;
pub const ThumbnailSpace = spaces.ThumbnailSpace;
pub const migrateProfileJson = migrate.profile;
pub const migrateProfileChatlog = migrate.profileChatlog;
pub const ChatlogConfig = chatlog.ChatlogConfig;
pub const CombatConfig = activity.CombatConfig;
pub const MiningConfig = activity.MiningConfig;
pub const BountyConfig = activity.BountyConfig;
pub const ResourcesConfig = activity.ResourcesConfig;
pub const PingConfig = activity.PingConfig;
pub const TravelConfig = activity.TravelConfig;
pub const RateUnit = activity.RateUnit;
pub const NotificationTypeConfig = notifications_mod.NotificationTypeConfig;
pub const NotificationConfig = notifications_mod.NotificationConfig;
pub const WindowFilterConfig = window_filters_mod.WindowFilterConfig;
pub const ChatAlertConfig = chat_alerts_mod.ChatAlertConfig;
pub const StateVisualConfig = thumbnail_mod.StateVisualConfig;
pub const ThumbnailState = thumbnail_mod.ThumbnailState;
pub const ThumbnailConfig = thumbnail_mod.ThumbnailConfig;
pub const CharacterNameText = thumbnail_mod.CharacterNameText;
pub const SystemNameText = thumbnail_mod.SystemNameText;
pub const QuickGroupBadgeText = thumbnail_mod.QuickGroupBadgeText;
pub const SessionTimerText = thumbnail_mod.SessionTimerText;
pub const AlertText = thumbnail_mod.AlertText;
pub const CombatText = thumbnail_mod.CombatText;
pub const MiningText = thumbnail_mod.MiningText;
pub const BountyText = thumbnail_mod.BountyText;
pub const ResourcesText = thumbnail_mod.ResourcesText;
pub const PingText = thumbnail_mod.PingText;
pub const DisplayConfig = display_mod.DisplayConfig;
pub const ListViewConfig = panels.ListViewConfig;
pub const HistoryPanelConfig = panels.HistoryPanelConfig;
pub const MapPanelConfig = panels.MapPanelConfig;
pub const IntelPanelConfig = panels.IntelPanelConfig;
pub const IntelConfig = intel_mod.IntelConfig;
pub const TimerConfig = behavior.TimerConfig;
pub const SnappingConfig = behavior.SnappingConfig;
pub const PanelSnappingConfig = behavior.PanelSnappingConfig;
pub const InteractionConfig = behavior.InteractionConfig;
pub const AutoMinimizeConfig = behavior.AutoMinimizeConfig;
pub const AutoMovePositionConfig = behavior.AutoMovePositionConfig;
pub const ExclusionConfig = behavior.ExclusionConfig;
pub const CheckMarkConfig = behavior.CheckMarkConfig;
pub const CloseAllConfig = behavior.CloseAllConfig;
pub const HotkeysConfig = hotkeys_mod.HotkeysConfig;

pub const PROFILE_FORMAT_IDENTIFIER = "eve-maj-preview";
/// Bumped only for schema changes needing a migration, independent of the release version; see config/migrate.zig and Config.fromWire.
pub const PROFILE_FORMAT_VERSION: u32 = migrate.TEXT_SECTIONS_VERSION;

pub const ShownColors = struct {
    system_name_color: u32,
    /// The thumbnails' focused border, which the client list also uses beside them; alone, the list's own.
    active_color: u32,
    uses_unique_system_colors: bool,
    uses_unique_name_colors: bool,
    /// For thumbnails their active border; for the client list its active colour.
    uses_unique_border_colors: bool,
};

/// Hidden after `delay_ms` without EVE focus, while enabled.
pub const AutoHide = struct { is_enabled: bool, delay_ms: u32 };

pub const Config = struct {
    allocator: std.mem.Allocator,
    /// Owned; freed in deinit.
    profile_name: []const u8,
    /// Reset to the current values after loading; format_version is only read to migrate older profiles.
    app: []const u8 = PROFILE_FORMAT_IDENTIFIER,
    format_version: u32 = PROFILE_FORMAT_VERSION,
    thumbnail: ThumbnailConfig = .{},
    notifications: NotificationConfig = .{},
    timer: TimerConfig = .{},
    display: DisplayConfig = .{},
    list_view: ListViewConfig = .{},
    history_panel: HistoryPanelConfig = .{},
    map_panel: MapPanelConfig = .{},
    intel_panel: IntelPanelConfig = .{},
    intel: IntelConfig = .{},
    snapping: SnappingConfig = .{},
    panel_snapping: PanelSnappingConfig = .{},
    interaction: InteractionConfig = .{},
    auto_minimize: AutoMinimizeConfig = .{},
    auto_move_position: AutoMovePositionConfig = .{},
    exclusion: ExclusionConfig = .{},
    check_mark: CheckMarkConfig = .{},
    close_all: CloseAllConfig = .{},
    combat: CombatConfig = .{},
    mining: MiningConfig = .{},
    bounty: BountyConfig = .{},
    resources: ResourcesConfig = .{},
    ping: PingConfig = .{},
    travel: TravelConfig = .{},
    accent_color: u32 = 0xFFD9A441,
    window_filters: std.ArrayList(WindowFilterConfig) = .empty,
    characters: std.ArrayList(CharacterConfig) = .empty,
    system_colors: std.ArrayList(SystemColorConfig) = .empty,
    hotkey_groups: std.ArrayList(HotkeyGroupConfig) = .empty,
    thumbnail_spaces: std.ArrayList(ThumbnailSpace) = .empty,
    chat_alerts: std.ArrayList(ChatAlertConfig) = .empty,
    hotkeys: HotkeysConfig = .{},

    pub const runtime_fields = .{ "allocator", "profile_name" };

    /// A profile without a windowFilters key gets the EVE filter; an empty list stays empty.
    pub const wire_defaults = .{
        .window_filters = &[_]WindowFilterConfig.Wire{WindowFilterConfig.DEFAULT},
    };

    pub const Wire = wire.Wire(Config);

    /// Allocate from an arena freed once the result is serialized.
    pub fn toWire(self: *const Config, allocator: std.mem.Allocator) !Wire {
        return wire.toWireAlloc(Config, allocator, self);
    }

    /// The only way a Config is built, so `fromWire(.{}, ...)` is also the default profile.
    pub fn fromWire(wire_value: Wire, allocator: std.mem.Allocator, profile_name: []const u8) !Config {
        var config: Config = .{ .allocator = allocator, .profile_name = try allocator.dupe(u8, profile_name) };
        errdefer config.deinit();
        try wire.fromWireInto(Config, wire_value, allocator, &config);
        try spaces.ensureSpecialSpaces(allocator, &config.thumbnail_spaces);
        spaces.keepSpecialSpacesFirst(config.thumbnail_spaces.items);

        if (config.format_version < migrate.DPI_AWARE_VERSION) {
            for (config.characters.items) |*character| {
                if (character.position) |position| character.position = legacy_dpi.scalePosition(position);
            }
        }

        wire.freeField([]const u8, &config.app, PROFILE_FORMAT_IDENTIFIER, allocator);
        config.app = PROFILE_FORMAT_IDENTIFIER;
        config.format_version = PROFILE_FORMAT_VERSION;

        return config;
    }

    /// Caller owns the returned slice.
    pub fn toJsonString(self: *const Config, allocator: std.mem.Allocator) ![]u8 {
        return wire.toJsonAlloc(allocator, self);
    }

    /// Unlike loadProfile, fails on a file that isn't JSON instead of falling back to defaults.
    pub fn buildConfigFromJson(allocator: std.mem.Allocator, json_text: []const u8, profile_name: []const u8) !Config {
        const parsed = try wire.parseMigrated(Config.Wire, allocator, json_text, migrate.profile);
        defer parsed.deinit();

        var config = try Config.fromWire(parsed.value, allocator, profile_name);
        config.validate();
        return config;
    }

    pub fn getDefaultsWithProfile(allocator: std.mem.Allocator, profile_name: []const u8) !Config {
        return fromWire(.{}, allocator, profile_name);
    }

    fn characterIndex(self: *const Config, name: []const u8) ?usize {
        for (self.characters.items, 0..) |character, i| {
            if (std.mem.eql(u8, character.name, name)) return i;
        }
        return null;
    }

    pub fn findCharacter(self: *Config, name: []const u8) ?*CharacterConfig {
        return &self.characters.items[self.characterIndex(name) orelse return null];
    }

    pub fn findCharacterConst(self: *const Config, name: []const u8) ?*const CharacterConfig {
        return &self.characters.items[self.characterIndex(name) orelse return null];
    }

    fn characterSetting(self: *const Config, character_name: []const u8, comptime field: []const u8, default: @FieldType(CharacterConfig, field)) @FieldType(CharacterConfig, field) {
        const character = self.findCharacterConst(character_name) orelse return default;
        return @field(character, field);
    }

    pub fn getOrCreateCharacter(self: *Config, name: []const u8) !*CharacterConfig {
        if (self.findCharacter(name)) |character| {
            return character;
        }

        const owned_name = try self.allocator.dupe(u8, name);
        errdefer self.allocator.free(owned_name);

        try self.characters.append(self.allocator, .{ .name = owned_name });
        return &self.characters.items[self.characters.items.len - 1];
    }

    /// Exact names beat patterns regardless of row order; ties within each group go to the first row.
    pub fn findSystemColor(self: *const Config, name: []const u8) ?u32 {
        inline for (.{ false, true }) |uses_wildcards| {
            for (self.system_colors.items) |system_color| {
                if (system_color.matches(name, uses_wildcards)) return system_color.color;
            }
        }
        return null;
    }

    /// Ignores case, as typed names in URLs do; the first match wins.
    pub fn hotkeyGroupIndex(self: *const Config, name: []const u8) ?usize {
        for (self.hotkey_groups.items, 0..) |group, index| {
            if (std.ascii.eqlIgnoreCase(group.name, name)) return index;
        }
        return null;
    }

    pub fn hasHotkeyGroupNamed(self: *const Config, name: []const u8) bool {
        for (self.hotkey_groups.items) |group| {
            if (std.mem.eql(u8, group.name, name)) return true;
        }
        return false;
    }

    pub fn getCharacterPosition(self: *const Config, character_name: []const u8) ?Position {
        return self.characterSetting(character_name, "position", null);
    }

    pub fn getCharacterWindowPosition(self: *const Config, character_name: []const u8) ?Position {
        return self.characterSetting(character_name, "window_position", null);
    }

    pub fn getCharacterSize(self: *const Config, character_name: []const u8) ?CharacterThumbnailSizeConfig {
        return self.characterSetting(character_name, "thumbnail_size", null);
    }

    /// A hand-placed thumbnail's size before DPI scaling: its own if set, else the configured one.
    pub fn handPlacedSize(self: *const Config, character_name: []const u8) struct { width: i32, height: i32 } {
        const own_size = self.getCharacterSize(character_name) orelse return .{ .width = self.thumbnail.width, .height = self.thumbnail.height };
        return .{
            .width = own_size.width orelse self.thumbnail.width,
            .height = own_size.height orelse self.thumbnail.height,
        };
    }

    pub fn isExcludedFromMinimize(self: *const Config, character_name: []const u8) bool {
        return self.characterSetting(character_name, "exclude_from_minimize", false);
    }

    pub fn isExcludedFromCpuPriority(self: *const Config, character_name: []const u8) bool {
        return self.characterSetting(character_name, "exclude_from_cpu_priority", false);
    }

    pub fn isExcludedFromCloseAll(self: *const Config, character_name: []const u8) bool {
        return self.characterSetting(character_name, "exclude_from_close_all", false);
    }

    pub fn isThumbnailHidden(self: *const Config, character_name: []const u8) bool {
        return self.characterSetting(character_name, "hide_thumbnail", false);
    }

    pub fn isHiddenFromClientList(self: *const Config, character_name: []const u8) bool {
        return self.characterSetting(character_name, "hide_from_client_list", false);
    }

    pub fn isExcludedFromAutoMove(self: *const Config, character_name: []const u8) bool {
        return self.characterSetting(character_name, "exclude_from_auto_move", false);
    }

    pub fn isNotificationMuted(self: *const Config, character_name: []const u8) bool {
        return self.characterSetting(character_name, "notifications_muted", false);
    }

    pub fn getCharacterOpacity(self: *const Config, character_name: []const u8) u8 {
        return self.characterSetting(character_name, "opacity", null) orelse self.thumbnail.thumbnail_opacity;
    }

    pub fn showsLivePreview(self: *const Config, character_name: []const u8) bool {
        return self.characterSetting(character_name, "preview", .default).showsLive(self.thumbnail.show_live_preview);
    }

    /// `active_border_color` is the character's focused border colour, which blank_dims_border dims.
    pub fn getBlankThumbnailColor(self: *const Config, character_name: []const u8, active_border_color: u32) u32 {
        return self.characterSetting(character_name, "blank_thumbnail_color", null) orelse self.thumbnail.blankFill(active_border_color);
    }

    pub fn getDisplayName(self: *const Config, character_name: []const u8) []const u8 {
        return self.characterSetting(character_name, "display_name", null) orelse character_name;
    }

    pub fn listActiveColor(self: *const Config) u32 {
        return self.list_view.active_color orelse self.accent_color;
    }

    pub fn focusedBorderColor(self: *const Config) u32 {
        return self.thumbnail.border_color orelse self.accent_color;
    }

    /// The colour settings of whichever view is shown, since the client list alone has its own.
    pub fn shownColors(self: *const Config) ShownColors {
        return switch (self.display.view_mode) {
            .client_list => .{
                .system_name_color = self.list_view.system_name_color,
                .active_color = self.listActiveColor(),
                .uses_unique_system_colors = self.list_view.use_unique_system_colors,
                .uses_unique_name_colors = self.list_view.use_unique_character_name_colors,
                .uses_unique_border_colors = self.list_view.use_unique_active_colors,
            },
            .thumbnails, .thumbnails_and_list, .nothing => .{
                .system_name_color = self.thumbnail.system_name_text.color,
                .active_color = self.focusedBorderColor(),
                .uses_unique_system_colors = self.thumbnail.system_name_text.uses_unique_colors,
                .uses_unique_name_colors = self.thumbnail.character_name_text.uses_unique_colors,
                .uses_unique_border_colors = self.thumbnail.use_unique_character_border_colors,
            },
        };
    }

    /// The focus auto-hide of whichever view is shown, since the client list alone has its own.
    pub fn shownAutoHide(self: *const Config) AutoHide {
        return switch (self.display.view_mode) {
            .client_list => .{ .is_enabled = self.list_view.hide_when_no_eve_focus, .delay_ms = self.list_view.hide_debounce_ms },
            .thumbnails, .thumbnails_and_list, .nothing => .{
                .is_enabled = self.thumbnail.hide_when_no_eve_focus,
                .delay_ms = self.thumbnail.hide_debounce_ms,
            },
        };
    }

    /// The thumbnails' overlay or the shown client list wants damage, so its tracker runs.
    pub fn tracksCombat(self: *const Config) bool {
        const list_view = &self.list_view;
        return self.thumbnail.combat_text.shown or (self.display.view_mode.showsClientList() and (list_view.show_incoming_dps or list_view.show_outgoing_dps));
    }

    /// Its rate is shown, or Laser Idle or Mining Stopped would fire.
    pub fn tracksMining(self: *const Config) bool {
        const notifications = &self.notifications;
        const has_alerts = notifications.enabled and (notifications.getTypeConfig(.mining_idle).enabled or notifications.getTypeConfig(.mining_stopped).enabled);
        return has_alerts or self.showsMiningRate();
    }

    pub fn showsMiningRate(self: *const Config) bool {
        return self.thumbnail.mining_text.shown or (self.display.view_mode.showsClientList() and self.list_view.show_mining_rate);
    }

    /// Only the thumbnails show them.
    pub fn tracksResources(self: *const Config) bool {
        return self.thumbnail.resources_text.shown;
    }

    /// Only the thumbnails show it.
    pub fn tracksPing(self: *const Config) bool {
        return self.thumbnail.ping_text.shown;
    }

    pub fn tracksBounty(self: *const Config) bool {
        return self.thumbnail.bounty_text.shown or (self.display.view_mode.showsClientList() and self.list_view.show_bounty_rate);
    }

    pub fn validate(self: *Config) void {
        ranges.clamp(Config, self);
        for (self.characters.items) |*character| character.validate();
        for (self.thumbnail_spaces.items) |*space| space.validate();
        for (self.chat_alerts.items) |*rule| rule.validate();
        spaces.keepOneOfEachSpecialSpace(self.thumbnail_spaces.items);
    }

    pub fn deinit(self: *Config) void {
        wire.deinit(Config, self, self.allocator);
        self.allocator.free(self.profile_name);
    }

    pub fn logSettings(self: *const Config) void {
        slog.info("Config loaded from profile: {s}", .{self.profile_name});
        wire.logJson(self.allocator, self);
    }

    pub fn clone(self: *const Config, allocator: std.mem.Allocator) !Config {
        var out: Config = .{ .allocator = allocator, .profile_name = try allocator.dupe(u8, self.profile_name) };
        errdefer out.deinit();
        try wire.cloneInto(Config, self, allocator, &out);
        return out;
    }
};

const testing = std.testing;

fn testConfig(json_text: []const u8) !Config {
    return Config.buildConfigFromJson(testing.allocator, json_text, "Test");
}

test "findSystemColor prefers an exact name over an earlier pattern" {
    var config = try testConfig(
        \\{"systemColors": [{"systemName": "J*", "color": "0xFF000001"}, {"systemName": "Jita", "color": "0xFF000002"}]}
    );
    defer config.deinit();

    try testing.expectEqual(@as(?u32, 0xFF000002), config.findSystemColor("Jita"));
    try testing.expectEqual(@as(?u32, 0xFF000001), config.findSystemColor("J123456"));
    try testing.expectEqual(@as(?u32, null), config.findSystemColor("Amarr"));
}

test "hotkeyGroupIndex ignores case but hasHotkeyGroupNamed doesn't" {
    var config = try testConfig(
        \\{"hotkeyGroups": [{"name": "Miners"}, {"name": "miners"}]}
    );
    defer config.deinit();

    try testing.expectEqual(@as(?usize, 0), config.hotkeyGroupIndex("MINERS"));
    try testing.expectEqual(@as(?usize, null), config.hotkeyGroupIndex("Scouts"));
    try testing.expect(!config.hasHotkeyGroupNamed("MINERS"));
    try testing.expect(config.hasHotkeyGroupNamed("miners"));
}

test "a character's own settings override the profile's, which apply to unknown characters" {
    var config = try testConfig(
        \\{"characters": [{"name": "Alpha", "displayName": "Main", "opacity": 128, "thumbnailSize": {"width": 300}}]}
    );
    defer config.deinit();

    try testing.expectEqualStrings("Main", config.getDisplayName("Alpha"));
    try testing.expectEqualStrings("Bravo", config.getDisplayName("Bravo"));
    try testing.expectEqual(@as(u8, 128), config.getCharacterOpacity("Alpha"));
    try testing.expectEqual(config.thumbnail.thumbnail_opacity, config.getCharacterOpacity("Bravo"));

    const own_size = config.handPlacedSize("Alpha");
    try testing.expectEqual(@as(i32, 300), own_size.width);
    try testing.expectEqual(config.thumbnail.height, own_size.height);
    const default_size = config.handPlacedSize("Bravo");
    try testing.expectEqual(config.thumbnail.width, default_size.width);
    try testing.expectEqual(config.thumbnail.height, default_size.height);
}

test "a character's preview choice overrides the profile's, and Default follows it" {
    var config = try testConfig(
        \\{"thumbnail": {"showLivePreview": false, "blankThumbnailColor": "0xFF102030"},
        \\ "characters": [{"name": "Alpha", "preview": "Live"}, {"name": "Bravo", "blankThumbnailColor": "0xFF405060"}]}
    );
    defer config.deinit();

    try testing.expect(config.showsLivePreview("Alpha"));
    try testing.expect(!config.showsLivePreview("Bravo"));
    try testing.expect(!config.showsLivePreview("Charlie"));
    try testing.expectEqual(@as(u32, 0xFF405060), config.getBlankThumbnailColor("Bravo", 0xFFFFFFFF));
    try testing.expectEqual(@as(u32, 0xFF102030), config.getBlankThumbnailColor("Charlie", 0xFFFFFFFF));
}

test "a dimmed border fill darkens the border colour, but a character's own colour still wins" {
    var config = try testConfig(
        \\{"thumbnail": {"blankDimsBorder": true}, "characters": [{"name": "Bravo", "blankThumbnailColor": "0xFF405060"}]}
    );
    defer config.deinit();

    try testing.expectEqual(@as(u32, 0xFF3F2010), config.getBlankThumbnailColor("Alpha", 0xFFFF8040));
    try testing.expectEqual(@as(u32, 0xFF405060), config.getBlankThumbnailColor("Bravo", 0xFFFF8040));
}

test "shownColors follows the client list's own settings in its view" {
    var config = try testConfig(
        \\{"display": {"viewMode": "ClientList"}, "listView": {"systemNameColor": "0xFF000003"}, "thumbnail": {"systemNameText": {"color": "0xFF000004"}}}
    );
    defer config.deinit();

    try testing.expectEqual(@as(u32, 0xFF000003), config.shownColors().system_name_color);
    config.display.view_mode = .thumbnails;
    try testing.expectEqual(@as(u32, 0xFF000004), config.shownColors().system_name_color);
}

test "shownColors follows the thumbnails when the list is shown beside them" {
    var config = try testConfig(
        \\{"display": {"viewMode": "ThumbnailsAndList"}, "listView": {"activeColor": "0xFF000001"}, "thumbnail": {"borderColor": "0xFF000002"}}
    );
    defer config.deinit();

    try testing.expectEqual(@as(u32, 0xFF000002), config.shownColors().active_color);
}

test "an unset active colour and focused border follow the accent" {
    var config = try testConfig(
        \\{"accentColor": "0xFFD97AA0"}
    );
    defer config.deinit();

    try testing.expectEqual(@as(u32, 0xFFD97AA0), config.listActiveColor());
    try testing.expectEqual(@as(u32, 0xFFD97AA0), config.focusedBorderColor());
}

test "a tracker runs for the shown client list's rate without the thumbnails' overlay" {
    var config = try testConfig(
        \\{"formatVersion": 6, "display": {"viewMode": "ClientList"}, "listView": {"showMiningRate": true}, "notifications": {"enabled": false}}
    );
    defer config.deinit();

    try testing.expect(config.tracksMining());
    try testing.expect(!config.tracksCombat());
    config.display.view_mode = .thumbnails;
    try testing.expect(!config.tracksMining());
    config.thumbnail.mining_text.shown = true;
    try testing.expect(config.tracksMining());
}

test "the mining tracker runs for Laser Idle or Mining Stopped with no rate shown" {
    var config = try testConfig(
        \\{"formatVersion": 9, "notifications": {"typeConfigs": {"MiningStopped": {"enabled": false}}}}
    );
    defer config.deinit();

    try testing.expect(config.tracksMining());
    config.notifications.type_configs.map.getPtr(.mining_idle).enabled = false;
    try testing.expect(!config.tracksMining());
}

test "an alert type given in part keeps its own defaults for the fields left out" {
    var config = try testConfig(
        \\{"formatVersion": 9, "notifications": {"typeConfigs": {"CycleExclusion": {"customText": "Out"}}}}
    );
    defer config.deinit();

    const type_config = config.notifications.getTypeConfig(.cycle_exclusion);
    try testing.expectEqualStrings("Out", type_config.custom_text orelse "");
    try testing.expectEqual(@as(u32, 0), type_config.throttle_ms);
    try testing.expectEqual(@as(u32, 3000), type_config.duration_ms);
}

test "a text style given in part keeps its own text's defaults for the fields left out" {
    var config = try testConfig(
        \\{"formatVersion": 10, "thumbnail": {"combatText": {"outgoing": {"style": {"fontSize": 14}}}}}
    );
    defer config.deinit();

    const outgoing = config.thumbnail.combat_text.outgoing;
    try testing.expectEqual(@as(i32, 14), outgoing.style.font_size);
    try testing.expectEqual(@as(i32, 24), outgoing.style.offset_y);
    try testing.expectEqual(activity.OUTGOING_COLOR, outgoing.color);
}

test "a profile's saved names load and save back unchanged, the space direction's underscores included" {
    var config = try testConfig(
        \\{"formatVersion": 9, "mining": {"m3RateUnit": "Minute"}, "travel": {"windowSeconds": 45},
        \\"thumbnailSpaces": [{"name": "Everyone", "direction": "ColumnFirst_TTB_LTR"}]}
    );
    defer config.deinit();

    try testing.expectEqual(RateUnit.minute, config.mining.m3_rate_unit);
    try testing.expectEqual(@as(u32, 45), config.travel.window_seconds);
    const json = try config.toJsonString(testing.allocator);
    defer testing.allocator.free(json);
    try testing.expect(std.mem.find(u8, json, "\"m3RateUnit\": \"Minute\"") != null);
    try testing.expect(std.mem.find(u8, json, "\"windowSeconds\": 45") != null);
    try testing.expect(std.mem.find(u8, json, "\"direction\": \"ColumnFirst_TTB_LTR\"") != null);
}

test "getOrCreateCharacter returns an existing character rather than adding another" {
    var config = try Config.getDefaultsWithProfile(testing.allocator, "Test");
    defer config.deinit();

    (try config.getOrCreateCharacter("Alpha")).opacity = 100;
    const again = try config.getOrCreateCharacter("Alpha");
    try testing.expectEqual(@as(?u8, 100), again.opacity);
    try testing.expectEqual(@as(usize, 1), config.characters.items.len);
}

test "clone copies every setting into memory of its own" {
    var config = try testConfig(
        \\{"characters": [{"name": "Alpha", "displayName": "Main"}], "hotkeyGroups": [{"name": "Miners", "characters": ["Alpha"]}]}
    );
    defer config.deinit();
    var copy = try config.clone(testing.allocator);
    defer copy.deinit();

    const original_json = try config.toJsonString(testing.allocator);
    defer testing.allocator.free(original_json);
    const copy_json = try copy.toJsonString(testing.allocator);
    defer testing.allocator.free(copy_json);
    try testing.expectEqualStrings(original_json, copy_json);
    try testing.expect(config.characters.items[0].name.ptr != copy.characters.items[0].name.ptr);
}
