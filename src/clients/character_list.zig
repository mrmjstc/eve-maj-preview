//! Lists each character in the profile as its client logs in, giving it settings and a place in the order.
const std = @import("std");
const config = @import("../config.zig");
const roster = @import("roster.zig");
const scout = @import("scout.zig");
const log = @import("../log.zig");

const Client = roster.Client;
const slog = log.Scoped("character_list");

pub const Which = enum {
    /// Clients that just joined or logged in, so a character removed from the list stays out until its next login.
    newly_named,
    /// Every running client, for a profile that wasn't loaded when they logged in.
    running,
};

/// For `newly_named`, call it between Roster.sync, which marks those clients, and refreshConfig, which clears the marks.
pub fn addTo(store: *config.ProfileStore, clients: []const Client, which: Which) void {
    const allocator = store.live.allocator;
    var names: std.ArrayList([]const u8) = .empty;
    defer names.deinit(allocator);
    collect(allocator, &names, clients, which) catch |err| {
        slog.err("Failed to collect the logged-in characters to list: {}", .{err});
        return;
    };
    store.addCharacters(names.items);
}

/// Borrows each name from `clients`, leaving out window filters' windows, which the dialog lists as they're picked.
fn collect(allocator: std.mem.Allocator, names: *std.ArrayList([]const u8), clients: []const Client, which: Which) !void {
    for (clients) |*client| {
        if (!client.is_eve_client or scout.isGenericCharacterName(client.character_name)) continue;
        if (which == .newly_named and !client.is_config_stale) continue;
        try names.append(allocator, client.character_name);
    }
}

const testing = std.testing;

fn testClient(name: []const u8, is_config_stale: bool) Client {
    // The window is never passed to the OS.
    return .{ .window = .fromInt(1), .is_eve_client = true, .character_name = name, .logged_in_at = .{}, .inactive_since = .{}, .is_config_stale = is_config_stale };
}

fn expectCollected(expected: []const []const u8, clients: []const Client, which: Which) !void {
    var names: std.ArrayList([]const u8) = .empty;
    defer names.deinit(testing.allocator);
    try collect(testing.allocator, &names, clients, which);
    try testing.expectEqual(expected.len, names.items.len);
    for (expected, names.items) |expected_name, name| try testing.expectEqualStrings(expected_name, name);
}

test "only clients that just joined or logged in are newly named" {
    const clients = [_]Client{ testClient("Alpha", false), testClient("Bravo", true) };
    try expectCollected(&.{"Bravo"}, &clients, .newly_named);
    try expectCollected(&.{ "Alpha", "Bravo" }, &clients, .running);
}

test "the login screen and a filter's window aren't collected" {
    var filtered = testClient("notepad", true);
    filtered.is_eve_client = false;
    const clients = [_]Client{ testClient("EVE", true), filtered, testClient("Alpha", true) };
    try expectCollected(&.{"Alpha"}, &clients, .newly_named);
}
