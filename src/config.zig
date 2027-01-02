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
const map_colors = @import("config/map_colors.zig");
const types = @import("config/types.zig");
const intel_mod = @import("config/intel.zig");
const behavior = @import("config/behavior.zig");
const profiles = @import("config/profiles.zig");
const store = @import("config/store.zig");
const name_book_mod = @import("clients/name_book.zig");
const log = @import("log.zig");

const slog = log.Scoped("config");

pub const setEnvironMap = files.setEnvironMap;
pub const environMap = files.environMap;
pub const environmentVariable = files.environmentVariable;
pub const DEFAULT_PROFILE = files.DEFAULT_PROFILE;
pub const migrateLegacyLayout = files.migrateLegacyLayout;
pub const FolderMove = files.FolderMove;
pub const moveAppFolders = files.moveAppFolders;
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
pub const profileDisplayName = files.displayName;
pub const ProfileStore = store.ProfileStore;
pub const KeyList = key_list.KeyList;
pub const parseHexColor = wire.parseHexColor;

pub const Global = global.Global;
pub const ProtocolLinks = global.ProtocolLinks;
pub const CpuPriority = global.CpuPriority;
pub const Position = characters_mod.Position;
pub const WindowSize = characters_mod.WindowSize;
pub const CharacterBorderColors = characters_mod.CharacterBorderColors;
pub const CharacterThumbnailSize = characters_mod.CharacterThumbnailSize;
pub const Character = characters_mod.Character;
pub const buildCharacterOrderMap = characters_mod.buildCharacterOrderMap;
pub const orderMapLessThan = characters_mod.orderMapLessThan;
pub const SystemColor = system_colors_mod.SystemColor;
pub const HotkeyGroup = hotkeys_mod.HotkeyGroup;
pub const ThumbnailSpace = spaces.ThumbnailSpace;
pub const upgradeProfileJson = migrate.upgradeProfile;
pub const migrateProfileChatlog = migrate.profileChatlog;
pub const Chatlog = chatlog.Chatlog;
pub const Combat = activity.Combat;
pub const Mining = activity.Mining;
pub const Bounty = activity.Bounty;
pub const Resources = activity.Resources;
pub const Ping = activity.Ping;
pub const Travel = activity.Travel;
pub const RateUnit = activity.RateUnit;
pub const Alert = notifications_mod.Alert;
pub const Notifications = notifications_mod.Notifications;
pub const WindowFilter = window_filters_mod.WindowFilter;
pub const ChatAlert = chat_alerts_mod.ChatAlert;
pub const StateVisual = thumbnail_mod.StateVisual;
pub const ThumbnailState = thumbnail_mod.State;
pub const Thumbnail = thumbnail_mod.Thumbnail;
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
pub const Display = display_mod.Display;
pub const ListView = panels.ListView;
pub const HistoryPanel = panels.HistoryPanel;
pub const MapPanel = panels.MapPanel;
pub const MapColors = map_colors.MapColors;
pub const IntelPanel = panels.IntelPanel;
pub const Intel = intel_mod.Intel;
pub const Timer = behavior.Timer;
pub const Snapping = behavior.Snapping;
pub const PanelSnapping = behavior.PanelSnapping;
pub const Interaction = behavior.Interaction;
pub const AutoMinimize = behavior.AutoMinimize;
pub const AutoMovePosition = behavior.AutoMovePosition;
pub const Exclusion = behavior.Exclusion;
pub const CheckMark = behavior.CheckMark;
pub const CloseAll = behavior.CloseAll;
pub const Hotkeys = hotkeys_mod.Hotkeys;

pub const PROFILE_FORMAT_IDENTIFIER = "eve-maj-preview";
/// Bumped only for schema changes needing a migration, independent of the release version; see config/migrate.zig and Config.fromWire.
pub const PROFILE_FORMAT_VERSION: u32 = migrate.WHITE_RING_VERSION;

/// How the thumbnails or the client list colour names and the active client.
pub const ViewColors = struct {
    system_name_color: u32,
    uses_unique_system_colors: bool,
    uses_unique_name_colors: bool,
    /// For thumbnails their focused border; for the client list its active colour.
    uses_unique_active_colors: bool,
};

/// Where a move to a saved position puts a character's window, measured by its frame.
pub const SavedWindow = struct {
    position: Position,
    /// Null unless restores_size is on and a size was saved with the position.
    size: ?WindowSize,
};

/// Each string in it, nested ones too, is its field's default literal or an owned copy, which deinit frees.
pub const Config = struct {
    allocator: std.mem.Allocator,
    /// Owned; freed in deinit.
    profile_name: []const u8,
    /// Reset to PROFILE_FORMAT_IDENTIFIER after loading.
    app: []const u8 = PROFILE_FORMAT_IDENTIFIER,
    /// Read only to migrate older profiles, then reset to the current version.
    format_version: u32 = PROFILE_FORMAT_VERSION,
    thumbnail: Thumbnail = .{},
    notifications: Notifications = .{},
    timer: Timer = .{},
    display: Display = .{},
    list_view: ListView = .{},
    history_panel: HistoryPanel = .{},
    map_panel: MapPanel = .{},
    intel_panel: IntelPanel = .{},
    intel: Intel = .{},
    snapping: Snapping = .{},
    panel_snapping: PanelSnapping = .{},
    interaction: Interaction = .{},
    auto_minimize: AutoMinimize = .{},
    auto_move_position: AutoMovePosition = .{},
    exclusion: Exclusion = .{},
    check_mark: CheckMark = .{},
    close_all: CloseAll = .{},
    combat: Combat = .{},
    mining: Mining = .{},
    bounty: Bounty = .{},
    resources: Resources = .{},
    ping: Ping = .{},
    travel: Travel = .{},
    accent_color: u32 = 0xFFD9A441,
    /// The Client List's, Alert History's, Intel Panel's and map's.
    panel_theme: types.PanelTheme = .eve_maj,
    window_filters: std.ArrayList(WindowFilter) = .empty,
    characters: std.ArrayList(Character) = .empty,
    system_colors: std.ArrayList(SystemColor) = .empty,
    hotkey_groups: std.ArrayList(HotkeyGroup) = .empty,
    thumbnail_spaces: std.ArrayList(ThumbnailSpace) = .empty,
    chat_alerts: std.ArrayList(ChatAlert) = .empty,
    hotkeys: Hotkeys = .{},
    /// Global.simple_mode, copied in by the app; features read it through the methods below, except the tray menu, which is laid out for it.
    is_simple_mode: bool = false,
    /// While Global.hide_character_names is on, the roster's stand-ins, set by the app; null shows names.
    name_book: ?*const name_book_mod.NameBook = null,

    pub const runtime_fields = [_][]const u8{ "allocator", "profile_name", "is_simple_mode", "name_book" };

    /// A profile without a windowFilters key gets the EVE filter; an empty list stays empty.
    pub const wire_defaults = .{
        .window_filters = &[_]WindowFilter.Wire{WindowFilter.default},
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
        const parsed = try wire.parseMigrated(Config.Wire, allocator, json_text, migrate.upgradeProfile);
        defer parsed.deinit();

        var config: Config = try .fromWire(parsed.value, allocator, profile_name);
        config.validate();
        return config;
    }

    pub fn defaultsWithProfile(allocator: std.mem.Allocator, profile_name: []const u8) !Config {
        return fromWire(.{}, allocator, profile_name);
    }

    pub fn findCharacter(self: *Config, name: []const u8) ?*Character {
        return &self.characters.items[self.characterIndex(name) orelse return null];
    }

    pub fn findCharacterConst(self: *const Config, name: []const u8) ?*const Character {
        return &self.characters.items[self.characterIndex(name) orelse return null];
    }

    pub fn findOrCreateCharacter(self: *Config, name: []const u8) !*Character {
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
        for ([_]bool{ false, true }) |uses_wildcards| {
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

    pub fn characterPosition(self: *const Config, character_name: []const u8) ?Position {
        return self.characterSetting(character_name, "position", null);
    }

    pub fn savedWindow(self: *const Config, character_name: []const u8) ?SavedWindow {
        const character = self.findCharacterConst(character_name) orelse return null;
        const position = character.window_position orelse return null;
        return .{ .position = position, .size = if (self.auto_move_position.restores_size) character.window_size else null };
    }

    pub fn characterSize(self: *const Config, character_name: []const u8) ?CharacterThumbnailSize {
        return self.characterSetting(character_name, "thumbnail_size", null);
    }

    /// A hand-placed thumbnail's size before DPI scaling: its own if set, else the configured one.
    pub fn handPlacedSize(self: *const Config, character_name: []const u8) struct { width: i32, height: i32 } {
        const own_size = self.characterSize(character_name) orelse return .{ .width = self.thumbnail.width, .height = self.thumbnail.height };
        return .{
            .width = own_size.width orelse self.thumbnail.width,
            .height = own_size.height orelse self.thumbnail.height,
        };
    }

    pub fn isExcludedFromMinimize(self: *const Config, character_name: []const u8) bool {
        return !self.is_simple_mode and self.characterSetting(character_name, "exclude_from_minimize", false);
    }

    pub fn isExcludedFromCpuPriority(self: *const Config, character_name: []const u8) bool {
        return !self.is_simple_mode and self.characterSetting(character_name, "exclude_from_cpu_priority", false);
    }

    pub fn isExcludedFromCloseAll(self: *const Config, character_name: []const u8) bool {
        return !self.is_simple_mode and self.characterSetting(character_name, "exclude_from_close_all", false);
    }

    pub fn isThumbnailHidden(self: *const Config, character_name: []const u8) bool {
        return self.characterSetting(character_name, "hide_thumbnail", false);
    }

    pub fn isHiddenFromClientList(self: *const Config, character_name: []const u8) bool {
        return self.characterSetting(character_name, "hide_from_client_list", false);
    }

    pub fn isExcludedFromAutoMove(self: *const Config, character_name: []const u8) bool {
        return !self.is_simple_mode and self.characterSetting(character_name, "exclude_from_auto_move", false);
    }

    /// Exclusions and check marks; false in Simple Mode, as is each allows method here.
    pub fn allowsClientMarks(self: *const Config) bool {
        return !self.is_simple_mode;
    }

    /// Auto-Minimize and Start Minimized.
    pub fn allowsAutoMinimize(self: *const Config) bool {
        return !self.is_simple_mode;
    }

    /// Moving windows to their saved positions.
    pub fn allowsAutoMove(self: *const Config) bool {
        return !self.is_simple_mode;
    }

    pub fn allowsTravelMode(self: *const Config) bool {
        return !self.is_simple_mode;
    }

    /// The Map, Intel and Alert History panels.
    pub fn allowsPanels(self: *const Config) bool {
        return !self.is_simple_mode;
    }

    /// Simple Mode can't turn the game logs on, which grouping needs.
    pub fn allowsGroupBySystem(self: *const Config) bool {
        return !self.is_simple_mode;
    }

    pub fn allowsThumbnailSpaces(self: *const Config) bool {
        return !self.is_simple_mode;
    }

    pub fn groupsBySystem(self: *const Config) bool {
        return self.list_view.group_by_system and self.allowsGroupBySystem();
    }

    /// Alerts for game events, which Simple Mode turns off; feedback for the user's own actions still shows.
    pub fn showsGameAlerts(self: *const Config) bool {
        return self.notifications.enabled and !self.is_simple_mode;
    }

    pub fn isNotificationMuted(self: *const Config, character_name: []const u8) bool {
        return self.characterSetting(character_name, "notifications_muted", false);
    }

    pub fn characterOpacity(self: *const Config, character_name: []const u8) u8 {
        return self.characterSetting(character_name, "opacity", null) orelse self.thumbnail.thumbnail_opacity;
    }

    pub fn showsLivePreview(self: *const Config, character_name: []const u8) bool {
        return self.characterSetting(character_name, "preview", .default).showsLive(self.thumbnail.show_live_preview);
    }

    /// `active_border_color` is the character's focused border colour, which blank_dims_border dims.
    pub fn blankThumbnailColor(self: *const Config, character_name: []const u8, active_border_color: u32) u32 {
        return self.characterSetting(character_name, "blank_thumbnail_color", null) orelse self.thumbnail.blankFill(active_border_color);
    }

    /// The stand-in while names are hidden, which wins over the profile's display name.
    pub fn displayName(self: *const Config, character_name: []const u8) []const u8 {
        if (self.name_book) |book| {
            if (book.labelFor(character_name)) |label| return label;
        }
        return self.characterSetting(character_name, "display_name", null) orelse character_name;
    }

    /// The character's name, or its stand-in while names are hidden.
    pub fn shownName(self: *const Config, character_name: []const u8) []const u8 {
        const book = self.name_book orelse return character_name;
        return book.labelFor(character_name) orelse character_name;
    }

    /// `text`, with the user's characters' names swapped for their stand-ins while names are hidden; see NameBook.redact.
    pub fn withHiddenNames(self: *const Config, text: []const u8, buffer: []u8) []const u8 {
        const book = self.name_book orelse return text;
        return book.redact(text, buffer);
    }

    pub fn listActiveColor(self: *const Config) u32 {
        return self.list_view.active_color orelse self.accent_color;
    }

    pub fn mapActiveColor(self: *const Config) u32 {
        return self.map_panel.active_client_color orelse self.accent_color;
    }

    pub fn focusedBorderColor(self: *const Config) u32 {
        return self.thumbnail.border_color orelse self.accent_color;
    }

    pub fn listColors(self: *const Config) ViewColors {
        return .{
            .system_name_color = self.list_view.system_name_color,
            .uses_unique_system_colors = self.list_view.use_unique_system_colors,
            .uses_unique_name_colors = self.list_view.use_unique_character_name_colors,
            .uses_unique_active_colors = self.list_view.use_unique_active_colors,
        };
    }

    pub fn thumbnailColors(self: *const Config) ViewColors {
        return .{
            .system_name_color = self.thumbnail.system_name_text.color,
            .uses_unique_system_colors = self.thumbnail.system_name_text.uses_unique_colors,
            .uses_unique_name_colors = self.thumbnail.character_name_text.uses_unique_colors,
            .uses_unique_active_colors = self.thumbnail.use_unique_character_border_colors,
        };
    }

    /// For the History, Intel and Map panels, which have no such settings: the thumbnails', or the client list's where only it shows.
    pub fn panelColors(self: *const Config) ViewColors {
        return switch (self.display.view_mode) {
            .client_list => self.listColors(),
            .thumbnails, .thumbnails_and_list, .nothing => self.thumbnailColors(),
        };
    }

    /// Its DPS is shown, or Taking Damage, Attacked by Player or Stopped Shooting would fire.
    pub fn tracksCombat(self: *const Config) bool {
        const notifications = &self.notifications;
        const has_alerts = self.showsGameAlerts() and (notifications.alertFor(.taking_damage).enabled or notifications.alertFor(.attacked_by_player).enabled or notifications.alertFor(.stopped_shooting).enabled);
        return has_alerts or self.showsDps(.thumbnails) or self.showsDps(.client_list);
    }

    pub fn showsDps(self: *const Config, surface: activity.Surface) bool {
        return switch (surface) {
            .thumbnails => self.thumbnail.combat_text.incoming.shown or self.thumbnail.combat_text.outgoing.shown,
            .client_list => self.display.view_mode.showsClientList() and (self.list_view.show_incoming_dps or self.list_view.show_outgoing_dps),
        };
    }

    /// Its rate is shown, or Mining Idle or Mining Stopped would fire.
    pub fn tracksMining(self: *const Config) bool {
        const notifications = &self.notifications;
        const has_alerts = self.showsGameAlerts() and (notifications.alertFor(.mining_idle).enabled or notifications.alertFor(.mining_stopped).enabled);
        return has_alerts or self.showsMiningRate(.thumbnails) or self.showsMiningRate(.client_list);
    }

    pub fn showsMiningRate(self: *const Config, surface: activity.Surface) bool {
        return switch (surface) {
            .thumbnails => self.thumbnail.mining_text.shown,
            .client_list => self.display.view_mode.showsClientList() and self.list_view.show_mining_rate,
        };
    }

    pub fn tracksBounty(self: *const Config) bool {
        return self.showsBountyRate(.thumbnails) or self.showsBountyRate(.client_list);
    }

    pub fn showsBountyRate(self: *const Config, surface: activity.Surface) bool {
        return switch (surface) {
            .thumbnails => self.thumbnail.bounty_text.shown,
            .client_list => self.display.view_mode.showsClientList() and self.list_view.show_bounty_rate,
        };
    }

    /// Only the thumbnails show them.
    pub fn tracksResources(self: *const Config) bool {
        return self.thumbnail.resources_text.shown;
    }

    /// Only the thumbnails show it.
    pub fn tracksPing(self: *const Config) bool {
        return self.thumbnail.ping_text.shown;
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

    /// For Hide Names in Logs: the profile's characters may not be running, so the scout may not have hidden them yet.
    pub fn hideCharacterNamesInLog(self: *const Config) void {
        for (self.characters.items) |character| log.hideName(.character, character.name);
        for (self.hotkey_groups.items) |group| {
            for (group.characters.items) |name| log.hideName(.character, name);
        }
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

    fn characterIndex(self: *const Config, name: []const u8) ?usize {
        for (self.characters.items, 0..) |character, i| {
            if (std.mem.eql(u8, character.name, name)) return i;
        }
        return null;
    }

    fn characterSetting(self: *const Config, character_name: []const u8, comptime field: []const u8, default: @FieldType(Character, field)) @FieldType(Character, field) {
        const character = self.findCharacterConst(character_name) orelse return default;
        return @field(character, field);
    }
};

const testing = std.testing;

fn testConfig(json_text: []const u8) !Config {
    return .buildConfigFromJson(testing.allocator, json_text, "Test");
}

test "findSystemColor prefers an exact name over an earlier pattern" {
    var config = try testConfig(
        \\{"systemColors": [{"systemName": "J*", "color": "0xFF000001"}, {"systemName": "Jita", "color": "0xFF000002"}]}
    );
    defer config.deinit();

    try testing.expectEqual(0xFF000002, config.findSystemColor("Jita"));
    try testing.expectEqual(0xFF000001, config.findSystemColor("J123456"));
    try testing.expectEqual(null, config.findSystemColor("Amarr"));
}

test "hotkeyGroupIndex ignores case but hasHotkeyGroupNamed doesn't" {
    var config = try testConfig(
        \\{"hotkeyGroups": [{"name": "Miners"}, {"name": "miners"}]}
    );
    defer config.deinit();

    try testing.expectEqual(0, config.hotkeyGroupIndex("MINERS"));
    try testing.expectEqual(null, config.hotkeyGroupIndex("Scouts"));
    try testing.expect(!config.hasHotkeyGroupNamed("MINERS"));
    try testing.expect(config.hasHotkeyGroupNamed("miners"));
}

test "a character's own settings override the profile's, which apply to unknown characters" {
    var config = try testConfig(
        \\{"characters": [{"name": "Alpha", "displayName": "Main", "opacity": 128, "thumbnailSize": {"width": 300}}]}
    );
    defer config.deinit();

    try testing.expectEqualStrings("Main", config.displayName("Alpha"));
    try testing.expectEqualStrings("Bravo", config.displayName("Bravo"));
    try testing.expectEqual(128, config.characterOpacity("Alpha"));
    try testing.expectEqual(config.thumbnail.thumbnail_opacity, config.characterOpacity("Bravo"));

    const own_size = config.handPlacedSize("Alpha");
    try testing.expectEqual(300, own_size.width);
    try testing.expectEqual(config.thumbnail.height, own_size.height);
    const default_size = config.handPlacedSize("Bravo");
    try testing.expectEqual(config.thumbnail.width, default_size.width);
    try testing.expectEqual(config.thumbnail.height, default_size.height);
}

test "a saved window carries its size only while restoresSize is on" {
    var config = try testConfig(
        \\{"characters": [{"name": "Alpha", "windowPosition": {"x": -7, "y": 0}, "windowSize": {"width": 1294, "height": 727}},
        \\ {"name": "Bravo", "windowPosition": {"x": 100, "y": 50}}, {"name": "Charlie", "windowSize": {"width": 800, "height": 600}}]}
    );
    defer config.deinit();

    try testing.expectEqual(SavedWindow{ .position = .{ .x = -7, .y = 0 }, .size = null }, config.savedWindow("Alpha"));
    config.auto_move_position.restores_size = true;
    try testing.expectEqual(SavedWindow{ .position = .{ .x = -7, .y = 0 }, .size = .{ .width = 1294, .height = 727 } }, config.savedWindow("Alpha"));
    try testing.expectEqual(SavedWindow{ .position = .{ .x = 100, .y = 50 }, .size = null }, config.savedWindow("Bravo"));
    try testing.expectEqual(null, config.savedWindow("Charlie"));
    try testing.expectEqual(null, config.savedWindow("Delta"));
}

test "a character's saved position and window are pulled back within what a screen can have" {
    var config = try testConfig(
        \\{"characters": [{"name": "Alpha", "position": {"x": 2147483647, "y": -2147483648},
        \\ "windowPosition": {"x": 40000, "y": 0}, "windowSize": {"width": 2147483647, "height": -5}}]}
    );
    defer config.deinit();

    const alpha = config.findCharacterConst("Alpha").?;
    try testing.expectEqual(Position{ .x = 32767, .y = -32768 }, alpha.position);
    try testing.expectEqual(Position{ .x = 32767, .y = 0 }, alpha.window_position);
    try testing.expectEqual(WindowSize{ .width = 65535, .height = 1 }, alpha.window_size);
}

test "a character's preview choice overrides the profile's, and Default follows it" {
    var config = try testConfig(
        \\{"thumbnail": {"showLivePreview": false, "blankThumbnailColor": "0xFF102030", "blankDimsBorder": false},
        \\ "characters": [{"name": "Alpha", "preview": "Live"}, {"name": "Bravo", "blankThumbnailColor": "0xFF405060"}]}
    );
    defer config.deinit();

    try testing.expect(config.showsLivePreview("Alpha"));
    try testing.expect(!config.showsLivePreview("Bravo"));
    try testing.expect(!config.showsLivePreview("Charlie"));
    try testing.expectEqual(0xFF405060, config.blankThumbnailColor("Bravo", 0xFFFFFFFF));
    try testing.expectEqual(0xFF102030, config.blankThumbnailColor("Charlie", 0xFFFFFFFF));
}

test "Simple Mode ignores per-character exclusions and turns game alerts off, keeping what's saved" {
    var config = try testConfig(
        \\{"characters": [{"name": "Alpha", "excludeFromMinimize": true, "excludeFromCloseAll": true}]}
    );
    defer config.deinit();
    try testing.expect(config.isExcludedFromMinimize("Alpha"));
    try testing.expect(config.showsGameAlerts());

    config.is_simple_mode = true;
    try testing.expect(!config.isExcludedFromMinimize("Alpha"));
    try testing.expect(!config.isExcludedFromCloseAll("Alpha"));
    try testing.expect(!config.showsGameAlerts());
    try testing.expect(config.characters.items[0].exclude_from_minimize);
}

test "a dimmed border fill darkens the border colour, but a character's own colour still wins" {
    var config = try testConfig(
        \\{"thumbnail": {"blankDimsBorder": true}, "characters": [{"name": "Bravo", "blankThumbnailColor": "0xFF405060"}]}
    );
    defer config.deinit();

    try testing.expectEqual(0xFF3F2010, config.blankThumbnailColor("Alpha", 0xFFFF8040));
    try testing.expectEqual(0xFF405060, config.blankThumbnailColor("Bravo", 0xFFFF8040));
}

test "the client list and the thumbnails keep their own colours when both show" {
    var config = try testConfig(
        \\{"formatVersion": 14, "display": {"viewMode": "ThumbnailsAndList"}, "listView": {"activeColor": "0xFF000001", "systemNameColor": "0xFF000003"},
        \\ "thumbnail": {"borderColor": "0xFF000002", "systemNameText": {"color": "0xFF000004"}}}
    );
    defer config.deinit();

    try testing.expectEqual(0xFF000001, config.listActiveColor());
    try testing.expectEqual(0xFF000002, config.focusedBorderColor());
    try testing.expectEqual(0xFF000003, config.listColors().system_name_color);
    try testing.expectEqual(0xFF000004, config.thumbnailColors().system_name_color);
}

test "the panels take the client list's colours only where it shows alone" {
    var config = try testConfig(
        \\{"display": {"viewMode": "ClientList"}, "listView": {"systemNameColor": "0xFF000003"}, "thumbnail": {"systemNameText": {"color": "0xFF000004"}}}
    );
    defer config.deinit();

    try testing.expectEqual(0xFF000003, config.panelColors().system_name_color);
    config.display.view_mode = .thumbnails_and_list;
    try testing.expectEqual(0xFF000004, config.panelColors().system_name_color);
}

test "an unset active colour and focused border follow the accent" {
    var config = try testConfig(
        \\{"accentColor": "0xFFD97AA0"}
    );
    defer config.deinit();

    try testing.expectEqual(0xFFD97AA0, config.listActiveColor());
    try testing.expectEqual(0xFFD97AA0, config.mapActiveColor());
    try testing.expectEqual(0xFFD97AA0, config.focusedBorderColor());
}

test "the map's active client keeps its own colour, not the client list's" {
    var config = try testConfig(
        \\{"formatVersion": 14, "listView": {"activeColor": "0xFF000001"}, "mapPanel": {"activeClientColor": "0xFF000005"}}
    );
    defer config.deinit();

    try testing.expectEqual(0xFF000005, config.mapActiveColor());
    config.map_panel.active_client_color = null;
    try testing.expectEqual(config.accent_color, config.mapActiveColor());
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

test "the mining tracker runs for Mining Idle or Mining Stopped with no rate shown" {
    var config = try testConfig(
        \\{"formatVersion": 9, "notifications": {"typeConfigs": {"MiningStopped": {"enabled": false}}}}
    );
    defer config.deinit();

    try testing.expect(config.tracksMining());
    config.notifications.type_configs.map.getPtr(.mining_idle).enabled = false;
    try testing.expect(!config.tracksMining());
}

test "the combat tracker runs for Taking Damage, Attacked by Player or Stopped Shooting with no DPS shown" {
    var config = try testConfig(
        \\{"formatVersion": 9, "notifications": {"typeConfigs": {"TakingDamage": {"enabled": false}}}}
    );
    defer config.deinit();

    try testing.expect(!config.tracksCombat());
    config.notifications.type_configs.map.getPtr(.stopped_shooting).enabled = true;
    try testing.expect(config.tracksCombat());
    try testing.expect(!config.showsDps(.thumbnails) and !config.showsDps(.client_list));
    config.notifications.type_configs.map.getPtr(.stopped_shooting).enabled = false;
    config.notifications.type_configs.map.getPtr(.attacked_by_player).enabled = true;
    try testing.expect(config.tracksCombat());
    config.notifications.type_configs.map.getPtr(.attacked_by_player).enabled = false;
    config.notifications.type_configs.map.getPtr(.taking_damage).enabled = true;
    try testing.expect(config.tracksCombat());
    config.notifications.enabled = false;
    try testing.expect(!config.tracksCombat());
}

test "an alert type given in part keeps its own defaults for the fields left out" {
    var config = try testConfig(
        \\{"formatVersion": 9, "notifications": {"typeConfigs": {"CycleExclusion": {"customText": "Out"}}}}
    );
    defer config.deinit();

    const type_config = config.notifications.alertFor(.cycle_exclusion);
    try testing.expectEqualStrings("Out", type_config.custom_text orelse "");
    try testing.expectEqual(0, type_config.throttle_ms);
    try testing.expectEqual(3000, type_config.duration_ms);
}

test "a text style given in part keeps its own text's defaults for the fields left out" {
    var config = try testConfig(
        \\{"formatVersion": 10, "thumbnail": {"combatText": {"outgoing": {"style": {"fontSize": 14}}}}}
    );
    defer config.deinit();

    const outgoing = config.thumbnail.combat_text.outgoing;
    try testing.expectEqual(14, outgoing.style.font_size);
    try testing.expectEqual(29, outgoing.style.offset_y);
    try testing.expectEqual(activity.OUTGOING_COLOR, outgoing.color);
}

test "a profile's saved names load and save back unchanged, the space direction's underscores included" {
    var config = try testConfig(
        \\{"formatVersion": 9, "mining": {"m3RateUnit": "Minute"}, "travel": {"windowSeconds": 45},
        \\"thumbnailSpaces": [{"name": "Everyone", "direction": "ColumnFirst_TTB_LTR"}]}
    );
    defer config.deinit();

    try testing.expectEqual(RateUnit.minute, config.mining.m3_rate_unit);
    try testing.expectEqual(45, config.travel.window_seconds);
    const json = try config.toJsonString(testing.allocator);
    defer testing.allocator.free(json);
    try testing.expect(std.mem.find(u8, json, "\"m3RateUnit\": \"Minute\"") != null);
    try testing.expect(std.mem.find(u8, json, "\"windowSeconds\": 45") != null);
    try testing.expect(std.mem.find(u8, json, "\"direction\": \"ColumnFirst_TTB_LTR\"") != null);
}

test "findOrCreateCharacter returns an existing character rather than adding another" {
    var config: Config = try .defaultsWithProfile(testing.allocator, "Test");
    defer config.deinit();

    (try config.findOrCreateCharacter("Alpha")).opacity = 100;
    const again = try config.findOrCreateCharacter("Alpha");
    try testing.expectEqual(100, again.opacity);
    try testing.expectEqual(1, config.characters.items.len);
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

test "while names are hidden, a character shows its stand-in over its display name, in its labels and in text" {
    var config = try testConfig(
        \\{"characters": [{"name": "Alpha", "displayName": "Main"}]}
    );
    defer config.deinit();
    var book: name_book_mod.NameBook = .{};
    defer book.deinit(testing.allocator);
    try book.add(testing.allocator, "Alpha");
    var buffer: [64]u8 = undefined;
    try testing.expectEqualStrings("Main", config.displayName("Alpha"));
    try testing.expectEqualStrings("Invite from Alpha", config.withHiddenNames("Invite from Alpha", &buffer));

    config.name_book = &book;
    try testing.expectEqualStrings("Pilot 1", config.displayName("Alpha"));
    try testing.expectEqualStrings("Pilot 1", config.shownName("Alpha"));
    try testing.expectEqualStrings("Bravo", config.shownName("Bravo"));
    try testing.expectEqualStrings("Invite from Pilot 1", config.withHiddenNames("Invite from Alpha", &buffer));
}
