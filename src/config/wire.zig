//! Generates each settings struct's saved JSON shape, loading, saving, freeing and preview patching from its fields.
const std = @import("std");
const key_list = @import("key_list.zig");
const readable = @import("readable.zig");
const field_strings = @import("field_strings.zig");
const log = @import("../log.zig");

const KeyList = key_list.KeyList;
const KeyListWire = key_list.KeyListWire;
const slog = log.Scoped("config");

/// ARGB color, serialized as an 8-digit hex string, e.g. "0xFF606060".
pub const Argb = struct {
    value: u32,

    pub fn jsonStringify(self: Argb, json_writer: anytype) !void {
        var buf: [10]u8 = undefined;
        const text = std.mem.print(&buf, "0x{X:0>8}", .{self.value}) catch unreachable;
        try json_writer.write(text);
    }

    pub fn jsonParseFromValue(_: std.mem.Allocator, source: std.json.Value, _: std.json.ParseOptions) !Argb {
        // jsonParseFromValue may only return std.json.ParseFromValueError errors, so parseHexColor's can't propagate.
        if (source != .string) return error.UnexpectedToken;
        const value = parseHexColor(source.string) catch return error.UnexpectedToken;
        return .{ .value = value };
    }
};

/// One field of a settings struct, regathered from @typeInfo's parallel name/type/attribute arrays.
pub const SavedField = struct {
    name: [:0]const u8,
    type: type,
    attributes: std.lang.Type.Struct.FieldAttributes,

    pub fn defaultValue(comptime field: SavedField) ?field.type {
        return field.attributes.defaultValue(field.type);
    }
};

/// Accepts "0xAARRGGBB", "#AARRGGBB" or bare hex.
pub fn parseHexColor(text: []const u8) !u32 {
    if (text.len < 3) return error.InvalidColorFormat;

    const start: usize = if (std.mem.startsWith(u8, text, "0x") or std.mem.startsWith(u8, text, "0X"))
        2
    else if (std.mem.startsWith(u8, text, "#"))
        1
    else
        0;
    const hex_text = text[start..];

    return std.fmt.parseInt(u32, hex_text, 16) catch error.InvalidColorFormat;
}

/// Generated or hand-written, a type with a `Wire` saves, loads, frees and patches itself.
pub fn isNested(comptime T: type) bool {
    return @typeInfo(T) == .@"struct" and @hasDecl(T, "Wire");
}

pub fn OptionalNested(comptime T: type) ?type {
    const info = @typeInfo(T);
    if (info != .optional or !isNested(info.optional.child)) return null;
    return info.optional.child;
}

pub fn ListItem(comptime T: type) ?type {
    if (@typeInfo(T) != .@"struct" or !@hasField(T, "items") or !@hasField(T, "capacity")) return null;
    const Item = @typeInfo(@FieldType(T, "items")).pointer.child;
    return if (T == std.ArrayList(Item)) Item else null;
}

pub fn savedFields(comptime R: type) []const SavedField {
    comptime {
        const info = @typeInfo(R).@"struct";
        var out: []const SavedField = &.{};
        for (info.field_names, info.field_types, info.field_attrs) |name, F, attributes| {
            if (isSaved(R, name)) out = out ++ &[_]SavedField{.{ .name = name, .type = F, .attributes = attributes }};
        }
        return out;
    }
}

pub fn WireOf(comptime T: type) type {
    return if (isNested(T)) T.Wire else T;
}

/// Prefers the type's own `toWire`; borrows the value's strings, so the result must not outlive it.
pub fn encode(comptime T: type, value: T) WireOf(T) {
    if (comptime !isNested(T)) return fieldToWire(T, "", value);
    if (comptime @hasDecl(T, "toWire")) return value.toWire();
    return toWire(T, value);
}

/// The counterpart of `encode`; the result owns its strings, so free it with `free`.
pub fn decode(comptime T: type, saved: WireOf(T), allocator: std.mem.Allocator) !T {
    if (comptime !isNested(T)) return fieldFromWire(T, saved, allocator);
    if (comptime @hasDecl(T, "fromWire")) return T.fromWire(saved, allocator);
    return fromWire(T, saved, allocator);
}

pub fn free(comptime T: type, value: *T, allocator: std.mem.Allocator) void {
    if (comptime !isNested(T)) return freeField(T, value, null, allocator);
    if (comptime @hasDecl(T, "deinit")) return value.deinit(allocator);
    deinit(T, value, allocator);
}

/// The saved type of field `name`: a section's `Wire`, a hex colour, a KeyList's hex strings (see isColorField/isKeyField), or a WireEnum.
pub fn FieldWire(comptime T: type, comptime name: []const u8) type {
    if (isNested(T)) return T.Wire;
    if (OptionalNested(T)) |N| return ?N.Wire;
    if (ListItem(T)) |Item| return []const WireOf(Item);
    if (isColorField(name)) {
        if (T == u32) return Argb;
        if (T == ?u32) return ?Argb;
        @compileError("colour field '" ++ name ++ "' must be u32 or ?u32, found " ++ @typeName(T));
    }
    if (T == KeyList) return ?KeyListWire;
    if (isKeyField(jsonName(name)) and (T == u32 or T == ?u32)) @compileError("key field '" ++ name ++ "' must be a KeyList");
    if (@typeInfo(T) == .@"enum") return WireEnum(T);
    if (@typeInfo(T) == .optional and @typeInfo(@typeInfo(T).optional.child) == .@"enum") return ?WireEnum(@typeInfo(T).optional.child);
    if (@typeInfo(T) == .@"struct") assertSavesAsNamed(T);
    return T;
}

/// The JSON key of field `name`: its snake_case words joined in camelCase, e.g. `font_size` saves as "fontSize".
pub fn jsonName(comptime name: []const u8) [:0]const u8 {
    return comptime joinWords(name, false);
}

/// The JSON name of enum tag `tag`: its snake_case words in TitleCase, e.g. `top_left` saves as "TopLeft"; unchanged if `E` declares `saves_tags_verbatim`.
pub fn jsonTag(comptime E: type, comptime tag: [:0]const u8) [:0]const u8 {
    if (@hasDecl(E, "saves_tags_verbatim")) return tag;
    return comptime joinWords(tag, true);
}

/// The enum `E` saves as: the same values, named by jsonTag; `E` itself when that changes no name.
pub fn WireEnum(comptime E: type) type {
    if (@hasDecl(E, "saves_tags_verbatim")) return E;
    const info = @typeInfo(E).@"enum";
    @setEvalBranchQuota(100 * info.field_names.len);
    for (info.field_names) |tag| {
        if (!std.mem.eql(u8, tag, jsonTag(E, tag))) break;
    } else return E;
    comptime var names: [info.field_names.len][:0]const u8 = undefined;
    comptime var values: [info.field_names.len]info.tag_type = undefined;
    for (info.field_names, info.field_values, &names, &values) |tag, value, *name, *saved_value| {
        name.* = jsonTag(E, tag);
        saved_value.* = value;
    }
    return @Enum(info.tag_type, .exhaustive, &names, &values);
}

/// `value` as the enum it saves as, e.g. for a JSON file that should name it as a profile does.
pub fn savedTag(value: anytype) WireEnum(@TypeOf(value)) {
    return retag(WireEnum(@TypeOf(value)), value);
}

/// The tag of `E` saved as `text`, or null when none is.
pub fn tagFromJson(comptime E: type, text: []const u8) ?E {
    const saved = std.meta.stringToEnum(WireEnum(E), text) orelse return null;
    return @fromBackingInt(@intCast(@backingInt(saved)));
}

/// Borrows rather than allocates, so it only takes lists whose items are already their saved form (e.g. names).
pub fn fieldToWire(comptime T: type, comptime name: []const u8, value: T) FieldWire(T, name) {
    if (comptime isNested(T)) return encode(T, value);
    if (comptime OptionalNested(T)) |N| return if (value) |v| encode(N, v) else null;
    if (comptime ListItem(T)) |Item| {
        if (WireOf(Item) != Item) @compileError(name ++ "'s items have their own saved form, so save it with toWireAlloc");
        return value.items;
    }
    const W = FieldWire(T, name);
    if (comptime W != T and isEnumWire(W)) return retag(W, value);
    return switch (W) {
        Argb => .{ .value = value },
        ?Argb => if (value) |v| .{ .value = v } else null,
        ?KeyListWire => if (value.isEmpty()) null else .{ .value = value },
        else => value,
    };
}

/// Copies strings, so the result owns its memory independently of `saved_value`.
pub fn fieldFromWire(comptime T: type, saved_value: anytype, allocator: std.mem.Allocator) !T {
    if (comptime isNested(T)) return decode(T, saved_value, allocator);
    if (comptime OptionalNested(T)) |N| return if (saved_value) |v| try decode(N, v, allocator) else null;
    if (comptime ListItem(T)) |Item| {
        var list: T = .empty;
        errdefer freeList(Item, &list, allocator);
        try decodeList(Item, &list, allocator, saved_value);
        return list;
    }
    if (T == []const u8) return try allocator.dupe(u8, saved_value);
    if (T == ?[]const u8) return if (saved_value) |s| try allocator.dupe(u8, s) else null;
    if (comptime @TypeOf(saved_value) != T and isEnumWire(@TypeOf(saved_value))) return retag(T, saved_value);
    return plainFromWire(T, saved_value);
}

/// Frees what `fieldFromWire` allocated; `default` is the field's default, which a string may still point at.
pub fn freeField(comptime T: type, value: *T, default: ?T, allocator: std.mem.Allocator) void {
    if (comptime isNested(T)) {
        free(T, value, allocator);
    } else if (comptime OptionalNested(T)) |N| {
        if (value.*) |*v| free(N, v, allocator);
    } else if (comptime ListItem(T)) |Item| {
        freeList(Item, value, allocator);
    } else if (T == []const u8) {
        if (field_strings.isOwned(value.*, default orelse "")) allocator.free(value.*);
    } else if (T == ?[]const u8) {
        if (value.*) |s| allocator.free(s);
    }
}

/// `R`'s saved fields under their jsonName, in order with their defaults, colours and key codes as hex strings.
pub fn Wire(comptime R: type) type {
    return comptime blk: {
        const fields = savedFields(R);
        // Nested defaults share one budget; this is only a runaway-loop ceiling.
        @setEvalBranchQuota(10_000_000);
        var names: [fields.len][]const u8 = undefined;
        var types: [fields.len]type = undefined;
        var attributes: [fields.len]std.lang.Type.Struct.FieldAttributes = undefined;
        for (fields, 0..) |f, i| {
            const W = FieldWire(f.type, f.name);
            const wire_default: W = if (hasWireDefault(R, f.name)) @field(R.wire_defaults, f.name) else if (ListItem(f.type) != null) &.{} else field_default: {
                const default = f.defaultValue() orelse @compileError(@typeName(R) ++ "." ++ f.name ++ " needs a default value to be saved");
                // deinit frees any non-null optional string, so a literal default would be freed.
                if (f.type == ?[]const u8) {
                    if (default != null) @compileError(@typeName(R) ++ "." ++ f.name ++ " must default to null");
                }
                break :field_default fieldToWire(f.type, f.name, default);
            };
            names[i] = jsonName(f.name);
            for (names[0..i], fields[0..i]) |earlier, earlier_field| {
                if (std.mem.eql(u8, earlier, names[i])) @compileError(@typeName(R) ++ "." ++ f.name ++ " saves under the same name as " ++ earlier_field.name);
            }
            types[i] = W;
            attributes[i] = .{ .default_value_ptr = @ptrCast(&wire_default) };
        }
        break :blk @Struct(.auto, null, &names, &types, &attributes);
    };
}

/// The generated `encode` for `R`; borrows `value`'s strings, so the result must not outlive it.
pub fn toWire(comptime R: type, value: R) Wire(R) {
    const W = Wire(R);
    var out: W = undefined;
    inline for (comptime savedFields(R)) |f| {
        @field(out, jsonName(f.name)) = fieldToWire(f.type, f.name, @field(value, f.name));
    }
    return out;
}

/// For types with lists of sections or maps; allocate from an arena freed once the result is serialized.
pub fn toWireAlloc(comptime R: type, allocator: std.mem.Allocator, value: *const R) !Wire(R) {
    const W = Wire(R);
    var out: W = undefined;
    inline for (comptime savedFields(R)) |f| {
        @field(out, jsonName(f.name)) = try fieldToWireAlloc(f.type, f.name, allocator, @field(value, f.name));
    }
    return out;
}

/// The generated `decode` for `R`: copies every string, so the result owns its memory independently of `saved`.
pub fn fromWire(comptime R: type, saved: Wire(R), allocator: std.mem.Allocator) !R {
    var out: R = .{};
    errdefer deinit(R, &out, allocator);
    try fromWireInto(R, saved, allocator, &out);
    return out;
}

/// `out` must still hold its defaults; on failure it holds only what loaded, so `deinit` frees it.
pub fn fromWireInto(comptime R: type, saved: Wire(R), allocator: std.mem.Allocator, out: *R) !void {
    inline for (comptime savedFields(R)) |f| {
        @field(out, f.name) = try fieldFromWire(f.type, @field(saved, jsonName(f.name)), allocator);
    }
}

/// Skips strings still pointing at their default literal.
pub fn deinit(comptime R: type, value: *R, allocator: std.mem.Allocator) void {
    inline for (comptime savedFields(R)) |f| {
        freeField(f.type, &@field(value, f.name), f.defaultValue(), allocator);
    }
}

/// Unlike an encode/decode round trip, keeps state a type's `toWire` leaves out (a temporary group's members).
pub fn clone(comptime T: type, value: T, allocator: std.mem.Allocator) !T {
    if (comptime !isNested(T)) return cloneField(T, value, allocator);
    if (comptime @hasDecl(T, "clone")) return value.clone(allocator);
    var out: T = .{};
    errdefer free(T, &out, allocator);
    try cloneInto(T, &value, allocator, &out);
    return out;
}

/// Runtime fields without pointers, like a list item's id, are copied; the caller sets the rest.
/// `out`: holds its defaults, and on failure only what was copied, for `deinit`.
pub fn cloneInto(comptime R: type, value: *const R, allocator: std.mem.Allocator, out: *R) !void {
    const info = @typeInfo(R).@"struct";
    inline for (info.field_names, info.field_types) |name, F| {
        if (comptime isSaved(R, name)) {
            @field(out, name) = try cloneField(F, @field(value, name), allocator);
        } else if (comptime !hasPointers(F)) {
            @field(out, name) = @field(value, name);
        }
    }
}

pub fn hasPointers(comptime T: type) bool {
    switch (@typeInfo(T)) {
        .pointer => return true,
        .optional => |o| return hasPointers(o.child),
        .array => |a| return hasPointers(a.child),
        inline .@"struct", .@"union" => |info| {
            inline for (info.field_types) |F| {
                if (hasPointers(F)) return true;
            }
            return false;
        },
        else => return false,
    }
}

/// Parses via std.json.Value, which Argb and KeyListWire need, dropping a value that doesn't fit with a warning so that setting keeps its default.
pub fn parse(comptime T: type, allocator: std.mem.Allocator, json_text: []const u8) !std.json.Parsed(T) {
    return parseMigrated(T, allocator, json_text, null);
}

pub fn parseMigrated(comptime T: type, allocator: std.mem.Allocator, json_text: []const u8, migrate: ?*const fn (std.mem.Allocator, *std.json.Value) anyerror!void) !std.json.Parsed(T) {
    var tree = try std.json.parseFromSlice(std.json.Value, allocator, json_text, .{ .duplicate_field_behavior = .use_last });
    defer tree.deinit();

    var scratch: std.heap.ArenaAllocator = .init(allocator);
    defer scratch.deinit();
    if (migrate) |upgrade| try upgrade(scratch.allocator(), &tree.value);
    if (!readable.dropUnreadable(T, scratch.allocator(), &tree.value, null)) return error.UnexpectedToken;
    return std.json.parseFromValue(T, allocator, tree.value, readable.PARSE_OPTIONS);
}

/// The indented JSON of `settings.toWire(arena)`, as saved to disk; caller owns the result.
pub fn toJsonAlloc(allocator: std.mem.Allocator, settings: anytype) ![]u8 {
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const saved = try settings.toWire(arena.allocator());
    return std.json.Stringify.valueAlloc(allocator, saved, .{
        .whitespace = .indent_2,
        .emit_null_optional_fields = false,
    });
}

/// Like toJsonAlloc, without the fields named in `left_out`, by their Zig names.
pub fn toJsonAllocWithout(allocator: std.mem.Allocator, settings: anytype, comptime left_out: []const []const u8) ![]u8 {
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const saved = try settings.toWire(arena.allocator());
    return std.json.Stringify.valueAlloc(allocator, Omitting(@TypeOf(saved), left_out){ .saved = saved }, .{
        .whitespace = .indent_2,
        .emit_null_optional_fields = false,
    });
}

/// One log call per JSON line, since the logger cuts a line past 2048 bytes short.
pub fn logJson(allocator: std.mem.Allocator, settings: anytype) void {
    const json = toJsonAlloc(allocator, settings) catch |err| {
        slog.warn("Failed to serialize {s} for logging: {}", .{ @typeName(@TypeOf(settings.*)), err });
        return;
    };
    defer allocator.free(json);

    var lines = std.mem.splitScalar(u8, json, '\n');
    while (lines.next()) |line| slog.debug("{s}", .{line});
}

/// Writes `W` as std.json would, leaving out `left_out`.
fn Omitting(comptime W: type, comptime left_out: []const []const u8) type {
    const info = @typeInfo(W).@"struct";
    const is_kept = comptime blk: {
        @setEvalBranchQuota(100_000);
        var kept: [info.field_names.len]bool = @splat(true);
        for (left_out) |omitted| {
            const json_name = jsonName(omitted);
            if (!@hasField(W, json_name)) @compileError(@typeName(W) ++ " saves no field '" ++ omitted ++ "'");
            for (info.field_names, 0..) |name, index| {
                if (std.mem.eql(u8, name, json_name)) kept[index] = false;
            }
        }
        break :blk kept;
    };
    return struct {
        saved: W,

        pub fn jsonStringify(self: @This(), json_writer: anytype) !void {
            try json_writer.beginObject();
            inline for (info.field_names, info.field_types, is_kept) |name, F, keeps| {
                const value = @field(self.saved, name);
                const is_null = @typeInfo(F) == .optional and value == null;
                if (keeps and !(is_null and !json_writer.options.emit_null_optional_fields)) {
                    try json_writer.objectField(name);
                    try json_writer.write(value);
                }
            }
            try json_writer.endObject();
        }
    };
}

fn joinWords(comptime name: []const u8, comptime capitalizes_first: bool) [:0]const u8 {
    var buffer: [name.len:0]u8 = undefined;
    var length: usize = 0;
    var starts_word = capitalizes_first;
    var has_capital = false;
    for (name) |char| {
        if (char == '_') {
            starts_word = true;
            continue;
        }
        if (char >= 'A' and char <= 'Z') has_capital = true;
        buffer[length] = if (starts_word) std.ascii.toUpper(char) else char;
        starts_word = false;
        length += 1;
    }
    if (has_capital and length < name.len) @compileError("'" ++ name ++ "' mixes capitals and underscores, so it has no JSON name; an enum can declare saves_tags_verbatim");
    buffer[length] = 0;
    const joined = buffer[0..length :0].*;
    return &joined;
}

fn isEnumWire(comptime W: type) bool {
    const info = @typeInfo(W);
    return info == .@"enum" or (info == .optional and @typeInfo(info.optional.child) == .@"enum");
}

/// Between an enum or optional enum and its WireEnum, which share values.
fn retag(comptime To: type, value: anytype) To {
    if (@typeInfo(To) == .optional) return if (value) |v| retag(@typeInfo(To).optional.child, v) else null;
    return @fromBackingInt(@intCast(@backingInt(value)));
}

/// A struct without a `Wire` saves under its Zig field names and tags, so they must already be their JSON names.
fn assertSavesAsNamed(comptime T: type) void {
    const info = @typeInfo(T).@"struct";
    for (info.field_names, info.field_types) |name, F| {
        if (!std.mem.eql(u8, name, jsonName(name)) or (@typeInfo(F) == .@"enum" and WireEnum(F) != F)) @compileError(@typeName(T) ++ " needs a Wire to save its field '" ++ name ++ "' under its JSON name");
    }
}

/// A `u32`/`?u32` field whose name ends in "color"/"Color" is an ARGB colour, saved as a hex string.
fn isColorField(comptime name: []const u8) bool {
    // Compared by hand: std.mem.endsWith costs enough comptime branches to matter across every nested field.
    if (name.len < 5) return false;
    const tail = name[name.len - 5 ..];
    return (tail[0] == 'c' or tail[0] == 'C') and tail[1] == 'o' and tail[2] == 'l' and tail[3] == 'o' and tail[4] == 'r';
}

/// A field named "hotkey…" or "…Key" is a KeyList, saved as a hex string or an array of them.
fn isKeyField(comptime name: []const u8) bool {
    if (name.len >= 6 and name[0] == 'h' and name[1] == 'o' and name[2] == 't' and name[3] == 'k' and name[4] == 'e' and name[5] == 'y') return true;
    return name.len >= 3 and name[name.len - 3] == 'K' and name[name.len - 2] == 'e' and name[name.len - 1] == 'y';
}

/// A field in `R.wire_defaults` loads with that default when its key is missing, for defaults a runtime field can't hold (e.g. a non-empty list).
fn hasWireDefault(comptime R: type, comptime name: []const u8) bool {
    if (!@hasDecl(R, "wire_defaults")) return false;
    inline for (@typeInfo(@TypeOf(R.wire_defaults)).@"struct".field_names) |default| {
        if (!@hasField(R, default)) @compileError(@typeName(R) ++ ".wire_defaults names '" ++ default ++ "', which isn't a field");
    }
    return @hasField(@TypeOf(R.wire_defaults), name);
}

/// Borrows each item's strings like `encode`, so allocate from an arena freed once the result is serialized.
fn encodeList(comptime T: type, allocator: std.mem.Allocator, items: []const T) ![]const WireOf(T) {
    const out = try allocator.alloc(WireOf(T), items.len);
    for (items, out) |item, *saved| saved.* = encode(T, item);
    return out;
}

/// Appends a decoded copy of each of `wires`; on failure `list` holds only the items fully decoded so far.
fn decodeList(comptime T: type, list: *std.ArrayList(T), allocator: std.mem.Allocator, wires: []const WireOf(T)) !void {
    try list.ensureUnusedCapacity(allocator, wires.len);
    for (wires) |saved| list.appendAssumeCapacity(try decode(T, saved, allocator));
}

/// Leaves `list` empty, so it can be refilled or freed again.
fn freeList(comptime T: type, list: *std.ArrayList(T), allocator: std.mem.Allocator) void {
    for (list.items) |*item| free(T, item, allocator);
    list.deinit(allocator);
    list.* = .empty;
}

/// A field named in `R.runtime_fields` (an allocator, an id) only exists while the app runs and isn't saved.
fn isSaved(comptime R: type, comptime name: []const u8) bool {
    if (!@hasDecl(R, "runtime_fields")) return true;
    inline for (R.runtime_fields) |runtime| {
        if (!@hasField(R, runtime)) @compileError(@typeName(R) ++ ".runtime_fields names '" ++ runtime ++ "', which isn't a field");
        if (comptime std.mem.eql(u8, runtime, name)) return false;
    }
    return true;
}

fn plainFromWire(comptime T: type, value: anytype) T {
    return switch (@TypeOf(value)) {
        Argb => value.value,
        ?Argb => if (value) |v| v.value else null,
        ?KeyListWire => if (value) |v| v.value else .empty,
        else => value,
    };
}

/// Allocates list conversions from `allocator`, an arena freed once the result is serialized.
fn fieldToWireAlloc(comptime T: type, comptime name: []const u8, allocator: std.mem.Allocator, value: T) !FieldWire(T, name) {
    if (comptime ListItem(T)) |Item| return encodeList(Item, allocator, value.items);
    return fieldToWire(T, name, value);
}

fn cloneField(comptime T: type, value: T, allocator: std.mem.Allocator) !T {
    if (comptime isNested(T)) return clone(T, value, allocator);
    if (comptime OptionalNested(T)) |N| return if (value) |v| try clone(N, v, allocator) else null;
    if (comptime ListItem(T)) |Item| {
        var list: T = .empty;
        errdefer freeList(Item, &list, allocator);
        try list.ensureTotalCapacity(allocator, value.items.len);
        for (value.items) |item| list.appendAssumeCapacity(try cloneField(Item, item, allocator));
        return list;
    }
    // Empty stays a literal, which freeField skips.
    if (T == []const u8) return if (value.len == 0) "" else try allocator.dupe(u8, value);
    if (T == ?[]const u8) return if (value) |s| try allocator.dupe(u8, s) else null;
    if (comptime hasPointers(T)) @compileError(@typeName(T) ++ " holds pointers, so it needs its own clone to avoid sharing them");
    return value;
}

const testing = std.testing;

const TestWire = struct {
    size: i32 = 5,
    mode: enum { a, b } = .a,
    color: Argb = .{ .value = 1 },
    names: []const []const u8 = &.{},
    inner: struct { x: i32 = 1, y: i32 = 2 } = .{},
};

test "parseHexColor reads 0x, # and bare hex" {
    try testing.expectEqual(0xFF112233, try parseHexColor("0xFF112233"));
    try testing.expectEqual(0xFF112233, try parseHexColor("0Xff112233"));
    try testing.expectEqual(0x112233, try parseHexColor("#112233"));
    try testing.expectEqual(0xABC, try parseHexColor("abc"));
}

test "parseHexColor rejects short and non-hex input" {
    try testing.expectError(error.InvalidColorFormat, parseHexColor("ab"));
    try testing.expectError(error.InvalidColorFormat, parseHexColor("0x"));
    try testing.expectError(error.InvalidColorFormat, parseHexColor("0xZZZ"));
    try testing.expectError(error.InvalidColorFormat, parseHexColor("0x1FFFFFFFF"));
}

test "parse keeps each readable setting and defaults the ones that aren't" {
    const json =
        \\{"size": 7, "mode": "c", "color": "zz", "names": ["a", 5, "b"], "inner": {"x": "no", "y": 3}}
    ;
    const parsed = try parse(TestWire, testing.allocator, json);
    defer parsed.deinit();
    try testing.expectEqual(7, parsed.value.size);
    try testing.expect(parsed.value.mode == .a);
    try testing.expectEqual(1, parsed.value.color.value);
    try testing.expectEqual(2, parsed.value.names.len);
    try testing.expectEqualStrings("b", parsed.value.names[1]);
    try testing.expectEqual(1, parsed.value.inner.x);
    try testing.expectEqual(3, parsed.value.inner.y);
}

test "parse takes the last of a repeated setting" {
    const parsed = try parse(TestWire, testing.allocator, "{\"size\": 7, \"size\": 9}");
    defer parsed.deinit();
    try testing.expectEqual(9, parsed.value.size);
}

test "parse fails only when the file itself isn't an object of settings" {
    try testing.expectError(error.UnexpectedToken, parse(TestWire, testing.allocator, "[1, 2]"));
    if (parse(TestWire, testing.allocator, "{\"size\": 7,")) |parsed| {
        parsed.deinit();
        return error.TestUnexpectedResult;
    } else |_| {}
}

test "isColorField and isKeyField recognise fields by name" {
    try testing.expect(isColorField("border_color") and isColorField("color"));
    try testing.expect(!isColorField("colour") and !isColorField("colorMode"));
    try testing.expect(isKeyField("hotkeyMinimizeAll") and isKeyField("cycleForwardKey"));
    try testing.expect(!isKeyField("keyboardLayout") and !isKeyField("monkey"));
}

test "jsonName joins snake_case words in camelCase and keeps a camelCase name" {
    try testing.expectEqualStrings("m3RateUnit", jsonName("m3_rate_unit"));
    try testing.expectEqualStrings("extraRegionId1", jsonName("extra_region_id1"));
    try testing.expectEqualStrings("startX", jsonName("startX"));
    try testing.expectEqualStrings("x", jsonName("x"));
}

test "jsonTag saves a tag in TitleCase unless its enum saves tags verbatim" {
    const Verbatim = enum {
        en,
        pub const saves_tags_verbatim = true;
    };
    try testing.expectEqualStrings("NpcDelta", jsonTag(enum { npc_delta }, "npc_delta"));
    try testing.expectEqualStrings("X", jsonTag(enum { x }, "x"));
    try testing.expectEqualStrings("en", jsonTag(Verbatim, "en"));
    try testing.expect(WireEnum(Verbatim) == Verbatim);
    const Titled = enum { Already };
    try testing.expect(WireEnum(Titled) == Titled);
}

test "a section saves its snake_case fields and lowercase tags under their JSON names and reads them back" {
    const Unit = enum { minute, per_hour };
    const Section = struct { rate_unit: Unit = .minute, window_seconds: u32 = 30 };
    const saved = toWire(Section, .{ .rate_unit = .per_hour, .window_seconds = 45 });
    var json: std.Io.Writer.Allocating = .init(testing.allocator);
    defer json.deinit();
    try std.json.Stringify.value(saved, .{}, &json.writer);
    try testing.expectEqualStrings("{\"rateUnit\":\"PerHour\",\"windowSeconds\":45}", json.written());
    const read = try fromWire(Section, saved, testing.allocator);
    try testing.expectEqual(Unit.per_hour, read.rate_unit);
    try testing.expectEqual(Unit.minute, tagFromJson(Unit, "Minute").?);
    try testing.expect(tagFromJson(Unit, "minute") == null);
}
