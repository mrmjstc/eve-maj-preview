//! This app's own profile files, loaded through the normal profile loader so an older format migrates and clamps the same way.
const std = @import("std");
const values = @import("values.zig");
const draft_mod = @import("draft.zig");
const wire = @import("../wire.zig");
const readable = @import("../readable.zig");
const config_mod = @import("../../config.zig");

const Value = std.json.Value;
const Config = config_mod.Config;
const Draft = draft_mod.Draft;
const Section = draft_mod.Section;

/// Each saved section's name and hint in the import dialog, in English; {n} in a list's hint is its item count.
const SECTIONS: std.StaticStringMap(SectionWords) = .initComptime(.{
    .{ "autoMinimize", SectionWords{ .title = "Auto-Minimize", .hint = "Minimize inactive clients" } },
    .{ "bounty", SectionWords{ .title = "Bounty Tracker", .hint = "Bounty log parsing" } },
    .{ "characters", SectionWords{ .title = "Characters", .hint = "Positions, sizes, colors, hotkeys ({n})" } },
    .{ "chatAlerts", SectionWords{ .title = "Chat Events", .hint = "Chat channel alert rules ({n})" } },
    .{ "chatlog", SectionWords{ .title = "Chatlog Monitoring", .hint = "Chat/game log directories and triggers" } },
    .{ "closeAll", SectionWords{ .title = "Close All", .hint = "Close-all behavior" } },
    .{ "combat", SectionWords{ .title = "Combat Tracker", .hint = "Combat log parsing" } },
    .{ "display", SectionWords{ .title = "Display", .hint = "Thumbnail Placement" } },
    .{ "listView", SectionWords{ .title = "Client List", .hint = "List view appearance" } },
    .{ "historyPanel", SectionWords{ .title = "Alert History", .hint = "Panel of recent alerts" } },
    .{ "mapPanel", SectionWords{ .title = "Map", .hint = "Region map, live stats and routes" } },
    .{ "intelPanel", SectionWords{ .title = "Intel Panel", .hint = "Intel reports from chat" } },
    .{ "intel", SectionWords{ .title = "Intel Pins", .hint = "How long intel marks a system, and clear calls" } },
    .{ "hotkeyGroups", SectionWords{ .title = "Hotkey Groups", .hint = "Character cycling groups ({n})" } },
    .{ "hotkeys", SectionWords{ .title = "Global Hotkeys", .hint = "App-wide hotkeys" } },
    .{ "interaction", SectionWords{ .title = "Interaction", .hint = "Click/drag behavior" } },
    .{ "mining", SectionWords{ .title = "Mining Tracker", .hint = "Mining log parsing" } },
    .{ "ping", SectionWords{ .title = "Ping", .hint = "Per-client ping overlay" } },
    .{ "resources", SectionWords{ .title = "Resource Usage", .hint = "Per-client CPU/RAM/VRAM overlay" } },
    .{ "snapping", SectionWords{ .title = "Snapping", .hint = "Thumbnail snapping" } },
    .{ "panelSnapping", SectionWords{ .title = "Panel Snapping", .hint = "Panel snapping" } },
    .{ "systemColors", SectionWords{ .title = "System Colors", .hint = "Per-system name colors ({n})" } },
    .{ "thumbnail", SectionWords{ .title = "Thumbnail Appearance", .hint = "Border/text styling, per-state visuals" } },
    .{ "notifications", SectionWords{ .title = "Alert Options", .hint = "Game event alerts and speech" } },
    .{ "thumbnailSpaces", SectionWords{ .title = "Thumbnail Spaces", .hint = "Screen regions hotkey groups fill ({n})" } },
    .{ "timer", SectionWords{ .title = "Scan Timer", .hint = "Window scan interval" } },
    .{ "windowFilters", SectionWords{ .title = "Window Filters", .hint = "Window matching rules for other apps ({n})" } },
    .{ "autoMovePosition", SectionWords{ .title = "Auto-Move Windows", .hint = "Moving game windows to their saved positions" } },
    .{ "exclusion", SectionWords{ .title = "Cycle Exclusion", .hint = "Shift+click exclusion and excluded characters" } },
    .{ "checkMark", SectionWords{ .title = "Check Marks", .hint = "Ctrl+click check marks" } },
    .{ "travel", SectionWords{ .title = "Travel Alerts", .hint = "Alerts for characters left behind while traveling" } },
    .{ "accentColor", SectionWords{ .title = "Accent Color", .hint = "The profile's color in this window" } },
});

const SectionWords = struct { title: []const u8, hint: []const u8 };

pub fn isFile(root: Value) bool {
    const app = values.stringAt(root, "app") orelse return false;
    return std.mem.eql(u8, app, config_mod.PROFILE_FORMAT_IDENTIFIER);
}

/// Every saved section; one added later only needs its words in SECTIONS.
pub fn sections(draft: *Draft, root: Value) ![]const Section {
    var migrated = root;
    try config_mod.upgradeProfileJson(draft.arena, &migrated);
    var out: std.ArrayList(Section) = .empty;
    inline for (comptime wire.savedFields(Config)) |field| {
        const key = comptime wire.jsonName(field.name);
        if (comptime isStamp(key)) continue;
        const raw = values.get(migrated, key);
        const words = comptime sectionWords(key);
        if (comptime isList(field.type)) {
            const item_count = if (raw) |value| (if (value == .array) value.array.items.len else 0) else 0;
            try out.append(draft.arena, .{
                .id = key,
                .title = words.title,
                .hint = try draft.countText(words.hint, item_count),
                .is_available = item_count > 0,
            });
        } else {
            const is_in_file = if (raw) |value| value != .null else false;
            try out.append(draft.arena, .{ .id = key, .title = words.title, .hint = .{ .key = words.hint }, .is_available = is_in_file });
        }
    }
    // Log Monitoring moved into the global settings, but a profile saved before then still holds it.
    if (config_mod.migrateProfileChatlog(migrated)) |_| {
        const words = comptime sectionWords("chatlog");
        try out.append(draft.arena, .{ .id = "chatlog", .title = words.title, .hint = .{ .key = words.hint }, .is_available = true });
    }
    return out.items;
}

pub fn build(draft: *Draft, text: []const u8, root: Value, chosen: []const []const u8) !void {
    var readable_root = root;
    // The same upgrade buildConfigFromJson applies, so present() still finds the migrated sections in the file.
    try config_mod.upgradeProfileJson(draft.arena, &readable_root);
    var skipped: std.ArrayList([]const u8) = .empty;
    // So an unreadable setting keeps the profile's current value instead of taking the default.
    _ = readable.dropUnreadable(Config.Wire, draft.arena, &readable_root, &skipped);

    const config: Config = try .buildConfigFromJson(draft.arena, text, "import");
    inline for (comptime wire.savedFields(Config)) |field| {
        const key = comptime wire.jsonName(field.name);
        if (comptime isStamp(key)) continue;
        if (draft_mod.isChosen(chosen, key)) try importSection(draft, &config, readable_root, key);
    }
    if (draft_mod.isChosen(chosen, "chatlog")) try importChatlog(draft, readable_root, &skipped);
    for (skipped.items) |path| {
        const section_end = std.mem.findScalar(u8, path, '.') orelse path.len;
        if (!draft_mod.isChosen(chosen, path[0..section_end])) continue;
        try draft.skipped.append(draft.arena, path);
    }
}

/// Expands its folders as loading does, since the global settings store it unchanged; adds what it can't read to `skipped`.
fn importChatlog(draft: *Draft, root: Value, skipped: *std.ArrayList([]const u8)) !void {
    const section = config_mod.migrateProfileChatlog(root) orelse return;
    // Checked under its own name, so the skipped paths read as the profile's others do.
    var holder: Value = .{ .object = .empty };
    try holder.object.put(draft.arena, "chatlog", section);
    if (!readable.dropUnreadable(struct { chatlog: ?config_mod.Chatlog.Wire = null }, draft.arena, &holder, skipped)) return;
    const readable_section = holder.object.get("chatlog") orelse return;
    const saved = try std.json.parseFromValueLeaky(config_mod.Chatlog.Wire, draft.arena, readable_section, readable.PARSE_OPTIONS);
    const chatlog: config_mod.Chatlog = try .fromWire(saved, draft.arena);
    try draft.root.put(draft.arena, "chatlog", try draft_mod.toValue(draft.arena, config_mod.Chatlog, &chatlog, &.{}));
}

fn sectionWords(comptime name: []const u8) SectionWords {
    // A comptime lookup in a map this size outgrows the default quota.
    @setEvalBranchQuota(10_000);
    return SECTIONS.get(name) orelse @compileError("own.zig's SECTIONS has no words for profile section '" ++ name ++ "'");
}

/// Kept by the app rather than chosen by the user; an imported profile's places become those of the monitor setup in use.
fn isStamp(comptime name: []const u8) bool {
    @setEvalBranchQuota(10_000);
    inline for (.{ "app", "formatVersion", "placesSetup", "setupPlaces" }) |stamp| {
        if (std.mem.eql(u8, name, stamp)) return true;
    }
    return false;
}

fn isList(comptime T: type) bool {
    return wire.ListItem(T) != null;
}

fn importSection(draft: *Draft, config: *const Config, root: Value, comptime name: []const u8) !void {
    const raw = values.get(root, name) orelse return;
    if (raw == .null) return;
    const loaded = try draft_mod.toValue(draft.arena, Config, config, &.{.{ .string = name }});
    var section = try present(draft.arena, loaded, raw);
    if (comptime std.mem.eql(u8, name, "characters")) dropPlaceholderCharacters(&section);
    if (comptime std.mem.eql(u8, name, "characters") or std.mem.eql(u8, name, "thumbnailSpaces")) dropSetupPlaces(&section);
    try draft.root.put(draft.arena, name, section);
}

/// Older imports let sample entries ("Example Name1") through; a profile copy drops them.
fn dropPlaceholderCharacters(list: *Value) void {
    if (list.* != .array) return;
    var kept_count: usize = 0;
    for (list.array.items) |item| {
        if (values.characterName(values.stringAt(item, "name") orelse "") == null) continue;
        list.array.items[kept_count] = item;
        kept_count += 1;
    }
    list.array.shrinkRetainingCapacity(kept_count);
}

/// Another PC's monitor setups mean nothing here, so an imported item changes only its place on the setup in use.
fn dropSetupPlaces(list: *Value) void {
    if (list.* != .array) return;
    for (list.array.items) |*item| {
        if (item.* == .object) _ = item.object.orderedRemove("setupPlaces");
    }
}

/// A field an older file lacks keeps its current value, though `loaded` has every field.
fn present(arena: std.mem.Allocator, loaded: Value, raw: Value) !Value {
    if (loaded == .object and raw == .object) {
        var out: std.json.ObjectMap = .empty;
        var it = loaded.object.iterator();
        while (it.next()) |entry| {
            const raw_field = raw.object.get(entry.key_ptr.*) orelse continue;
            try out.put(arena, entry.key_ptr.*, try present(arena, entry.value_ptr.*, raw_field));
        }
        return .{ .object = out };
    }
    if (loaded == .array and raw == .array and loaded.array.items.len == raw.array.items.len) {
        var out: std.json.Array = .init(arena);
        for (loaded.array.items, raw.array.items) |item, raw_item| try out.append(try present(arena, item, raw_item));
        return .{ .array = out };
    }
    return loaded;
}

const testing = std.testing;

fn parseTestObject(arena: std.mem.Allocator, text: []const u8) !Value {
    return std.json.parseFromSliceLeaky(Value, arena, text, .{});
}

test "present keeps only the loaded fields the file has, at every depth" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const loaded = try parseTestObject(arena,
        \\{"enabled":true,"delayMs":250,"nested":{"x":1,"y":2}}
    );
    const raw = try parseTestObject(arena,
        \\{"delayMs":"250","nested":{"y":0},"unknown":1}
    );
    const kept = try present(arena, loaded, raw);
    try testing.expectEqual(2, kept.object.count());
    try testing.expect(kept.object.get("enabled") == null);
    try testing.expectEqual(250, kept.object.get("delayMs").?.integer);
    const nested = kept.object.get("nested").?;
    try testing.expectEqual(1, nested.object.count());
    try testing.expectEqual(2, nested.object.get("y").?.integer);
}

test "present takes a loaded list whole when its length differs from the file's" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const loaded = try parseTestObject(arena, "[{\"a\":1,\"b\":2}]");
    const same_length = try present(arena, loaded, try parseTestObject(arena, "[{\"a\":0}]"));
    try testing.expectEqual(1, same_length.array.items[0].object.count());
    const other_length = try present(arena, loaded, try parseTestObject(arena, "[]"));
    try testing.expectEqual(2, other_length.array.items[0].object.count());
}

test "dropPlaceholderCharacters keeps real names in order" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var list = try parseTestObject(arena,
        \\[{"name":"Pilot A"},{"name":"Example Name1"},{"name":""},{"name":"Pilot B"}]
    );
    dropPlaceholderCharacters(&list);
    try testing.expectEqual(2, list.array.items.len);
    try testing.expectEqualStrings("Pilot A", values.stringAt(list.array.items[0], "name").?);
    try testing.expectEqualStrings("Pilot B", values.stringAt(list.array.items[1], "name").?);
}

test "importChatlog lists the settings it can't read by their path, and takes the rest" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var draft: Draft = .init(arena);
    var skipped: std.ArrayList([]const u8) = .empty;
    const root = try parseTestObject(arena, "{\"chatlog\":{\"enabled\":false,\"pollIntervalMs\":\"soon\"}}");
    try importChatlog(&draft, root, &skipped);
    try testing.expectEqual(1, skipped.items.len);
    try testing.expectEqualStrings("chatlog.pollIntervalMs", skipped.items[0]);
    try testing.expectEqual(false, draft.root.get("chatlog").?.object.get("enabled").?.bool);
}

test "an imported character brings no places for monitor setups" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var list = try parseTestObject(arena,
        \\[{"name":"Pilot A","setupPlaces":[{"setup":"0000000000000001"}]}]
    );
    dropSetupPlaces(&list);
    try testing.expectEqual(1, list.array.items[0].object.count());
}

test "isFile needs this app's format identifier" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try testing.expect(isFile(try parseTestObject(arena, "{\"app\":\"" ++ config_mod.PROFILE_FORMAT_IDENTIFIER ++ "\"}")));
    try testing.expect(!isFile(try parseTestObject(arena, "{\"app\":\"something-else\"}")));
    try testing.expect(!isFile(try parseTestObject(arena, "{}")));
}
