//! What an import brings in: settings in their saved shape and notes for the user, turned into edit operations (see config/patch.zig).
const std = @import("std");
const config = @import("../../config.zig");
const legacy_dpi = @import("../legacy_dpi.zig");
const patch = @import("../patch.zig");
const values = @import("values.zig");
const key_list = @import("../key_list.zig");

const Value = std.json.Value;
const KeyList = key_list.KeyList;
const ObjectMap = std.json.ObjectMap;
const Config = config.Config;

const MERGED_LISTS = [_]MergedList{
    .{ .name = "characters", .key_field = "name", .keeps_ids = true, .blank_item = blankItemOf(config.Character, .{}) },
    .{ .name = "hotkeyGroups", .key_field = "name", .keeps_ids = true, .blank_item = blankItemOf(config.HotkeyGroup, .{}) },
    .{ .name = "thumbnailSpaces", .key_field = "name", .keeps_ids = true, .blank_item = blankItemOf(config.ThumbnailSpace, .{}) },
    .{ .name = "systemColors", .key_field = "systemName", .keeps_ids = false, .blank_item = blankItemOf(config.SystemColor, .blank) },
    .{ .name = "windowFilters", .key_field = "name", .keeps_ids = false, .blank_item = blankItemOf(config.WindowFilter, .{}) },
    .{ .name = "chatAlerts", .key_field = "name", .keeps_ids = false, .blank_item = blankItemOf(config.ChatAlert, .{}) },
};

/// A list whose items are matched on `key_field`; one that `keeps_ids` is edited item by item, any other is replaced whole.
const MergedList = struct {
    name: []const u8,
    key_field: []const u8,
    keeps_ids: bool,
    /// An unnamed item as the dialog's Add button leaves it, in its saved shape.
    blank_item: *const fn (arena: std.mem.Allocator) anyerror!Value,
};

/// English text and its {parameters}, which the config dialog translates and fills in.
pub const Text = struct {
    /// A literal.
    key: []const u8,
    /// From the draft's arena.
    parameters: []const Parameter = &.{},
};

/// A part of a settings file the user can choose to import; `is_available` is false when the file has nothing for it.
pub const Section = struct {
    /// A literal.
    id: []const u8,
    /// A literal.
    title: []const u8,
    hint: Text,
    is_available: bool,
};

pub const Parameter = struct {
    /// A literal.
    name: []const u8,
    /// A literal, or borrowed from the draft's arena or the file's text.
    value: []const u8,
    /// Marks `value` as English text to translate too, e.g. the label of the hotkey a note is about.
    should_translate: bool = false,
};

/// The keys another tool binds to one hotkey, and whether any of them had to be left out.
pub const BoundKeys = struct {
    list: KeyList = .empty,
    has_unsupported: bool = false,
    has_too_many: bool = false,

    /// `combo` is null for a key that can't be a hotkey here.
    pub fn add(self: *BoundKeys, combo: ?u32) void {
        if (combo) |key| {
            if (!self.list.append(key)) self.has_too_many = true;
        } else {
            self.has_unsupported = true;
        }
    }

    pub fn isEmpty(self: *const BoundKeys) bool {
        return self.list.isEmpty() and !self.has_unsupported;
    }
};

pub const Draft = struct {
    arena: std.mem.Allocator,
    root: ObjectMap = .empty,
    notes: std.ArrayList(Text) = .empty,
    /// Dotted paths of the file's settings that couldn't be read; shown apart from `notes`.
    skipped: std.ArrayList([]const u8) = .empty,

    pub fn init(arena: std.mem.Allocator) Draft {
        return .{ .arena = arena };
    }

    pub fn note(self: *Draft, key: []const u8, parameters: []const Parameter) !void {
        try self.notes.append(self.arena, .{ .key = key, .parameters = try self.arena.dupe(Parameter, parameters) });
    }

    /// Copies `parameters`, which callers build on the stack.
    pub fn text(self: *const Draft, key: []const u8, parameters: []const Parameter) !Text {
        return .{ .key = key, .parameters = try self.arena.dupe(Parameter, parameters) };
    }

    pub fn countText(self: *const Draft, key: []const u8, item_count: usize) !Text {
        return self.text(key, &.{.{ .name = "n", .value = try self.format(item_count) }});
    }

    pub fn colorsHint(self: *const Draft, color_count: usize, hotkey_count: usize) !Text {
        return self.text("{colors} custom color(s), {hotkeys} character hotkey(s)", &.{
            .{ .name = "colors", .value = try self.format(color_count) },
            .{ .name = "hotkeys", .value = try self.format(hotkey_count) },
        });
    }

    pub fn noteSkippedHotkey(self: *Draft, character_name: []const u8, raw: []const u8) !void {
        try self.note("Skipped hotkey for \"{name}\": \"{raw}\" can't be represented as a keyboard hotkey (mouse buttons/custom combinations aren't supported).", &.{
            .{ .name = "name", .value = character_name },
            .{ .name = "raw", .value = raw },
        });
    }

    /// `label` names the hotkey, or whose it is.
    pub fn noteTooManyKeys(self: *Draft, label: Parameter) !void {
        try self.note("{label} hotkey: only the first {n} keys were imported, as a hotkey can have no more.", &.{ label, .{ .name = "n", .value = try self.format(key_list.MAX_KEYS) } });
    }

    pub fn noteCount(self: *Draft, key: []const u8, name: []const u8, item_count: usize) !void {
        try self.note(key, &.{.{ .name = name, .value = try self.format(item_count) }});
    }

    /// `number` is any integer or float.
    pub fn format(self: *const Draft, number: anytype) ![]const u8 {
        return self.arena.print("{d}", .{number});
    }

    /// Sets a field by its dotted path, e.g. "thumbnail.borderWidth".
    pub fn set(self: *Draft, path: []const u8, value: Value) !void {
        try setIn(self.arena, &self.root, path, value);
    }

    pub fn setNumber(self: *Draft, path: []const u8, value: ?f64) !void {
        if (value) |v| try self.set(path, values.numberValue(v));
    }

    pub fn setBool(self: *Draft, path: []const u8, value: ?bool) !void {
        if (value) |v| try self.set(path, .{ .bool = v });
    }

    pub fn setString(self: *Draft, path: []const u8, value: ?[]const u8) !void {
        if (value) |v| try self.set(path, .{ .string = v });
    }

    pub fn setColor(self: *Draft, path: []const u8, color: ?u32) !void {
        if (color) |c| try self.set(path, try values.colorValue(self.arena, c));
    }

    pub fn setKeys(self: *Draft, path: []const u8, keys: KeyList) !void {
        if (!keys.isEmpty()) try self.set(path, try values.keysValue(self.arena, keys));
    }

    /// Binds an app-wide action, noting the keys left out; `label` is its name in English.
    pub fn setAction(self: *Draft, path: []const u8, label: []const u8, keys: BoundKeys) !void {
        const label_parameter: Parameter = .{ .name = "label", .value = label, .should_translate = true };
        try self.setKeys(path, keys.list);
        if (keys.has_unsupported) try self.note("{label} hotkey can't be represented as a keyboard hotkey (mouse button or unsupported) and was skipped.", &.{label_parameter});
        if (keys.has_too_many) try self.noteTooManyKeys(label_parameter);
    }

    /// Older tools had one overlay font; here each overlay text has its own.
    pub fn setOverlayFont(self: *Draft, name: ?[]const u8, points: ?f64) !void {
        // Sizes here are whole points.
        const size = if (points) |value| @round(value) else null;
        inline for (.{ "characterNameText", "systemNameText", "quickGroupBadgeText", "alertText" }) |section| {
            try self.setString("thumbnail." ++ section ++ ".style.fontName", name);
            try self.setNumber("thumbnail." ++ section ++ ".style.fontSize", size);
        }
    }

    /// The character's entry in the draft, added the first time it's named; valid until the next item is added.
    pub fn character(self: *Draft, name: []const u8) !*ObjectMap {
        return self.item("characters", "name", name);
    }

    /// A list item by its key field, added the first time it's named.
    pub fn item(self: *Draft, list_name: []const u8, key_field: []const u8, key: []const u8) !*ObjectMap {
        const list = try self.listNamed(list_name);
        for (list.items) |*entry| {
            const existing = entry.object.get(key_field) orelse continue;
            if (existing == .string and std.mem.eql(u8, existing.string, key)) return &entry.object;
        }
        var fields: ObjectMap = .empty;
        try fields.put(self.arena, key_field, .{ .string = key });
        try list.append(.{ .object = fields });
        return &list.items[list.items.len - 1].object;
    }

    fn listNamed(self: *Draft, name: []const u8) !*std.json.Array {
        const entry = try self.root.getOrPut(self.arena, name);
        if (!entry.found_existing) entry.value_ptr.* = .{ .array = .init(self.arena) };
        return &entry.value_ptr.array;
    }

    pub fn put(self: *const Draft, fields: *ObjectMap, path: []const u8, value: Value) !void {
        try setIn(self.arena, fields, path, value);
    }

    /// For tools that ran DPI-unaware, so their positions are in a 96-DPI space Windows scaled for them.
    pub fn putPosition(self: *const Draft, fields: *ObjectMap, x: f64, y: f64) !void {
        const legacy: config.Position = .{ .x = std.math.lossyCast(i32, @round(x)), .y = std.math.lossyCast(i32, @round(y)) };
        const position = legacy_dpi.scalePosition(legacy);
        try self.put(fields, "position.x", .{ .integer = position.x });
        try self.put(fields, "position.y", .{ .integer = position.y });
    }

    /// `place` is the EVE window's x, y, width and height, which unlike a thumbnail's position every tool saves in real pixels.
    pub fn putWindow(self: *const Draft, fields: *ObjectMap, place: [4]f64) !void {
        for ([_][]const u8{ "windowPosition.x", "windowPosition.y", "windowSize.width", "windowSize.height" }, place) |path, value| {
            try self.put(fields, path, values.numberValue(@round(value)));
        }
    }

    pub fn putThumbnailSize(self: *const Draft, fields: *ObjectMap, size: [2]f64) !void {
        try self.put(fields, "thumbnailSize.width", values.numberValue(size[0]));
        try self.put(fields, "thumbnailSize.height", values.numberValue(size[1]));
    }
};

pub fn isChosen(chosen: []const []const u8, id: []const u8) bool {
    for (chosen) |chosen_id| {
        if (std.mem.eql(u8, chosen_id, id)) return true;
    }
    return false;
}

/// `value` in its saved shape (plus each keyed list item's id), for merging.
pub fn toValue(arena: std.mem.Allocator, comptime T: type, value: *const T, path: []const Value) !Value {
    var out: std.Io.Writer.Allocating = .init(arena);
    var json_writer: std.json.Stringify = .{ .writer = &out.writer };
    try patch.writeAt(&json_writer, T, value, path);
    return std.json.parseFromSliceLeaky(Value, arena, out.written(), .{});
}

/// List items match by name, ignoring case; rows the dialog added but nobody filled in go once real entries arrive.
pub fn toOperations(arena: std.mem.Allocator, draft: *const Draft, target: *const Config) ![]const patch.Operation {
    var operations: std.ArrayList(patch.Operation) = .empty;
    var it = draft.root.iterator();
    while (it.next()) |entry| {
        const key = entry.key_ptr.*;
        const value = entry.value_ptr.*;
        if (findMergedList(key)) |merged| {
            if (value != .array) continue;
            const existing = try toValue(arena, Config, target, &.{.{ .string = key }});
            if (merged.keeps_ids) {
                try keyedListOperations(arena, &operations, merged, existing.array.items, value.array.items);
            } else {
                try operations.append(arena, try setOperation(arena, &.{key}, try mergedList(arena, merged, existing.array.items, value.array.items)));
            }
        } else {
            try fieldOperations(arena, Config, &operations, &.{key}, value);
        }
    }
    return operations.items;
}

/// The operations that bring `value` into a `Document`'s section `name`, field by field.
pub fn sectionOperations(arena: std.mem.Allocator, comptime Document: type, name: []const u8, value: Value) ![]const patch.Operation {
    var operations: std.ArrayList(patch.Operation) = .empty;
    try fieldOperations(arena, Document, &operations, &.{name}, value);
    return operations.items;
}

fn setIn(arena: std.mem.Allocator, root: *ObjectMap, path: []const u8, value: Value) !void {
    var node = root;
    var it = std.mem.splitScalar(u8, path, '.');
    var key = it.first();
    while (it.next()) |next| : (key = next) {
        const entry = try node.getOrPut(arena, key);
        if (!entry.found_existing or entry.value_ptr.* != .object) entry.value_ptr.* = .{ .object = .empty };
        node = &entry.value_ptr.object;
    }
    try node.put(arena, key, value);
}

fn blankItemOf(comptime Item: type, comptime blank: Item) *const fn (std.mem.Allocator) anyerror!Value {
    return struct {
        fn blankItem(arena: std.mem.Allocator) anyerror!Value {
            return toValue(arena, Item, &blank, &.{});
        }
    }.blankItem;
}

fn findMergedList(name: []const u8) ?MergedList {
    for (MERGED_LISTS) |merged| {
        if (std.mem.eql(u8, merged.name, name)) return merged;
    }
    return null;
}

/// Sections are set field by field; anything else, even a small struct, whole.
fn fieldOperations(arena: std.mem.Allocator, comptime Document: type, operations: *std.ArrayList(patch.Operation), path: []const []const u8, value: Value) !void {
    if (value != .object or !patch.isSection(Document, path)) return operations.append(arena, try setOperation(arena, path, value));
    var it = value.object.iterator();
    while (it.next()) |entry| {
        const child = try arena.alloc([]const u8, path.len + 1);
        @memcpy(child[0..path.len], path);
        child[path.len] = entry.key_ptr.*;
        try fieldOperations(arena, Document, operations, child, entry.value_ptr.*);
    }
}

fn setOperation(arena: std.mem.Allocator, names: []const []const u8, value: Value) !patch.Operation {
    const path = try arena.alloc(Value, names.len);
    for (names, path) |name, *segment| segment.* = .{ .string = name };
    return .{ .kind = .set, .path = path, .value = value };
}

fn keyedListOperations(arena: std.mem.Allocator, operations: *std.ArrayList(patch.Operation), merged: MergedList, existing: []const Value, incoming: []const Value) !void {
    const list_name = merged.name;
    const key_field = merged.key_field;
    var removed: std.ArrayList(i64) = .empty;
    if (namesAny(incoming, key_field)) {
        const blank = try merged.blank_item(arena);
        for (existing) |entry| {
            if (!try isUntouched(arena, entry, blank, key_field)) continue;
            const id = (entry.object.get("id") orelse continue).integer;
            try removed.append(arena, id);
            const path = try arena.dupe(Value, &.{ .{ .string = list_name }, .{ .integer = id } });
            try operations.append(arena, .{ .kind = .remove, .path = path });
        }
    }

    for (incoming) |item| {
        const key = keyOf(item, key_field) orelse continue;
        const match = findByKey(existing, key_field, key, removed.items);
        const target = match orelse {
            try operations.append(arena, .{
                .kind = .insert,
                .path = try arena.dupe(Value, &.{.{ .string = list_name }}),
                .value = try withoutId(arena, item),
            });
            continue;
        };
        const id = target.object.get("id") orelse continue;
        var it = item.object.iterator();
        while (it.next()) |field| {
            const name = field.key_ptr.*;
            if (std.mem.eql(u8, name, key_field) or std.mem.eql(u8, name, "id")) continue;
            // A nested setting such as a character's border colours takes the fields the import names on top of those already set.
            const value = if (field.value_ptr.* == .object)
                try overlay(arena, target.object.get(name), field.value_ptr.*)
            else
                field.value_ptr.*;
            const path = try arena.dupe(Value, &.{ .{ .string = list_name }, id, .{ .string = name } });
            try operations.append(arena, .{ .kind = .set, .path = path, .value = value });
        }
    }
}

/// The existing list with each incoming item merged over the one of the same name, or added.
fn mergedList(arena: std.mem.Allocator, merged: MergedList, existing: []const Value, incoming: []const Value) !Value {
    const key_field = merged.key_field;
    var out: std.json.Array = .init(arena);
    const should_drop_untouched = namesAny(incoming, key_field);
    const blank = try merged.blank_item(arena);
    for (existing) |entry| {
        if (should_drop_untouched and try isUntouched(arena, entry, blank, key_field)) continue;
        try out.append(entry);
    }
    for (incoming) |item| {
        const key = keyOf(item, key_field) orelse continue;
        const index: ?usize = for (out.items, 0..) |entry, i| {
            const name = keyOf(entry, key_field) orelse continue;
            if (std.ascii.eqlIgnoreCase(name, key)) break i;
        } else null;
        if (index) |i| out.items[i] = try overlay(arena, out.items[i], item) else try out.append(item);
    }
    return .{ .array = out };
}

fn overlay(arena: std.mem.Allocator, base: ?Value, top: Value) !Value {
    var fields: ObjectMap = .empty;
    if (base) |base_value| {
        if (base_value == .object) {
            var it = base_value.object.iterator();
            while (it.next()) |entry| try fields.put(arena, entry.key_ptr.*, entry.value_ptr.*);
        }
    }
    var it = top.object.iterator();
    while (it.next()) |entry| try fields.put(arena, entry.key_ptr.*, entry.value_ptr.*);
    return .{ .object = fields };
}

fn withoutId(arena: std.mem.Allocator, item: Value) !Value {
    var copy = try overlay(arena, null, item);
    _ = copy.object.orderedRemove("id");
    return copy;
}

fn keyOf(item: Value, key_field: []const u8) ?[]const u8 {
    if (item != .object) return null;
    const key = item.object.get(key_field) orelse return null;
    if (key != .string) return null;
    const trimmed = std.mem.trim(u8, key.string, " \t");
    return if (trimmed.len == 0) null else trimmed;
}

fn namesAny(items: []const Value, key_field: []const u8) bool {
    for (items) |item| {
        if (keyOf(item, key_field) != null) return true;
    }
    return false;
}

fn findByKey(items: []const Value, key_field: []const u8, key: []const u8, skip_ids: []const i64) ?Value {
    for (items) |item| {
        const name = keyOf(item, key_field) orelse continue;
        if (!std.ascii.eqlIgnoreCase(name, key)) continue;
        const id = (item.object.get("id") orelse continue).integer;
        if (std.mem.findScalar(i64, skip_ids, id) != null) continue;
        return item;
    }
    return null;
}

/// Unnamed and otherwise still `blank`, so dropping it loses nothing.
fn isUntouched(arena: std.mem.Allocator, item: Value, blank: Value, key_field: []const u8) !bool {
    if (item != .object or keyOf(item, key_field) != null) return false;
    return std.mem.eql(u8, try settingsText(arena, item, key_field), try settingsText(arena, blank, key_field));
}

/// An item's JSON without its name and id.
fn settingsText(arena: std.mem.Allocator, item: Value, key_field: []const u8) ![]const u8 {
    var settings = try withoutId(arena, item);
    _ = settings.object.orderedRemove(key_field);
    return std.json.Stringify.valueAlloc(arena, settings, .{});
}

const testing = std.testing;

fn parseTestJson(arena: std.mem.Allocator, text: []const u8) ![]const Value {
    return (try std.json.parseFromSliceLeaky(Value, arena, text, .{})).array.items;
}

test "mergedList overlays an item of the same name, ignoring case, and appends new ones" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const existing = try parseTestJson(arena, "[{\"systemName\":\"Jita\",\"color\":\"0xFF000000\"}]");
    const incoming = try parseTestJson(arena, "[{\"systemName\":\"jita\",\"color\":\"0xFFFFFFFF\"},{\"systemName\":\"Amarr\"}]");
    const merged = try mergedList(arena, findMergedList("systemColors").?, existing, incoming);
    try testing.expectEqual(2, merged.array.items.len);
    try testing.expectEqualStrings("0xFFFFFFFF", merged.array.items[0].object.get("color").?.string);
    try testing.expectEqualStrings("Amarr", merged.array.items[1].object.get("systemName").?.string);
}

test "mergedList drops an untouched row once the import names real entries" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const existing = [_]Value{try toValue(arena, config.SystemColor, &.blank, &.{})};
    const incoming = try parseTestJson(arena, "[{\"systemName\":\"Jita\"}]");
    const merged = try mergedList(arena, findMergedList("systemColors").?, &existing, incoming);
    try testing.expectEqual(1, merged.array.items.len);
    try testing.expectEqualStrings("Jita", merged.array.items[0].object.get("systemName").?.string);
}

test "toOperations removes an untouched character row, but not an unnamed one with a setting" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var rows = [_]config.Character{ .{ .id = 1 }, .{ .id = 2, .opacity = 50 }, .{ .id = 3, .name = "Pilot" } };
    const target: Config = .{ .allocator = arena, .profile_name = "", .characters = .fromOwnedSlice(&rows) };
    var draft: Draft = .init(arena);
    _ = try draft.character("Newcomer");
    const operations = try toOperations(arena, &draft, &target);
    try testing.expectEqual(2, operations.len);
    try testing.expectEqual(.remove, operations[0].kind);
    try testing.expectEqual(1, operations[0].path[1].integer);
    try testing.expectEqual(.insert, operations[1].kind);
}
