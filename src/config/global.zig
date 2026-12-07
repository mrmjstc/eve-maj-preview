//! Settings shared by every profile (`profiles/global.settings.json`).
const std = @import("std");
const win32 = @import("../platform/win32.zig");
const wire = @import("wire.zig");
const key_list = @import("key_list.zig");
const files = @import("files.zig");
const ranges_mod = @import("ranges.zig");
const readable = @import("readable.zig");
const migrate = @import("migrate.zig");
const types = @import("types.zig");
const chatlog_mod = @import("chatlog.zig");
const ores = @import("../activity/ores.zig");
const atomic_file = @import("../util/atomic_file.zig");
const log = @import("../log.zig");

const KeyList = key_list.KeyList;
const ChatlogConfig = chatlog_mod.ChatlogConfig;
const slog = log.Scoped("config");

/// An unreadable file is kept as `<file>.<unix seconds>.bak`: not ".json", which would list it as a profile.
const UNREADABLE_BACKUP_EXTENSION = ".bak";
/// Room for the file's name, an i64 and the extension, so formatting it can't fail.
const BACKUP_PATH_SIZE = files.GLOBAL_SETTINGS_FILE.len + 32;
/// Ties the token's encryption to this app, so a tool unprotecting blobs without entropy can't read it.
const TOKEN_ENTROPY = "EVE-Maj Preview evestarsToken";

/// Only the price is saved; the rest comes from ores.CATALOG.
pub const OrePriceConfig = struct {
    name: []const u8 = "",
    price: f64 = 0,

    pub const ranges = .{
        // Far above any real price, but finite so the dialog's JSON can carry it.
        .price = .{ 0, 1e12 },
    };

    pub fn validate(self: *OrePriceConfig) void {
        ranges_mod.clamp(OrePriceConfig, self);
    }

    pub const Wire = wire.Wire(OrePriceConfig);
};

pub const ProfileSwitchHotkeyConfig = struct {
    hotkey: KeyList = .empty,
    target_profile: []const u8 = "",

    pub const Wire = wire.Wire(ProfileSwitchHotkeyConfig);
};

/// Matched by executable name at press time.
pub const AppHotkeyConfig = struct {
    hotkey: KeyList = .empty,
    executable_name: []const u8 = "",

    pub const Wire = wire.Wire(AppHotkeyConfig);
};

/// With upload_clipboard, the clipboard is POSTed as a paste first (see paste_upload.zig).
pub const UrlHotkeyConfig = struct {
    hotkey: KeyList = .empty,
    url: []const u8 = "",
    upload_clipboard: bool = false,

    pub const Wire = wire.Wire(UrlHotkeyConfig);
};

/// Each off by default, since any web page can open a protocol link.
pub const ProtocolLinksConfig = struct {
    allow_close_all: bool = false,
    allow_close_active: bool = false,
    allow_close_group: bool = false,
    allow_exit_app: bool = false,

    pub const Wire = wire.Wire(ProtocolLinksConfig);
};

/// Here rather than in a profile, since it's about the PC; each off by default.
pub const CpuPriorityConfig = struct {
    raise_focused_client: bool = false,
    lower_background_clients: bool = false,
    background_efficiency_mode: bool = false,

    pub const Wire = wire.Wire(CpuPriorityConfig);
};

const LoadOutcome = enum { loaded, missing, unreadable, malformed };

/// What GlobalConfig.load found, which finishLoading reports once the log level is set.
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
};

pub const GlobalConfig = struct {
    allocator: std.mem.Allocator,
    last_used_profile: []const u8 = files.DEFAULT_PROFILE,
    log_level: log.LogLevel = .err,
    language: types.Language = .en,
    chatlog: ChatlogConfig = .{},
    hotkey_next_profile: KeyList = .empty,
    hotkey_previous_profile: KeyList = .empty,
    hotkey_cycle_all_clients_forward: KeyList = .empty,
    hotkey_cycle_all_clients_backward: KeyList = .empty,
    cycle_all_clients_respect_exclusions: bool = false,
    hotkey_cycle_not_logged_in_forward: KeyList = .empty,
    hotkey_cycle_not_logged_in_backward: KeyList = .empty,
    hotkey_return_to_last_app: KeyList = .empty,
    hotkey_cycle_apps_forward: KeyList = .empty,
    hotkey_cycle_apps_backward: KeyList = .empty,
    profile_switch_hotkeys: std.ArrayList(ProfileSwitchHotkeyConfig) = .empty,
    app_hotkeys: std.ArrayList(AppHotkeyConfig) = .empty,
    url_hotkeys: std.ArrayList(UrlHotkeyConfig) = .empty,
    disable_update_checks: bool = false,
    /// Installs what the startup check finds before the app starts; does nothing while disable_update_checks is set.
    auto_update: bool = false,
    update_channel: types.UpdateChannel = .stable,
    run_on_startup: bool = false,
    auto_register_protocol: bool = true,
    protocol_links: ProtocolLinksConfig = .{},
    cpu_priority: CpuPriorityConfig = .{},
    always_on_top: bool = true,
    advanced_mode: bool = false,
    move_on_profile_switch: bool = false,
    ore_table: std.ArrayList(OrePriceConfig) = .empty,
    ore_price_refresh: types.OrePriceRefresh = .never,
    /// Unix seconds of the last successful price fetch, or 0 if never.
    ore_prices_fetched_at_seconds: i64 = 0,
    evestars_enabled: bool = true,
    /// Here rather than in a profile, since profiles get shared; never logged, and saved only as evestars_token_protected.
    evestars_token: []const u8 = "",
    /// On disk only: evestars_token encrypted to the Windows account (DPAPI), in base64; empty in memory.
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

    pub const runtime_fields = .{ "allocator", "load_report" };

    /// Saved, but changed by the app as it runs rather than by the settings form.
    pub const running_fields = .{ "last_used_profile", "dialog_x", "dialog_y", "last_seen_version", "last_seen_changes", "last_auto_update_version" };

    pub fn validate(self: *GlobalConfig) void {
        ranges_mod.clamp(GlobalConfig, self);
        for (self.ore_table.items) |*entry| entry.validate();
    }

    pub fn deinit(self: *GlobalConfig) void {
        wire.deinit(GlobalConfig, self, self.allocator);
    }

    /// Falls back to defaults on a missing, unreadable or malformed file; logs nothing until finishLoading, since the log level isn't set yet.
    pub fn load(allocator: std.mem.Allocator, io: std.Io) !GlobalConfig {
        const content = files.readSettingsFile(allocator, io, files.GLOBAL_SETTINGS_FILE) catch |err| {
            if (err == error.FileNotFound) return defaults(allocator, .{ .outcome = .missing, .needs_profile_chatlog = true });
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

    /// No global settings file was found, so this is the app's first start here.
    pub fn isFirstRun(self: *const GlobalConfig) bool {
        return self.load_report.outcome == .missing;
    }

    /// Call once the log level is set: logs how loading went, and adopts a profile's Log Monitoring if the file was saved before that setting became global.
    pub fn finishLoading(self: *GlobalConfig, io: std.Io) void {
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
        if (report.chatlog_check_error) |err| slog.warn("Failed to check the global settings for Log Monitoring: {}", .{err});
        if (report.needs_profile_chatlog) self.adoptProfileChatlog(io);
        if (report.token_error) |err| slog.warn("Failed to decrypt the Eve Stars token, which only the Windows account that saved it can read, so it needs entering again: {}", .{err});
        if (report.has_plain_token) {
            if (self.save(io)) {
                slog.info("Encrypted the Eve Stars token in the global settings", .{});
            } else |err| {
                slog.warn("Failed to encrypt the Eve Stars token in the global settings, which still hold it unencrypted: {}", .{err});
            }
        }
        self.chatlog.warnUnreachableDirs(io);
    }

    /// Decrypts evestars_token_protected into evestars_token and empties it; a token the file holds unencrypted wins, as it was typed in by hand.
    fn readProtectedToken(self: *GlobalConfig) void {
        const protected = self.evestars_token_protected;
        if (protected.len == 0) {
            self.load_report.has_plain_token = self.evestars_token.len > 0;
            return;
        }
        defer {
            self.allocator.free(protected);
            self.evestars_token_protected = "";
        }
        if (self.evestars_token.len > 0) {
            self.load_report.has_plain_token = true;
            return;
        }
        self.evestars_token = unprotectToken(self.allocator, protected) catch |err| {
            self.load_report.token_error = err;
            return;
        };
    }

    fn defaults(allocator: std.mem.Allocator, report: LoadReport) !GlobalConfig {
        var settings = try GlobalConfig.fromWire(.{}, allocator);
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
    fn adoptProfileChatlog(self: *GlobalConfig, io: std.Io) void {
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
        const chatlog = ChatlogConfig.fromWire(saved, self.allocator) catch |err| {
            slog.warn("Failed to move Log Monitoring from profile '{s}' into the global settings, trying again next start: {}", .{ self.last_used_profile, err });
            return;
        };
        wire.deinit(ChatlogConfig, &self.chatlog, self.allocator);
        self.chatlog = chatlog;
        self.chatlog.validate();
        self.load_report.needs_profile_chatlog = false;
        slog.info("Moved Log Monitoring from profile '{s}' into the global settings", .{self.last_used_profile});
        self.save(io) catch |err| {
            slog.warn("Failed to save the global settings after moving Log Monitoring into them: {}", .{err});
        };
    }

    fn loadFromJson(allocator: std.mem.Allocator, json_text: []const u8) !GlobalConfig {
        const parsed = try wire.parse(GlobalConfig.Wire, allocator, json_text);
        defer parsed.deinit();
        return GlobalConfig.fromWire(parsed.value, allocator);
    }

    /// Caller owns the returned slice.
    pub fn toJsonString(self: *const GlobalConfig, allocator: std.mem.Allocator) ![]u8 {
        return wire.toJsonAlloc(allocator, self);
    }

    /// Refused while an unreadable file couldn't be moved aside, so it survives until a start that can read it.
    pub fn save(self: *const GlobalConfig, io: std.Io) !void {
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

    pub fn logSettings(self: *const GlobalConfig) void {
        var shown = self.*;
        shown.evestars_token = "";
        wire.logJson(self.allocator, &shown);
    }

    pub fn updateLastUsed(self: *GlobalConfig, io: std.Io, profile_name: []const u8) !void {
        const is_same_profile = self.last_used_profile.len > 0 and std.mem.eql(u8, self.last_used_profile, profile_name);
        if (is_same_profile) return;

        const new_profile = try self.allocator.dupe(u8, profile_name);
        self.allocator.free(self.last_used_profile);
        self.last_used_profile = new_profile;

        try self.save(io);
    }

    /// After profile `old_name` was renamed `new_name`: its switch hotkeys follow it, saved if any did.
    pub fn retargetProfileSwitches(self: *GlobalConfig, io: std.Io, old_name: []const u8, new_name: []const u8) !void {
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
    pub fn setOrePrice(self: *GlobalConfig, name: []const u8, price: f64) !void {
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
        var added: OrePriceConfig = .{ .name = try self.allocator.dupe(u8, name), .price = price };
        errdefer self.allocator.free(added.name);
        added.validate();
        try self.ore_table.append(self.allocator, added);
    }

    /// Copies `version` and `changes`.
    pub fn saveLastSeen(self: *GlobalConfig, io: std.Io, version: []const u8, changes: []const u32) !void {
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
    pub fn saveLastAutoUpdateVersion(self: *GlobalConfig, io: std.Io, tag: []const u8) !void {
        const owned = try self.allocator.dupe(u8, tag);
        self.allocator.free(self.last_auto_update_version);
        self.last_auto_update_version = owned;
        try self.save(io);
    }

    pub fn saveDialogPosition(self: *GlobalConfig, io: std.Io, x: i32, y: i32) !void {
        self.dialog_x = x;
        self.dialog_y = y;
        try self.save(io);
    }

    /// Takes all but running_fields, leaving `edited` holding the old values to free; only while the chatlog worker is stopped.
    pub fn adopt(self: *GlobalConfig, edited: *GlobalConfig) void {
        // Log Monitoring set by hand replaces whatever a profile still had to bring.
        if (!isSameChatlog(&self.chatlog, &edited.chatlog)) self.load_report.needs_profile_chatlog = false;
        inline for (comptime wire.savedFields(GlobalConfig)) |f| {
            if (comptime !isRunningField(f.name)) std.mem.swap(f.type, &@field(self, f.name), &@field(edited, f.name));
        }
    }

    /// Saves the token encrypted, and leaves chatlog out while a profile's is still to be taken, so a move that failed is tried again next start.
    fn savedJson(self: *const GlobalConfig, arena: std.mem.Allocator) ![]const u8 {
        var stored = self.*;
        stored.evestars_token = "";
        stored.evestars_token_protected = try protectToken(arena, self.evestars_token);
        if (self.load_report.needs_profile_chatlog) return wire.toJsonAllocWithout(arena, &stored, &.{"chatlog"});
        return stored.toJsonString(arena);
    }

    fn isRunningField(comptime name: []const u8) bool {
        inline for (running_fields) |running| {
            if (!@hasField(GlobalConfig, running)) @compileError("running_fields names '" ++ running ++ "', which isn't a field");
            if (comptime std.mem.eql(u8, name, running)) return true;
        }
        return false;
    }

    pub const Wire = wire.Wire(GlobalConfig);

    pub fn toWire(self: *const GlobalConfig, allocator: std.mem.Allocator) !Wire {
        return wire.toWireAlloc(GlobalConfig, allocator, self);
    }

    /// The only way a GlobalConfig is built, so its strings are always owned (see updateLastUsed).
    pub fn fromWire(saved: Wire, allocator: std.mem.Allocator) !GlobalConfig {
        var settings: GlobalConfig = .{ .allocator = allocator };
        errdefer settings.deinit();
        try wire.fromWireInto(GlobalConfig, saved, allocator, &settings);
        settings.validate();
        return settings;
    }

    /// Leaves out load_report.
    pub fn clone(self: *const GlobalConfig, allocator: std.mem.Allocator) !GlobalConfig {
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

/// Base64 of the DPAPI blob, in `arena`; empty for no token.
fn protectToken(arena: std.mem.Allocator, token: []const u8) ![]const u8 {
    if (token.len == 0) return "";
    const blob = try win32.protectData(arena, token, TOKEN_ENTROPY);
    const encoder = std.base64.standard.Encoder;
    return encoder.encode(try arena.alloc(u8, encoder.calcSize(blob.len)), blob);
}

/// Caller frees; `text` is evestars_token_protected as saved.
fn unprotectToken(allocator: std.mem.Allocator, text: []const u8) ![]u8 {
    const decoder = std.base64.standard.Decoder;
    const blob = try allocator.alloc(u8, try decoder.calcSizeForSlice(text));
    defer allocator.free(blob);
    try decoder.decode(blob, text);
    return win32.unprotectData(allocator, blob, TOKEN_ENTROPY);
}

/// `<file>.<seconds>.bak` in `buffer`.
fn backupPath(buffer: *[BACKUP_PATH_SIZE]u8, seconds: i64) []const u8 {
    return std.mem.print(buffer, "{s}.{d}{s}", .{ files.GLOBAL_SETTINGS_FILE, seconds, UNREADABLE_BACKUP_EXTENSION }) catch unreachable;
}

fn isSameChatlog(first: *const ChatlogConfig, second: *const ChatlogConfig) bool {
    inline for (comptime wire.savedFields(ChatlogConfig)) |f| {
        const first_value = @field(first, f.name);
        const second_value = @field(second, f.name);
        const is_same = if (f.type == []const u8) std.mem.eql(u8, first_value, second_value) else first_value == second_value;
        if (!is_same) return false;
    }
    return true;
}

/// A profile's own chatlog section, typed; null when it has none.
fn profileChatlog(arena: std.mem.Allocator, content: []const u8) !?ChatlogConfig.Wire {
    const root = try std.json.parseFromSliceLeaky(std.json.Value, arena, content, .{ .duplicate_field_behavior = .use_last });
    var section = migrate.profileChatlog(root) orelse return null;
    if (!readable.dropUnreadable(ChatlogConfig.Wire, arena, &section, null)) return null;
    return try std.json.parseFromValueLeaky(ChatlogConfig.Wire, arena, section, readable.PARSE_OPTIONS);
}

const testing = std.testing;

test "updateLastUsed keeps the new name when the save fails" {
    var settings = try GlobalConfig.defaults(testing.allocator, .{ .move_error = error.AccessDenied });
    defer settings.deinit();
    try testing.expectError(error.UnreadableSettingsKept, settings.updateLastUsed(testing.io, "first"));
    try testing.expectError(error.UnreadableSettingsKept, settings.updateLastUsed(testing.io, "second"));
    try testing.expectEqualStrings("second", settings.last_used_profile);
}

test "saved global settings keep their lowercase log level and language" {
    var settings = try GlobalConfig.loadFromJson(testing.allocator, "{\"logLevel\": \"info\", \"language\": \"de\"}");
    defer settings.deinit();
    try testing.expectEqual(log.LogLevel.info, settings.log_level);
    try testing.expectEqual(types.Language.de, settings.language);
}

test "saved JSON without some fields is the saved JSON less those fields" {
    var settings = try GlobalConfig.loadFromJson(testing.allocator, "{\"logLevel\": \"info\", \"dialogX\": 40}");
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
