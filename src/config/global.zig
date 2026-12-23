//! Settings shared by every profile (`profiles/global.settings.json`).
const std = @import("std");
const secrets = @import("../platform/secrets.zig");
const atomic_file = @import("../platform/atomic_file.zig");
const wire = @import("wire.zig");
const key_list = @import("key_list.zig");
const files = @import("files.zig");
const ranges_mod = @import("ranges.zig");
const readable = @import("readable.zig");
const migrate = @import("migrate.zig");
const types = @import("types.zig");
const chatlog_mod = @import("chatlog.zig");
const monitor_setups_mod = @import("monitor_setups.zig");
const ores = @import("../activity/ores.zig");
const log = @import("../log.zig");

const KeyList = key_list.KeyList;
const SetupId = monitor_setups_mod.SetupId;
const MonitorSetup = monitor_setups_mod.MonitorSetup;
const slog = log.Scoped("config");

/// An unreadable file is kept as `<file>.<unix seconds>.bak`: not ".json", which would list it as a profile.
const UNREADABLE_BACKUP_EXTENSION = ".bak";
/// Room for the file's name, an i64 and the extension, so formatting it can't fail.
const BACKUP_PATH_SIZE = files.GLOBAL_SETTINGS_FILE.len + 32;
/// Ties the token's encryption to this app, so a tool unprotecting blobs without entropy can't read it.
const TOKEN_ENTROPY = "EVE-Maj Preview evestarsToken";

/// Only the price is saved; the rest comes from ores.CATALOG.
pub const OrePrice = struct {
    name: []const u8 = "",
    price: f64 = 0,

    pub const ranges = .{
        // Far above any real price, but finite so the dialog's JSON can carry it.
        .price = .{ 0, 1e12 },
    };

    pub fn validate(self: *OrePrice) void {
        ranges_mod.clamp(OrePrice, self);
    }

    pub const Wire = wire.Wire(OrePrice);
};

pub const ProfileSwitchHotkey = struct {
    hotkey: KeyList = .empty,
    target_profile: []const u8 = "",

    pub const Wire = wire.Wire(ProfileSwitchHotkey);
};

/// Matched by executable name at press time.
pub const AppHotkey = struct {
    hotkey: KeyList = .empty,
    executable_name: []const u8 = "",

    pub const Wire = wire.Wire(AppHotkey);
};

pub const UrlHotkey = struct {
    hotkey: KeyList = .empty,
    url: []const u8 = "",

    pub const Wire = wire.Wire(UrlHotkey);
};

/// Each off by default, since any web page can open a protocol link.
pub const ProtocolLinks = struct {
    allow_close_all: bool = false,
    allow_close_active: bool = false,
    allow_close_group: bool = false,
    allow_exit_app: bool = false,

    pub const Wire = wire.Wire(ProtocolLinks);
};

/// Here rather than in a profile, since it's about the PC; each off by default.
pub const CpuPriority = struct {
    raise_focused_client: bool = false,
    lower_background_clients: bool = false,
    background_efficiency_mode: bool = false,

    pub const Wire = wire.Wire(CpuPriority);
};

const LoadOutcome = enum { loaded, missing, unreadable, malformed };

/// What Global.load found, which finishLoading reports once the log level is set.
const LoadReport = struct {
    outcome: LoadOutcome = .loaded,
    /// Why the file couldn't be read or parsed.
    err: ?anyerror = null,
    /// The Unix seconds in an unreadable file's backup name.
    backup_seconds: i64 = 0,
    /// Why an unreadable file couldn't be moved aside; while set, nothing saves over it.
    move_error: ?anyerror = null,
    /// The file predates shared Log Monitoring, so a profile's is still to be taken.
    needs_profile_chatlog: bool = false,
    /// Why the file couldn't be checked for a chatlog section.
    chatlog_check_error: ?anyerror = null,
    /// Why the saved token couldn't be decrypted, e.g. the file came from another Windows account.
    token_error: ?anyerror = null,
    /// The file held the token unencrypted, so finishLoading saves to encrypt it.
    has_plain_token: bool = false,
    /// The file had no log name key, so load made one, which finishLoading saves.
    has_new_log_name_key: bool = false,
    /// There was no settings file, so the installer's choices were loaded instead.
    has_installer_settings: bool = false,
    /// Why the installer's choices couldn't be read or parsed.
    installer_settings_error: ?anyerror = null,
};

pub const Global = struct {
    allocator: std.mem.Allocator,
    last_used_profile: []const u8 = files.DEFAULT_PROFILE,
    log_level: log.Level = .err,
    hide_names_in_logs: bool = true,
    hide_from_screen_capture: bool = false,
    hide_character_names: bool = false,
    /// Hex key for hidden names' codes in the log, kept so a name's code lasts across starts; never logged.
    log_name_key: []const u8 = "",
    language: types.Language = .en,
    chatlog: chatlog_mod.Chatlog = .{},
    hotkey_next_profile: KeyList = .empty,
    hotkey_previous_profile: KeyList = .empty,
    hotkey_cycle_all_clients_forward: KeyList = .empty,
    hotkey_cycle_all_clients_backward: KeyList = .empty,
    cycle_all_clients_respect_exclusions: bool = false,
    hotkey_previous_client: KeyList = .empty,
    hotkey_cycle_not_logged_in_forward: KeyList = .empty,
    hotkey_cycle_not_logged_in_backward: KeyList = .empty,
    hotkey_return_to_last_app: KeyList = .empty,
    hotkey_cycle_apps_forward: KeyList = .empty,
    hotkey_cycle_apps_backward: KeyList = .empty,
    profile_switch_hotkeys: std.ArrayList(ProfileSwitchHotkey) = .empty,
    app_hotkeys: std.ArrayList(AppHotkey) = .empty,
    url_hotkeys: std.ArrayList(UrlHotkey) = .empty,
    /// Set by default, so the app goes online for updates only once asked to.
    disable_update_checks: bool = true,
    /// Installs what the startup check finds before the app starts; does nothing while disable_update_checks is set.
    auto_update: bool = false,
    update_channel: types.UpdateChannel = .stable,
    run_on_startup: bool = false,
    auto_register_protocol: bool = false,
    protocol_links: ProtocolLinks = .{},
    cpu_priority: CpuPriority = .{},
    always_on_top: bool = true,
    /// Off by default, since it sends character IDs to EVE's image server.
    show_portraits: bool = false,
    advanced_mode: bool = false,
    simple_mode: bool = false,
    move_on_profile_switch: bool = false,
    ore_table: std.ArrayList(OrePrice) = .empty,
    ore_price_refresh: types.OrePriceRefresh = .never,
    /// Unix seconds of the last successful price fetch, or 0 if never.
    ore_prices_fetched_at_seconds: i64 = 0,
    /// Every profile then keeps its places per monitor setup, and they switch with the monitors; see control/monitor_setups.zig.
    remember_places_per_setup: bool = true,
    /// Those seen so far, in that order; never logged, as a monitor's name can hold its owner's.
    monitor_setups: std.ArrayList(MonitorSetup) = .empty,
    evestars_enabled: bool = true,
    /// Here rather than in a profile, since profiles get shared; never logged, and saved only as evestars_token_protected where secrets.IS_ENCRYPTED.
    evestars_token: []const u8 = "",
    /// On disk only: evestars_token as secrets.protect encrypts it, in base64; empty in memory.
    evestars_token_protected: []const u8 = "",
    dialog_x: ?i32 = null,
    dialog_y: ?i32 = null,
    /// The version that last opened the configuration window, so the first to open it after an update shows What's New; empty before any did.
    last_seen_version: []const u8 = "",
    /// Fingerprints of the changelog's Unreleased lines in last_seen_version, so What's New leaves them out next time.
    last_seen_changes: std.ArrayList(u32) = .empty,
    /// The release tag Auto-Update last restarted into; if it's offered again, the install didn't take, so it isn't retried at startup.
    last_auto_update_version: []const u8 = "",
    load_report: LoadReport = .{},
    /// Set by the app; read it through currentSetup.
    setup_in_use: ?SetupId = null,

    pub const runtime_fields = .{ "allocator", "load_report", "setup_in_use" };

    /// Saved, but changed by the app as it runs rather than by the settings form.
    pub const running_fields = .{ "last_used_profile", "log_name_key", "dialog_x", "dialog_y", "last_seen_version", "last_seen_changes", "last_auto_update_version" };

    pub fn validate(self: *Global) void {
        ranges_mod.clamp(Global, self);
        for (self.ore_table.items) |*entry| entry.validate();
        for (self.monitor_setups.items) |*setup| setup.validate();
    }

    pub fn deinit(self: *Global) void {
        wire.deinit(Global, self, self.allocator);
    }

    /// Falls back to defaults on a missing, unreadable or malformed file, which finishLoading logs once the log level is set.
    pub fn load(allocator: std.mem.Allocator, io: std.Io) !Global {
        var settings = try read(allocator, io);
        errdefer settings.deinit();
        if (settings.logNameKey() == null) try settings.makeLogNameKey(io);
        // Profiles hide their names as they load, which is after finishLoading logs this one.
        files.hideProfileName(settings.last_used_profile);
        return settings;
    }

    /// The key for log.setNameKey; null if the file had none, or a damaged one.
    pub fn logNameKey(self: *const Global) ?log.NameKey {
        var key: log.NameKey = undefined;
        if (self.log_name_key.len != key.len * 2) return null;
        _ = std.fmt.hexToBytes(&key, self.log_name_key) catch |err| {
            slog.warn("Failed to read the saved log name key, so a new one is made: {}", .{err});
            return null;
        };
        return key;
    }

    fn read(allocator: std.mem.Allocator, io: std.Io) !Global {
        const content = files.readSettingsFile(allocator, io, files.GLOBAL_SETTINGS_FILE) catch |err| {
            if (err == error.FileNotFound) return firstRunSettings(allocator, io);
            return defaults(allocator, keepUnreadable(io, .unreadable, err));
        };
        defer allocator.free(content);

        var settings = loadFromJson(allocator, content) catch |err| return defaults(allocator, keepUnreadable(io, .malformed, err));
        settings.readProtectedToken();
        const has_chatlog = hasChatlog(allocator, content) catch |err| blk: {
            settings.load_report.chatlog_check_error = err;
            // True keeps what loaded rather than overwriting it from a profile.
            break :blk true;
        };
        settings.load_report.needs_profile_chatlog = !has_chatlog;
        return settings;
    }

    /// The monitor setup in use, whose `setup` stays the same across starts and renames; null while places aren't kept per setup, or before any monitor was found. On the running settings only, as the configuration window's draft doesn't know.
    pub fn currentSetup(self: *const Global) ?*const MonitorSetup {
        const index = monitor_setups_mod.indexOf(self.monitor_setups.items, self.setup_in_use orelse return null) orelse return null;
        return &self.monitor_setups.items[index];
    }

    /// Adds a setup seen for the first time, named after its monitors, with the game's monitor of the known one closest to it; false if it's known.
    pub fn addSetup(self: *Global, description: monitor_setups_mod.Description) !bool {
        if (monitor_setups_mod.indexOf(self.monitor_setups.items, description.setup) != null) return false;
        var arena: std.heap.ArenaAllocator = .init(self.allocator);
        defer arena.deinit();
        const name = try monitor_setups_mod.freeName(arena.allocator(), self.monitor_setups.items, description.name);
        const like = try monitor_setups_mod.gameSetupLike(arena.allocator(), self.monitor_setups.items, description.monitors);
        var added = try wire.decode(MonitorSetup, .{
            .setup = description.setup,
            .name = name,
            .monitors = description.monitors,
            .gameMonitor = if (like) |known| known.game_monitor else "",
            .gameUiScalePercent = if (like) |known| known.game_ui_scale_percent else 0,
        }, self.allocator);
        errdefer wire.free(MonitorSetup, &added, self.allocator);
        try self.monitor_setups.append(self.allocator, added);
        return true;
    }

    /// All off in Simple Mode, which hides it, though cpu_priority stays saved.
    pub fn cpuPriorityInEffect(self: *const Global) CpuPriority {
        return if (self.simple_mode) .{} else self.cpu_priority;
    }

    /// Simple Mode hides the game logs, so it doesn't read them either.
    pub fn readsGameLogs(self: *const Global) bool {
        return self.chatlog.enabled and !self.simple_mode;
    }

    /// No global settings file was found, so this is the app's first start here.
    pub fn isFirstRun(self: *const Global) bool {
        return self.load_report.outcome == .missing;
    }

    /// Call once the log level is set: logs how loading went, and adopts a profile's Log Monitoring if the file was saved before that setting became global.
    pub fn finishLoading(self: *Global, io: std.Io) void {
        const report = &self.load_report;
        switch (report.outcome) {
            .loaded => slog.info("Loaded global settings: last profile = {s}", .{self.last_used_profile}),
            .missing => slog.debug("No global settings file, using defaults", .{}),
            .unreadable => slog.err("Failed to read global settings file, using defaults: {?}", .{report.err}),
            .malformed => slog.warn("Failed to parse global settings file, using defaults: {?}", .{report.err}),
        }
        switch (report.outcome) {
            .loaded, .missing => {},
            .unreadable, .malformed => {
                var path_buffer: [BACKUP_PATH_SIZE]u8 = undefined;
                const backup_path = backupPath(&path_buffer, report.backup_seconds);
                if (report.move_error) |err| {
                    slog.err("Failed to move the unreadable global settings to '{s}', so nothing saves over them until the next start: {}", .{ backup_path, err });
                } else {
                    slog.info("Kept the unreadable global settings as '{s}'", .{backup_path});
                }
            },
        }
        if (report.has_installer_settings) slog.info("Started from the installer's settings in '{s}'", .{files.INSTALLER_SETTINGS_FILE});
        if (report.installer_settings_error) |err| slog.warn("Failed to read the installer's settings in '{s}', using defaults: {}", .{ files.INSTALLER_SETTINGS_FILE, err });
        if (report.chatlog_check_error) |err| slog.warn("Failed to check the global settings for Log Monitoring: {}", .{err});
        if (report.needs_profile_chatlog) self.adoptProfileChatlog(io);
        if (report.token_error) |err| slog.warn("Failed to decrypt the Eve Stars token, which only the Windows account that saved it can read, so it needs entering again: {}", .{err});
        if (report.has_plain_token) {
            if (self.save(io)) {
                slog.info("Encrypted the Eve Stars token in the global settings", .{});
            } else |err| {
                slog.warn("Failed to encrypt the Eve Stars token in the global settings, which still hold it unencrypted: {}", .{err});
            }
        } else if (report.has_new_log_name_key) {
            // Saving the token above has written the key already.
            self.save(io) catch |err| {
                slog.warn("Failed to save the new log name key, so names get other codes next start: {}", .{err});
            };
        }
        self.chatlog.warnUnreachableDirs(io);
    }

    /// finishLoading saves it only into a file that loaded, so a first run doesn't create the settings file early.
    fn makeLogNameKey(self: *Global, io: std.Io) !void {
        var key: log.NameKey = undefined;
        io.random(&key);
        const hex = std.fmt.bytesToHex(key, .upper);
        const owned = try self.allocator.dupe(u8, &hex);
        self.allocator.free(self.log_name_key);
        self.log_name_key = owned;
        self.load_report.has_new_log_name_key = self.load_report.outcome == .loaded;
    }

    /// Decrypts evestars_token_protected into evestars_token and empties it; a token the file holds unencrypted wins, as it was typed in by hand.
    fn readProtectedToken(self: *Global) void {
        const protected = self.evestars_token_protected;
        if (protected.len == 0) {
            self.load_report.has_plain_token = secrets.IS_ENCRYPTED and self.evestars_token.len > 0;
            return;
        }
        defer {
            self.allocator.free(protected);
            self.evestars_token_protected = "";
        }
        if (self.evestars_token.len > 0) {
            self.load_report.has_plain_token = secrets.IS_ENCRYPTED;
            return;
        }
        if (!secrets.IS_ENCRYPTED) {
            self.load_report.token_error = error.MissingEncryption;
            return;
        }
        self.evestars_token = unprotectToken(self.allocator, protected) catch |err| {
            self.load_report.token_error = err;
            return;
        };
    }

    /// The installer's choices if it left any, else the defaults; the settings file stays missing, so this is still a first run.
    fn firstRunSettings(allocator: std.mem.Allocator, io: std.Io) !Global {
        var report: LoadReport = .{ .outcome = .missing, .needs_profile_chatlog = true };
        const content = files.readSettingsFile(allocator, io, files.INSTALLER_SETTINGS_FILE) catch |err| {
            if (err != error.FileNotFound) report.installer_settings_error = err;
            return defaults(allocator, report);
        };
        defer allocator.free(content);
        var settings = loadFromJson(allocator, content) catch |err| {
            report.installer_settings_error = err;
            return defaults(allocator, report);
        };
        report.has_installer_settings = true;
        settings.load_report = report;
        return settings;
    }

    fn defaults(allocator: std.mem.Allocator, report: LoadReport) !Global {
        var settings: Global = try .fromWire(.{}, allocator);
        settings.load_report = report;
        return settings;
    }

    /// Moved aside rather than deleted, since running on defaults saves over it; one that won't move stays, and saves refuse to replace it.
    fn keepUnreadable(io: std.Io, outcome: LoadOutcome, err: anyerror) LoadReport {
        var report: LoadReport = .{
            .outcome = outcome,
            .err = err,
            .backup_seconds = std.Io.Clock.real.now(io).toSeconds(),
            .needs_profile_chatlog = true,
        };
        var path_buffer: [BACKUP_PATH_SIZE]u8 = undefined;
        const cwd = std.Io.Dir.cwd();
        cwd.rename(files.GLOBAL_SETTINGS_FILE, cwd, backupPath(&path_buffer, report.backup_seconds), io) catch |move_err| {
            report.move_error = move_err;
            // Taking a profile's Log Monitoring saves, which mustn't replace the kept file.
            report.needs_profile_chatlog = false;
        };
        return report;
    }

    /// Log Monitoring was a profile setting before it was shared, so the last-run profile's is adopted; tried each start until taken or found missing.
    fn adoptProfileChatlog(self: *Global, io: std.Io) void {
        var arena_state: std.heap.ArenaAllocator = .init(self.allocator);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const path = std.Io.Dir.path.join(arena, &.{ files.PROFILES_DIR, self.last_used_profile }) catch |err| {
            slog.warn("Failed to move Log Monitoring from profile '{s}' into the global settings, trying again next start: {}", .{ self.last_used_profile, err });
            return;
        };
        const content = files.readSettingsFile(arena, io, path) catch |err| {
            if (err == error.FileNotFound) {
                // A first run has no profile yet, so the defaults stand.
                self.load_report.needs_profile_chatlog = false;
                return;
            }
            slog.warn("Failed to move Log Monitoring from profile '{s}' into the global settings, trying again next start: {}", .{ self.last_used_profile, err });
            return;
        };
        const saved = profileChatlog(arena, content) catch |err| {
            slog.warn("Failed to move Log Monitoring from profile '{s}' into the global settings, trying again next start: {}", .{ self.last_used_profile, err });
            return;
        } orelse {
            self.load_report.needs_profile_chatlog = false;
            return;
        };
        const chatlog = chatlog_mod.Chatlog.fromWire(saved, self.allocator) catch |err| {
            slog.warn("Failed to move Log Monitoring from profile '{s}' into the global settings, trying again next start: {}", .{ self.last_used_profile, err });
            return;
        };
        wire.deinit(chatlog_mod.Chatlog, &self.chatlog, self.allocator);
        self.chatlog = chatlog;
        self.chatlog.validate();
        self.load_report.needs_profile_chatlog = false;
        slog.info("Moved Log Monitoring from profile '{s}' into the global settings", .{self.last_used_profile});
        self.save(io) catch |err| {
            slog.warn("Failed to save the global settings after moving Log Monitoring into them: {}", .{err});
        };
    }

    fn loadFromJson(allocator: std.mem.Allocator, json_text: []const u8) !Global {
        const parsed = try wire.parse(Global.Wire, allocator, json_text);
        defer parsed.deinit();
        return .fromWire(parsed.value, allocator);
    }

    /// Caller owns the returned slice.
    pub fn toJsonString(self: *const Global, allocator: std.mem.Allocator) ![]u8 {
        return wire.toJsonAlloc(allocator, self);
    }

    /// Refused while an unreadable file couldn't be moved aside, so it survives until a start that can read it.
    pub fn save(self: *const Global, io: std.Io) !void {
        if (self.load_report.move_error != null) {
            slog.warn("Failed to save the global settings: the unreadable file they'd replace is kept until the next start", .{});
            return error.UnreadableSettingsKept;
        }
        var arena_state: std.heap.ArenaAllocator = .init(self.allocator);
        defer arena_state.deinit();
        const json = try self.savedJson(arena_state.allocator());
        if (json.len >= files.MAX_CONFIG_FILE_SIZE) return error.SettingsTooLarge;
        try atomic_file.write(self.allocator, io, files.GLOBAL_SETTINGS_FILE, json);

        slog.debug("Saved global settings", .{});
    }

    pub fn logSettings(self: *const Global) void {
        var shown = self.*;
        shown.evestars_token = "";
        shown.log_name_key = "";
        shown.monitor_setups = .empty;
        wire.logJson(self.allocator, &shown);
    }

    pub fn updateLastUsed(self: *Global, io: std.Io, profile_name: []const u8) !void {
        const is_same_profile = self.last_used_profile.len > 0 and std.mem.eql(u8, self.last_used_profile, profile_name);
        if (is_same_profile) return;

        const new_profile = try self.allocator.dupe(u8, profile_name);
        self.allocator.free(self.last_used_profile);
        self.last_used_profile = new_profile;

        try self.save(io);
    }

    /// After profile `old_name` was renamed `new_name`: its switch hotkeys follow it, saved if any did.
    pub fn retargetProfileSwitches(self: *Global, io: std.Io, old_name: []const u8, new_name: []const u8) !void {
        var is_changed = false;
        for (self.profile_switch_hotkeys.items) |*entry| {
            if (!std.mem.eql(u8, entry.target_profile, old_name)) continue;
            const owned = try self.allocator.dupe(u8, new_name);
            self.allocator.free(entry.target_profile);
            entry.target_profile = owned;
            is_changed = true;
        }
        if (is_changed) try self.save(io);
    }

    /// Kept only where it differs from ores.CATALOG's, copying `name`; only while the chatlog worker is stopped.
    pub fn setOrePrice(self: *Global, name: []const u8, price: f64) !void {
        for (self.ore_table.items) |*override| {
            if (std.mem.eql(u8, override.name, name)) {
                override.price = price;
                override.validate();
                return;
            }
        }
        if (ores.find(&ores.CATALOG, name, true)) |entry| {
            if (entry.price == price) return;
        }
        var added: OrePrice = .{ .name = try self.allocator.dupe(u8, name), .price = price };
        errdefer self.allocator.free(added.name);
        added.validate();
        try self.ore_table.append(self.allocator, added);
    }

    /// Copies `version` and `changes`.
    pub fn saveLastSeen(self: *Global, io: std.Io, version: []const u8, changes: []const u32) !void {
        const owned = try self.allocator.dupe(u8, version);
        errdefer self.allocator.free(owned);
        try self.last_seen_changes.ensureTotalCapacity(self.allocator, changes.len);
        self.allocator.free(self.last_seen_version);
        self.last_seen_version = owned;
        self.last_seen_changes.clearRetainingCapacity();
        self.last_seen_changes.appendSliceAssumeCapacity(changes);
        try self.save(io);
    }

    /// Copies `tag`.
    pub fn saveLastAutoUpdateVersion(self: *Global, io: std.Io, tag: []const u8) !void {
        const owned = try self.allocator.dupe(u8, tag);
        self.allocator.free(self.last_auto_update_version);
        self.last_auto_update_version = owned;
        try self.save(io);
    }

    pub fn saveDialogPosition(self: *Global, io: std.Io, x: i32, y: i32) !void {
        self.dialog_x = x;
        self.dialog_y = y;
        try self.save(io);
    }

    /// Takes all but running_fields, leaving `edited` holding the old values to free; only while the chatlog worker is stopped.
    pub fn adopt(self: *Global, edited: *Global) void {
        // Log Monitoring set by hand replaces whatever a profile still had to bring.
        if (!isSameChatlog(&self.chatlog, &edited.chatlog)) self.load_report.needs_profile_chatlog = false;
        inline for (comptime wire.savedFields(Global)) |f| {
            if (comptime !isRunningField(f.name)) std.mem.swap(f.type, &@field(self, f.name), &@field(edited, f.name));
        }
    }

    /// Encrypts the token where secrets.IS_ENCRYPTED; leaves chatlog out until a profile's is taken, so a failed move is retried.
    fn savedJson(self: *const Global, arena: std.mem.Allocator) ![]const u8 {
        var stored = self.*;
        if (secrets.IS_ENCRYPTED) {
            stored.evestars_token = "";
            stored.evestars_token_protected = try protectToken(arena, self.evestars_token);
        }
        if (self.load_report.needs_profile_chatlog) return wire.toJsonAllocWithout(arena, &stored, &.{"chatlog"});
        return stored.toJsonString(arena);
    }

    fn isRunningField(comptime name: []const u8) bool {
        // Comparing every field's name with every running field's, byte by byte, runs past the default.
        @setEvalBranchQuota(10_000);
        inline for (running_fields) |running| {
            if (!@hasField(Global, running)) @compileError("running_fields names '" ++ running ++ "', which isn't a field");
            if (comptime std.mem.eql(u8, name, running)) return true;
        }
        return false;
    }

    pub const Wire = wire.Wire(Global);

    pub fn toWire(self: *const Global, allocator: std.mem.Allocator) !Wire {
        return wire.toWireAlloc(Global, allocator, self);
    }

    /// The only way a Global is built, so its strings are always owned (see updateLastUsed).
    pub fn fromWire(saved: Wire, allocator: std.mem.Allocator) !Global {
        var settings: Global = .{ .allocator = allocator };
        errdefer settings.deinit();
        try wire.fromWireInto(Global, saved, allocator, &settings);
        settings.validate();
        return settings;
    }

    /// Leaves out load_report.
    pub fn clone(self: *const Global, allocator: std.mem.Allocator) !Global {
        var arena: std.heap.ArenaAllocator = .init(allocator);
        defer arena.deinit();
        return fromWire(try self.toWire(arena.allocator()), allocator);
    }
};

/// True when the global settings file's JSON has the shared chatlog section.
fn hasChatlog(allocator: std.mem.Allocator, content: []const u8) !bool {
    const parsed = try std.json.parseFromSlice(std.json.Value, allocator, content, .{ .duplicate_field_behavior = .use_last });
    defer parsed.deinit();
    return migrate.hasSharedChatlog(parsed.value);
}

/// Base64 of secrets.protect's blob, in `arena`; empty for no token.
fn protectToken(arena: std.mem.Allocator, token: []const u8) ![]const u8 {
    if (token.len == 0) return "";
    const blob = try secrets.protect(arena, token, TOKEN_ENTROPY);
    const encoder = std.base64.standard.Encoder;
    return encoder.encode(try arena.alloc(u8, encoder.calcSize(blob.len)), blob);
}

/// Caller frees; `text` is evestars_token_protected as saved.
fn unprotectToken(allocator: std.mem.Allocator, text: []const u8) ![]u8 {
    const decoder = std.base64.standard.Decoder;
    const blob = try allocator.alloc(u8, try decoder.calcSizeForSlice(text));
    defer allocator.free(blob);
    try decoder.decode(blob, text);
    return secrets.unprotect(allocator, blob, TOKEN_ENTROPY);
}

/// `<file>.<seconds>.bak` in `buffer`.
fn backupPath(buffer: *[BACKUP_PATH_SIZE]u8, seconds: i64) []const u8 {
    return std.mem.print(buffer, "{s}.{d}{s}", .{ files.GLOBAL_SETTINGS_FILE, seconds, UNREADABLE_BACKUP_EXTENSION }) catch unreachable;
}

fn isSameChatlog(first: *const chatlog_mod.Chatlog, second: *const chatlog_mod.Chatlog) bool {
    inline for (comptime wire.savedFields(chatlog_mod.Chatlog)) |f| {
        const first_value = @field(first, f.name);
        const second_value = @field(second, f.name);
        const is_same = if (f.type == []const u8) std.mem.eql(u8, first_value, second_value) else first_value == second_value;
        if (!is_same) return false;
    }
    return true;
}

/// A profile's own chatlog section, typed; null when it has none.
fn profileChatlog(arena: std.mem.Allocator, content: []const u8) !?chatlog_mod.Chatlog.Wire {
    const root = try std.json.parseFromSliceLeaky(std.json.Value, arena, content, .{ .duplicate_field_behavior = .use_last });
    var section = migrate.profileChatlog(root) orelse return null;
    if (!readable.dropUnreadable(chatlog_mod.Chatlog.Wire, arena, &section, null)) return null;
    return try std.json.parseFromValueLeaky(chatlog_mod.Chatlog.Wire, arena, section, readable.PARSE_OPTIONS);
}

const testing = std.testing;

test "updateLastUsed keeps the new name when the save fails" {
    var settings: Global = try .defaults(testing.allocator, .{ .move_error = error.AccessDenied });
    defer settings.deinit();
    try testing.expectError(error.UnreadableSettingsKept, settings.updateLastUsed(testing.io, "first"));
    try testing.expectError(error.UnreadableSettingsKept, settings.updateLastUsed(testing.io, "second"));
    try testing.expectEqualStrings("second", settings.last_used_profile);
}

test "saved global settings keep their lowercase log level and language" {
    var settings: Global = try .loadFromJson(testing.allocator, "{\"logLevel\": \"info\", \"language\": \"de\"}");
    defer settings.deinit();
    try testing.expectEqual(log.Level.info, settings.log_level);
    try testing.expectEqual(types.Language.de, settings.language);
}

test "the installer's settings file sets its two update choices and leaves the rest at their defaults" {
    var settings: Global = try .loadFromJson(testing.allocator, "{\"disableUpdateChecks\": false, \"autoUpdate\": true}");
    defer settings.deinit();
    try testing.expect(!settings.disable_update_checks);
    try testing.expect(settings.auto_update);
    try testing.expect(!settings.show_portraits);
    try testing.expectEqual(types.UpdateChannel.stable, settings.update_channel);
}

test "a monitor setup is added once, under a free name, and found while in use" {
    var settings: Global = try .loadFromJson(testing.allocator, "{\"monitorSetups\": [{\"setup\": \"0000000000000001\", \"name\": \"Desk\"}]}");
    defer settings.deinit();
    const seen: monitor_setups_mod.Description = .{ .setup = .{ .value = 2 }, .name = "Desk", .monitors = &.{"NEC 1920x1200"} };
    try testing.expect(try settings.addSetup(seen));
    try testing.expect(!try settings.addSetup(seen));
    try testing.expectEqual(null, settings.currentSetup());
    settings.setup_in_use = seen.setup;
    try testing.expectEqualStrings("Desk 2", settings.currentSetup().?.name);
    try testing.expectEqualStrings("NEC 1920x1200", settings.currentSetup().?.monitors.items[0]);
}

test "saved JSON without some fields is the saved JSON less those fields" {
    var settings: Global = try .loadFromJson(testing.allocator, "{\"logLevel\": \"info\", \"dialogX\": 40}");
    defer settings.deinit();
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var full = try std.json.parseFromSliceLeaky(std.json.Value, arena, try settings.toJsonString(arena), .{});
    const trimmed = try std.json.parseFromSliceLeaky(std.json.Value, arena, try wire.toJsonAllocWithout(arena, &settings, &.{ "chatlog", "dialog_x" }), .{});
    try testing.expect(full.object.orderedRemove("chatlog"));
    try testing.expect(full.object.orderedRemove("dialogX"));
    try testing.expectEqualStrings(try std.json.Stringify.valueAlloc(arena, full, .{}), try std.json.Stringify.valueAlloc(arena, trimmed, .{}));
}
