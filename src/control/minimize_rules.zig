//! Whether auto-minimize minimizes a client this tick, decided from facts about it; no I/O.
const std = @import("std");

pub const Settings = struct {
    delay_ms: u64,
    /// With no EVE client focused, spares each monitor's last active client.
    exempts_last_active_on_focus_loss: bool,
};

pub const Client = struct {
    /// False for a window filter's window, which is never minimized.
    is_eve_client: bool,
    is_dragging: bool,
    is_focused: bool,
    was_minimized: bool,
    /// Asked to minimize moments ago and not minimized yet, so asking again would only repeat the request.
    is_minimize_pending: bool,
    /// The character's Exclude from Auto-Minimize setting.
    is_excluded: bool,
    /// Since it was last focused or minimized.
    inactive_ms: u64,
};

/// Where a client is; finding out asks the OS, so it's looked up only for a candidate.
pub const Placement = struct {
    /// On another monitor than the focused EVE client; false while no EVE client has focus.
    is_on_other_monitor: bool,
    /// The last client focused on its monitor; also true when no live client is recorded there.
    is_last_active_on_its_monitor: bool,
};

/// Whether `client` is minimized this tick unless isSpared spares it.
pub fn isCandidate(settings: Settings, client: Client) bool {
    if (!client.is_eve_client or client.is_dragging or client.is_focused or client.was_minimized or client.is_minimize_pending) return false;
    if (client.inactive_ms < settings.delay_ms) return false;
    return !client.is_excluded;
}

/// A monitor's last active client is spared while focus is on another monitor, or outside EVE when the setting asks.
pub fn isSpared(settings: Settings, placement: Placement, is_eve_focused: bool) bool {
    const is_spared_by_focus_loss = settings.exempts_last_active_on_focus_loss and !is_eve_focused;
    return (placement.is_on_other_monitor or is_spared_by_focus_loss) and placement.is_last_active_on_its_monitor;
}

const testing = std.testing;

const SETTINGS: Settings = .{ .delay_ms = 1000, .exempts_last_active_on_focus_loss = false };

/// An EVE client idle past the delay.
fn idle() Client {
    return .{
        .is_eve_client = true,
        .is_dragging = false,
        .is_focused = false,
        .was_minimized = false,
        .is_minimize_pending = false,
        .is_excluded = false,
        .inactive_ms = 5000,
    };
}

/// idle() with one fact changed.
fn with(comptime field: []const u8, value: anytype) Client {
    var client = idle();
    @field(client, field) = value;
    return client;
}

test "a client idle past the delay is a candidate" {
    try testing.expect(isCandidate(SETTINGS, idle()));
}

test "a client idle for less than the delay isn't a candidate" {
    try testing.expect(!isCandidate(SETTINGS, with("inactive_ms", 999)));
    try testing.expect(isCandidate(SETTINGS, with("inactive_ms", 1000)));
}

test "a window filter's window, a dragged, focused, minimized or excluded client is never a candidate" {
    try testing.expect(!isCandidate(SETTINGS, with("is_eve_client", false)));
    try testing.expect(!isCandidate(SETTINGS, with("is_dragging", true)));
    try testing.expect(!isCandidate(SETTINGS, with("is_focused", true)));
    try testing.expect(!isCandidate(SETTINGS, with("was_minimized", true)));
    try testing.expect(!isCandidate(SETTINGS, with("is_excluded", true)));
}

test "a client still getting to the last minimize request isn't asked again" {
    try testing.expect(!isCandidate(SETTINGS, with("is_minimize_pending", true)));
}

test "the last active client on another monitor is spared, but not one on the focused monitor" {
    try testing.expect(isSpared(SETTINGS, .{ .is_on_other_monitor = true, .is_last_active_on_its_monitor = true }, true));
    try testing.expect(!isSpared(SETTINGS, .{ .is_on_other_monitor = true, .is_last_active_on_its_monitor = false }, true));
    try testing.expect(!isSpared(SETTINGS, .{ .is_on_other_monitor = false, .is_last_active_on_its_monitor = true }, true));
}

test "with focus outside EVE, a monitor's last active client is spared only when the setting asks" {
    const last_active: Placement = .{ .is_on_other_monitor = false, .is_last_active_on_its_monitor = true };
    const exempting: Settings = .{ .delay_ms = SETTINGS.delay_ms, .exempts_last_active_on_focus_loss = true };
    try testing.expect(isSpared(exempting, last_active, false));
    try testing.expect(!isSpared(SETTINGS, last_active, false));
    try testing.expect(!isSpared(exempting, .{ .is_on_other_monitor = false, .is_last_active_on_its_monitor = false }, false));
}
