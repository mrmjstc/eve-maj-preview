//! What the panels share so they match: ages, when they show and what their redraws hash; no I/O.
const std = @import("std");

/// Fits relativeTime's longest result.
pub const TIME_TEXT_MAX = 24;

/// The panels App keeps for the whole run.
pub const Kind = enum { history, intel, map };

/// What a panel's auto-hide watches, read once a tick.
pub const Presence = struct {
    any_character_logged_in: bool,
    has_several_clients: bool,
    is_eve_focused: bool,
};

/// When a panel shows, given its auto-hide settings and whether the user asked for it anyway.
pub const Visibility = struct {
    /// Shows the panel with no character logged in, once forced or just taken out of the map; cleared when the last character logs out.
    is_forced_visible: bool = false,
    /// Set with is_forced_visible: shows the panel with only one client running, until a second has opened.
    is_one_client_forced: bool = false,
    /// Set by force(): shows the panel while EVE is unfocused, until EVE next has focus.
    is_focus_forced: bool = false,
    /// Last tick's any-character-logged-in, to catch the logout that clears is_forced_visible.
    had_characters: bool = false,
    /// When EVE lost focus, in ms since boot; null while it has it.
    focus_lost_ms: ?u64 = null,

    pub const Conditions = struct {
        hides_without_characters: bool,
        any_character_logged_in: bool,
        hides_with_one_client: bool = false,
        has_several_clients: bool = false,
        hides_without_focus: bool = false,
        hide_delay_ms: u32 = 0,
        now_ms: u64 = 0,
    };

    pub fn allows(self: Visibility, conditions: Conditions) bool {
        if (conditions.hides_without_characters and !conditions.any_character_logged_in and !self.is_forced_visible) return false;
        if (conditions.hides_with_one_client and !conditions.has_several_clients and !self.is_one_client_forced) return false;
        if (!conditions.hides_without_focus or self.is_focus_forced) return true;
        const lost_ms = self.focus_lost_ms orelse return true;
        return conditions.now_ms -| lost_ms < conditions.hide_delay_ms;
    }

    /// `allows` for a wanted panel; `settings` is its section, which has show, hidden, hide_debounce_ms and the hide_when_* settings.
    pub fn allowsFor(self: Visibility, settings: anytype, presence: Presence, now_ms: u64) bool {
        // A panel can be hidden or turned off some time before its window is torn down.
        return isWanted(settings) and self.allows(.{
            .hides_without_characters = settings.hide_when_no_characters,
            .any_character_logged_in = presence.any_character_logged_in,
            .hides_with_one_client = settings.hide_when_one_client,
            .has_several_clients = presence.has_several_clients,
            .hides_without_focus = settings.hide_when_no_eve_focus,
            .hide_delay_ms = settings.hide_debounce_ms,
            .now_ms = now_ms,
        });
    }

    /// The user asked for the panel, so it shows past whatever would hide it, even a hide delay already running.
    pub fn force(self: *Visibility) void {
        self.forceWithoutClients();
        self.is_focus_forced = true;
    }

    /// Shows the panel however few clients or characters there are; losing focus still hides it.
    pub fn forceWithoutClients(self: *Visibility) void {
        self.is_forced_visible = true;
        self.is_one_client_forced = true;
    }

    pub fn release(self: *Visibility) void {
        self.is_forced_visible = false;
        self.is_one_client_forced = false;
        self.is_focus_forced = false;
    }

    /// Per tick.
    pub fn note(self: *Visibility, presence: Presence, now_ms: u64) void {
        if (self.had_characters and !presence.any_character_logged_in) self.is_forced_visible = false;
        self.had_characters = presence.any_character_logged_in;
        if (presence.has_several_clients) self.is_one_client_forced = false;
        if (presence.is_eve_focused) {
            self.focus_lost_ms = null;
            self.is_focus_forced = false;
        } else if (self.focus_lost_ms == null) {
            self.focus_lost_ms = now_ms;
        }
    }
};

/// Whether a panel is turned on and the user hasn't hidden it; `settings` is its section, which has show and hidden.
pub fn isWanted(settings: anytype) bool {
    return settings.show and !settings.hidden;
}

/// How long ago, e.g. "just now", "5m ago" or "2h ago".
pub fn relativeTime(buffer: *[TIME_TEXT_MAX]u8, elapsed_ms: u64) []const u8 {
    const elapsed_seconds = elapsed_ms / std.time.ms_per_s;
    if (elapsed_seconds < std.time.s_per_min) return "just now";
    if (elapsed_seconds < std.time.s_per_hour) return std.mem.print(buffer, "{d}m ago", .{elapsed_seconds / std.time.s_per_min}) catch unreachable;
    return std.mem.print(buffer, "{d}h ago", .{elapsed_seconds / std.time.s_per_hour}) catch unreachable;
}

/// Walked at compile time, so a new setting is hashed without being listed; slices are length-prefixed.
pub fn hashSettings(hasher: *std.hash.Wyhash, value: anytype) void {
    const T = @TypeOf(value);
    switch (@typeInfo(T)) {
        .bool, .int, .float, .@"enum" => hasher.update(std.mem.asBytes(&value)),
        .optional => if (value) |payload| {
            hasher.update(&.{1});
            hashSettings(hasher, payload);
        } else hasher.update(&.{0}),
        .@"struct" => |info| inline for (info.field_names) |name| hashSettings(hasher, @field(value, name)),
        .array => for (value) |item| hashSettings(hasher, item),
        .pointer => |info| {
            if (info.size != .slice) @compileError("hashSettings can't follow a single-item pointer: " ++ @typeName(T));
            hasher.update(std.mem.asBytes(&value.len));
            for (value) |item| hashSettings(hasher, item);
        },
        else => @compileError("hashSettings can't hash " ++ @typeName(T)),
    }
}

const testing = std.testing;
const panels = @import("../config/panels.zig");

const FOCUS_HIDE: Visibility.Conditions = .{
    .hides_without_characters = false,
    .any_character_logged_in = true,
    .hides_without_focus = true,
    .hide_delay_ms = 500,
};

fn focusHideAt(now_ms: u64) Visibility.Conditions {
    var conditions = FOCUS_HIDE;
    conditions.now_ms = now_ms;
    return conditions;
}

fn settingsHash(value: anytype) u64 {
    var hasher: std.hash.Wyhash = .init(0);
    hashSettings(&hasher, value);
    return hasher.final();
}

/// EVE in focus, with a character logged in on each client.
fn playing(has_several_clients: bool) Presence {
    return .{ .any_character_logged_in = true, .has_several_clients = has_several_clients, .is_eve_focused = true };
}

const HashSample = struct {
    name: []const u8 = "Jita",
    other_name: []const u8 = "",
    size: i32 = 12,
    color: ?u32 = null,
    is_shown: bool = true,
    ids: []const u32 = &.{},
};

test "a hidden panel shows while a character is logged in or the tray forces it" {
    var visibility: Visibility = .{};
    try testing.expect(visibility.allows(.{ .hides_without_characters = false, .any_character_logged_in = false }));
    try testing.expect(!visibility.allows(.{ .hides_without_characters = true, .any_character_logged_in = false }));
    try testing.expect(visibility.allows(.{ .hides_without_characters = true, .any_character_logged_in = true }));
    visibility.is_forced_visible = true;
    try testing.expect(visibility.allows(.{ .hides_without_characters = true, .any_character_logged_in = false }));
}

test "the last character logging out ends the tray's override" {
    var visibility: Visibility = .{ .is_forced_visible = true };
    visibility.note(.{ .any_character_logged_in = false, .has_several_clients = false, .is_eve_focused = true }, 0);
    try testing.expect(visibility.is_forced_visible);
    visibility.note(.{ .any_character_logged_in = true, .has_several_clients = false, .is_eve_focused = true }, 0);
    visibility.note(.{ .any_character_logged_in = false, .has_several_clients = false, .is_eve_focused = true }, 0);
    try testing.expect(!visibility.is_forced_visible);
}

test "losing focus hides a panel once the delay has passed, and regaining it shows it" {
    var visibility: Visibility = .{};
    const lost: Presence = .{ .any_character_logged_in = true, .has_several_clients = false, .is_eve_focused = false };
    visibility.note(lost, 1000);
    visibility.note(lost, 1400);
    try testing.expect(visibility.allows(focusHideAt(1400)));
    try testing.expect(!visibility.allows(focusHideAt(1500)));
    visibility.note(.{ .any_character_logged_in = true, .has_several_clients = false, .is_eve_focused = true }, 1600);
    try testing.expect(visibility.allows(focusHideAt(1600)));
}

test "a quick switch restarts the delay" {
    var visibility: Visibility = .{};
    visibility.note(.{ .any_character_logged_in = true, .has_several_clients = false, .is_eve_focused = false }, 1000);
    visibility.note(.{ .any_character_logged_in = true, .has_several_clients = false, .is_eve_focused = true }, 1200);
    visibility.note(.{ .any_character_logged_in = true, .has_several_clients = false, .is_eve_focused = false }, 1400);
    try testing.expect(visibility.allows(focusHideAt(1600)));
}

test "focus doesn't hide a panel with the setting off" {
    var visibility: Visibility = .{};
    visibility.note(.{ .any_character_logged_in = true, .has_several_clients = false, .is_eve_focused = false }, 1000);
    try testing.expect(visibility.allows(.{ .hides_without_characters = false, .any_character_logged_in = true, .now_ms = 9000 }));
}

test "forcing a panel keeps it up until EVE next has focus, then auto-hide resumes" {
    var visibility: Visibility = .{};
    const lost: Presence = .{ .any_character_logged_in = true, .has_several_clients = false, .is_eve_focused = false };
    visibility.note(lost, 1000);
    visibility.force();
    visibility.note(lost, 9000);
    try testing.expect(visibility.allows(focusHideAt(9000)));
    visibility.note(.{ .any_character_logged_in = true, .has_several_clients = false, .is_eve_focused = true }, 9100);
    visibility.note(lost, 9200);
    try testing.expect(!visibility.allows(focusHideAt(9800)));
}

test "a panel turned off or hidden by the user stays hidden, even one the tray had forced" {
    var visibility: Visibility = .{};
    visibility.force();
    var settings: panels.MapPanel = .{ .show = false };
    try testing.expect(!visibility.allowsFor(&settings, playing(true), 0));
    settings.show = true;
    try testing.expect(visibility.allowsFor(&settings, playing(true), 0));
    settings.hidden = true;
    try testing.expect(!visibility.allowsFor(&settings, playing(true), 0));
}

test "allowsFor reads the auto-hide settings of a panel's section" {
    var visibility: Visibility = .{};
    const settings: panels.HistoryPanel = .{ .show = true, .hide_when_no_characters = true, .hide_when_no_eve_focus = true, .hide_debounce_ms = 500 };
    const logged_out: Presence = .{ .any_character_logged_in = false, .has_several_clients = true, .is_eve_focused = true };
    try testing.expect(!visibility.allowsFor(&settings, logged_out, 0));
    visibility.note(.{ .any_character_logged_in = true, .has_several_clients = false, .is_eve_focused = false }, 1000);
    try testing.expect(visibility.allowsFor(&settings, playing(true), 1400));
    try testing.expect(!visibility.allowsFor(&settings, playing(true), 1500));
}

test "a panel hidden with one client running shows once a second opens" {
    const visibility: Visibility = .{};
    var settings: panels.MapPanel = .{ .show = true, .hide_when_one_client = true };
    try testing.expect(!visibility.allowsFor(&settings, playing(false), 0));
    try testing.expect(visibility.allowsFor(&settings, playing(true), 0));
    settings.hide_when_one_client = false;
    try testing.expect(visibility.allowsFor(&settings, playing(false), 0));
}

test "forcing a panel shows it with one client running, through a logout, until a second has opened" {
    var visibility: Visibility = .{};
    const settings: panels.MapPanel = .{ .show = true, .hide_when_one_client = true };
    visibility.force();
    visibility.note(playing(false), 0);
    visibility.note(.{ .any_character_logged_in = false, .has_several_clients = false, .is_eve_focused = true }, 0);
    visibility.note(playing(false), 0);
    try testing.expect(visibility.allowsFor(&settings, playing(false), 0));
    visibility.note(playing(true), 0);
    try testing.expect(!visibility.allowsFor(&settings, playing(false), 0));
}

test "relativeTime rounds down to minutes, then hours" {
    var buffer: [TIME_TEXT_MAX]u8 = undefined;
    try testing.expectEqualStrings("just now", relativeTime(&buffer, 59_999));
    try testing.expectEqualStrings("5m ago", relativeTime(&buffer, 5 * 60_000 + 30_000));
    try testing.expectEqualStrings("2h ago", relativeTime(&buffer, 2 * 3_600_000 + 59 * 60_000));
}

test "every field of a settings section reaches its hash" {
    const base = settingsHash(HashSample{});
    try testing.expect(settingsHash(HashSample{ .name = "Amarr" }) != base);
    try testing.expect(settingsHash(HashSample{ .size = 13 }) != base);
    try testing.expect(settingsHash(HashSample{ .color = 0 }) != base);
    try testing.expect(settingsHash(HashSample{ .is_shown = false }) != base);
    try testing.expect(settingsHash(HashSample{ .ids = &.{1} }) != base);
    try testing.expectEqual(base, settingsHash(HashSample{}));
}

test "moving text from one string to the next changes the settings hash" {
    try testing.expect(settingsHash(HashSample{ .name = "Bob", .other_name = "Bob" }) != settingsHash(HashSample{ .name = "BobBob", .other_name = "" }));
}

test "an unset optional hashes apart from one set to zero" {
    try testing.expect(settingsHash(@as(?u32, null)) != settingsHash(@as(?u32, 0)));
}
