//! Codec for the format of EVE's core_*.dat settings files, the client's own "blue marshal"; no I/O.
const std = @import("std");
const marshal_strings = @import("marshal_strings.zig");

const SIGNATURE: u8 = 0x7E;
/// Set on a value's tag when the shared-object table gives it a slot.
const SHARED_FLAG: u8 = 0x40;
const OPCODE_MASK: u8 = 0x3F;
/// A size byte saying that a 32-bit size follows.
const LONG_SIZE: u8 = 0xFF;
/// Far past real files, which nest about a dozen deep.
const MAX_DEPTH = 128;
/// Shared values are written out in full, which can multiply them; real files stay far below either limit.
const MAX_VALUES = 5_000_000;
const MAX_ENCODED_SIZE = 64 * 1024 * 1024;
/// So a count no file could back isn't allocated for up front.
const MAX_INITIAL_CAPACITY = 256;

pub const DecodeError = error{
    InvalidSignature,
    InvalidSharedTable,
    InvalidSharedReference,
    InvalidStringIndex,
    InvalidText,
    UnsupportedType,
    Truncated,
    TrailingBytes,
    TooDeep,
    TooLarge,
    OutOfMemory,
};

pub const EncodeError = error{ TooLarge, OutOfMemory };

/// The type byte before each value, less SHARED_FLAG.
const Opcode = enum(u8) {
    none = 0x01,
    token = 0x02,
    int64 = 0x03,
    int32 = 0x04,
    int16 = 0x05,
    int8 = 0x06,
    minus_one = 0x07,
    zero = 0x08,
    one = 0x09,
    float = 0x0A,
    float_zero = 0x0B,
    buffer = 0x0D,
    bytes_empty = 0x0E,
    bytes_one = 0x0F,
    bytes_short = 0x10,
    table_string = 0x11,
    utf16 = 0x12,
    bytes = 0x13,
    tuple = 0x14,
    list = 0x15,
    dict = 0x16,
    instance = 0x17,
    substructure = 0x19,
    shared_reference = 0x1B,
    checksum = 0x1C,
    true = 0x1F,
    false = 0x20,
    reduce = 0x22,
    new_object = 0x23,
    tuple_empty = 0x24,
    tuple_one = 0x25,
    list_empty = 0x26,
    list_one = 0x27,
    utf16_empty = 0x28,
    utf16_one = 0x29,
    tuple_two = 0x2C,
    end = 0x2D,
    utf8 = 0x2E,
    var_int = 0x2F,
};

/// A decoded value; what it points at is in the decoding arena or borrows from the file, and is never changed, as shared values share it.
pub const Value = union(enum) {
    none,
    boolean: bool,
    int: i64,
    /// Little-endian two's complement in as few bytes as hold it; the client's timestamps.
    var_int: []const u8,
    /// A double's bits, so that -0.0 and any not-a-number survive.
    float: u64,
    /// The name of a class or function.
    token: []const u8,
    bytes: []const u8,
    utf8: []const u8,
    /// Little-endian code units, two bytes each.
    utf16: []const u8,
    tuple: []const Value,
    list: []const Value,
    dict: Dict,
    instance: *const Instance,
    substructure: *const Value,
    reduce: *const Reduce,
};

pub const Instance = struct {
    class: Value,
    state: Value,
};

pub const Reduce = struct {
    is_new_object: bool,
    header: Value,
    items: []const Value,
    pairs: []const [2]Value,
};

/// In file order.
pub const Dict = struct {
    entries: []const Entry,

    pub const Entry = struct {
        value: Value,
        key: Value,
    };

    /// Searched linearly: only a few keys are looked up in each file.
    pub fn get(self: Dict, name: []const u8) ?Value {
        const index = self.indexOf(name) orelse return null;
        return self.entries[index].value;
    }

    /// A copy in `arena` with `name` set to `value`, in its old place or else at the end.
    pub fn with(self: Dict, arena: std.mem.Allocator, name: []const u8, value: Value) !Dict {
        const index = self.indexOf(name) orelse self.entries.len;
        const entries = try arena.alloc(Entry, @max(self.entries.len, index + 1));
        @memcpy(entries[0..self.entries.len], self.entries);
        entries[index] = .{ .value = value, .key = if (index < self.entries.len) self.entries[index].key else .{ .bytes = name } };
        return .{ .entries = entries };
    }

    fn indexOf(self: Dict, name: []const u8) ?usize {
        for (self.entries, 0..) |entry, index| {
            switch (entry.key) {
                .bytes => |key| if (std.mem.eql(u8, key, name)) return index,
                else => {},
            }
        }
        return null;
    }
};

const Slot = struct {
    value: Value,
    /// With everything inside it.
    value_count: usize,
    /// How many levels it nests, itself included.
    height: usize,
};

const Reader = struct {
    arena: std.mem.Allocator,
    /// The file up to its shared-object table.
    data: []const u8,
    position: usize = 0,
    /// Null until its value is read in full, so a value can't hold itself.
    slots: []?Slot,
    /// Each shared value's slot as a little-endian i32 counted from 1, in the order the values appear.
    slot_order: []const u8,
    shared_count: usize = 0,
    depth: usize = 0,
    /// The deepest level reached inside the value being read.
    deepest: usize = 0,
    value_count: usize = 0,

    fn init(arena: std.mem.Allocator, file: []const u8) DecodeError!Reader {
        var reader: Reader = .{ .arena = arena, .data = file, .slots = &.{}, .slot_order = &.{} };
        if (try reader.readByte() != SIGNATURE) return error.InvalidSignature;
        const slot_count = std.math.cast(usize, try reader.readInt(i32)) orelse return error.InvalidSharedTable;
        const table_size = std.math.mul(usize, slot_count, @sizeOf(i32)) catch return error.InvalidSharedTable;
        if (table_size > file.len - reader.position) return error.InvalidSharedTable;
        reader.data = file[0 .. file.len - table_size];
        reader.slot_order = file[file.len - table_size ..];
        reader.slots = try arena.alloc(?Slot, slot_count);
        @memset(reader.slots, null);
        return reader;
    }

    fn take(self: *Reader, count: usize) DecodeError![]const u8 {
        if (count > self.data.len - self.position) return error.Truncated;
        defer self.position += count;
        return self.data[self.position..][0..count];
    }

    fn readByte(self: *Reader) DecodeError!u8 {
        return (try self.take(1))[0];
    }

    fn readInt(self: *Reader, comptime Int: type) DecodeError!Int {
        return std.mem.readInt(Int, (try self.take(@sizeOf(Int)))[0..@sizeOf(Int)], .little);
    }

    fn readSize(self: *Reader) DecodeError!usize {
        const size = try self.readByte();
        if (size != LONG_SIZE) return size;
        return std.math.cast(usize, try self.readInt(i32)) orelse error.Truncated;
    }

    fn readSized(self: *Reader) DecodeError![]const u8 {
        return self.take(try self.readSize());
    }

    fn readValues(self: *Reader, count: usize) DecodeError![]const Value {
        var values: std.ArrayList(Value) = try .initCapacity(self.arena, @min(count, MAX_INITIAL_CAPACITY));
        for (0..count) |_| try values.append(self.arena, try self.readValue());
        return values.items;
    }

    fn readDict(self: *Reader, count: usize) DecodeError!Dict {
        var entries: std.ArrayList(Dict.Entry) = try .initCapacity(self.arena, @min(count, MAX_INITIAL_CAPACITY));
        for (0..count) |_| {
            const value = try self.readValue();
            try entries.append(self.arena, .{ .value = value, .key = try self.readValue() });
        }
        return .{ .entries = entries.items };
    }

    fn readInstance(self: *Reader) DecodeError!*const Instance {
        const instance = try self.arena.create(Instance);
        instance.class = try self.readValue();
        instance.state = try self.readValue();
        return instance;
    }

    fn readReduce(self: *Reader, is_new_object: bool) DecodeError!*const Reduce {
        const header = try self.readValue();
        var items: std.ArrayList(Value) = .empty;
        while (!try self.skipEnd()) try items.append(self.arena, try self.readValue());
        var pairs: std.ArrayList([2]Value) = .empty;
        while (!try self.skipEnd()) {
            const first = try self.readValue();
            try pairs.append(self.arena, .{ first, try self.readValue() });
        }
        const reduce = try self.arena.create(Reduce);
        reduce.* = .{ .is_new_object = is_new_object, .header = header, .items = items.items, .pairs = pairs.items };
        return reduce;
    }

    /// Whether the next byte ended a run of values, which it's then past.
    fn skipEnd(self: *Reader) DecodeError!bool {
        if (self.position == self.data.len) return error.Truncated;
        if (self.data[self.position] & OPCODE_MASK != @backingInt(Opcode.end)) return false;
        self.position += 1;
        return true;
    }

    /// The slot of the shared value being read, in the order the table lists them.
    fn takeSlot(self: *Reader) DecodeError!usize {
        const offset = self.shared_count * @sizeOf(i32);
        if (offset == self.slot_order.len) return error.InvalidSharedTable;
        self.shared_count += 1;
        const number = std.mem.readInt(i32, self.slot_order[offset..][0..@sizeOf(i32)], .little);
        if (number < 1 or number > self.slots.len) return error.InvalidSharedTable;
        return @intCast(number - 1);
    }

    fn readShared(self: *Reader) DecodeError!Value {
        const number = try self.readSize();
        if (number == 0 or number > self.slots.len) return error.InvalidSharedReference;
        const slot = self.slots[number - 1] orelse return error.InvalidSharedReference;
        self.value_count += slot.value_count;
        self.deepest = @max(self.deepest, self.depth + slot.height - 1);
        if (self.value_count > MAX_VALUES) return error.TooLarge;
        if (self.deepest > MAX_DEPTH) return error.TooDeep;
        return slot.value;
    }

    fn readValue(self: *Reader) DecodeError!Value {
        self.depth += 1;
        defer self.depth -= 1;
        self.value_count += 1;
        if (self.depth > MAX_DEPTH) return error.TooDeep;
        if (self.value_count > MAX_VALUES) return error.TooLarge;
        const outer_deepest = self.deepest;
        self.deepest = self.depth;
        defer self.deepest = @max(self.deepest, outer_deepest);
        const count_before = self.value_count - 1;

        const tag = try self.readByte();
        const opcode = std.enums.fromInt(Opcode, tag & OPCODE_MASK) orelse return error.UnsupportedType;
        const is_shared = tag & SHARED_FLAG != 0;
        // A container takes its slot before what's inside it, but after its own size.
        const container_size: usize = switch (opcode) {
            .tuple, .list, .dict => try self.readSize(),
            .tuple_two => 2,
            else => 1,
        };
        const slot: ?usize = if (is_shared and canBeShared(opcode)) try self.takeSlot() else null;
        const value: Value = switch (opcode) {
            .none => .none,
            .true => .{ .boolean = true },
            .false => .{ .boolean = false },
            .minus_one => .{ .int = -1 },
            .zero => .{ .int = 0 },
            .one => .{ .int = 1 },
            .int8 => .{ .int = try self.readInt(i8) },
            .int16 => .{ .int = try self.readInt(i16) },
            .int32 => .{ .int = try self.readInt(i32) },
            .int64 => .{ .int = try self.readInt(i64) },
            .var_int => .{ .var_int = shortest(try self.readSized()) },
            .float => .{ .float = try self.readInt(u64) },
            .float_zero => .{ .float = 0 },
            .token => .{ .token = try self.readSized() },
            .buffer, .bytes => .{ .bytes = try self.readSized() },
            .bytes_empty => .{ .bytes = "" },
            .bytes_one => .{ .bytes = try self.take(1) },
            .bytes_short => .{ .bytes = try self.take(try self.readByte()) },
            .table_string => .{ .bytes = try self.readTableString() },
            .utf16 => .{ .utf16 = try self.take(std.math.mul(usize, try self.readSize(), 2) catch return error.Truncated) },
            .utf16_empty => .{ .utf16 = "" },
            .utf16_one => .{ .utf16 = try self.take(2) },
            .utf8 => .{ .utf8 = try self.readUtf8() },
            .tuple_empty => .{ .tuple = &.{} },
            .tuple, .tuple_one, .tuple_two => .{ .tuple = try self.readValues(container_size) },
            .list_empty => .{ .list = &.{} },
            .list, .list_one => .{ .list = try self.readValues(container_size) },
            .dict => .{ .dict = try self.readDict(container_size) },
            .instance => .{ .instance = try self.readInstance() },
            .substructure => .{ .substructure = try self.readSubstructure() },
            .reduce, .new_object => .{ .reduce = try self.readReduce(opcode == .new_object) },
            .shared_reference => try self.readShared(),
            .checksum => blk: {
                _ = try self.take(@sizeOf(u32));
                break :blk try self.readValue();
            },
            .end => return error.UnsupportedType,
        };
        if (slot) |index| {
            self.slots[index] = .{ .value = value, .value_count = self.value_count - count_before, .height = self.deepest - self.depth + 1 };
        }
        return value;
    }

    fn readSubstructure(self: *Reader) DecodeError!*const Value {
        const inner = try self.arena.create(Value);
        inner.* = try self.readValue();
        return inner;
    }

    fn readTableString(self: *Reader) DecodeError![]const u8 {
        const number = try self.readByte();
        if (number == 0 or number > marshal_strings.STRINGS.len) return error.InvalidStringIndex;
        return marshal_strings.STRINGS[number - 1];
    }

    fn readUtf8(self: *Reader) DecodeError![]const u8 {
        const text = try self.readSized();
        if (!std.unicode.utf8ValidateSlice(text)) return error.InvalidText;
        return text;
    }
};

const Writer = struct {
    allocator: std.mem.Allocator,
    out: std.ArrayList(u8) = .empty,

    fn append(self: *Writer, bytes: []const u8) EncodeError!void {
        if (bytes.len > MAX_ENCODED_SIZE - self.out.items.len) return error.TooLarge;
        try self.out.appendSlice(self.allocator, bytes);
    }

    fn writeOpcode(self: *Writer, opcode: Opcode) EncodeError!void {
        try self.append(&.{@backingInt(opcode)});
    }

    fn writeInt(self: *Writer, comptime Int: type, value: Int) EncodeError!void {
        try self.append(std.mem.asBytes(&std.mem.nativeToLittle(Int, value)));
    }

    fn writeSize(self: *Writer, size: usize) EncodeError!void {
        if (size < LONG_SIZE) return self.append(&.{@intCast(size)});
        try self.append(&.{LONG_SIZE});
        try self.writeInt(i32, std.math.cast(i32, size) orelse return error.TooLarge);
    }

    fn writeSized(self: *Writer, opcode: Opcode, bytes: []const u8) EncodeError!void {
        try self.writeOpcode(opcode);
        try self.writeSize(bytes.len);
        try self.append(bytes);
    }

    fn writeNumber(self: *Writer, number: i64) EncodeError!void {
        switch (number) {
            -1 => return self.writeOpcode(.minus_one),
            0 => return self.writeOpcode(.zero),
            1 => return self.writeOpcode(.one),
            else => {},
        }
        inline for (.{ i8, i16, i32, i64 }, .{ .int8, .int16, .int32, .int64 }) |Int, opcode| {
            if (std.math.cast(Int, number)) |fitted| {
                try self.writeOpcode(opcode);
                return self.writeInt(Int, fitted);
            }
        }
    }

    fn writeValues(self: *Writer, values: []const Value) EncodeError!void {
        for (values) |value| try self.writeValue(value);
    }

    fn writeValue(self: *Writer, value: Value) EncodeError!void {
        switch (value) {
            .none => try self.writeOpcode(.none),
            .boolean => |boolean| try self.writeOpcode(if (boolean) .true else .false),
            .int => |number| try self.writeNumber(number),
            .var_int => |bytes| try self.writeSized(.var_int, bytes),
            .float => |bits| {
                if (bits == 0) return self.writeOpcode(.float_zero);
                try self.writeOpcode(.float);
                try self.writeInt(u64, bits);
            },
            .token => |name| try self.writeSized(.token, name),
            .bytes => |bytes| switch (bytes.len) {
                0 => try self.writeOpcode(.bytes_empty),
                1 => {
                    try self.writeOpcode(.bytes_one);
                    try self.append(bytes);
                },
                else => try self.writeSized(.bytes, bytes),
            },
            .utf8 => |text| try self.writeSized(.utf8, text),
            .utf16 => |units| {
                if (units.len == 0) return self.writeOpcode(.utf16_empty);
                try self.writeOpcode(.utf16);
                try self.writeSize(units.len / 2);
                try self.append(units);
            },
            .tuple => |items| {
                switch (items.len) {
                    0 => try self.writeOpcode(.tuple_empty),
                    1 => try self.writeOpcode(.tuple_one),
                    2 => try self.writeOpcode(.tuple_two),
                    else => {
                        try self.writeOpcode(.tuple);
                        try self.writeSize(items.len);
                    },
                }
                try self.writeValues(items);
            },
            .list => |items| {
                switch (items.len) {
                    0 => try self.writeOpcode(.list_empty),
                    1 => try self.writeOpcode(.list_one),
                    else => {
                        try self.writeOpcode(.list);
                        try self.writeSize(items.len);
                    },
                }
                try self.writeValues(items);
            },
            .dict => |dict| {
                try self.writeOpcode(.dict);
                try self.writeSize(dict.entries.len);
                for (dict.entries) |entry| {
                    try self.writeValue(entry.value);
                    try self.writeValue(entry.key);
                }
            },
            .instance => |instance| {
                try self.writeOpcode(.instance);
                try self.writeValue(instance.class);
                try self.writeValue(instance.state);
            },
            .substructure => |inner| {
                try self.writeOpcode(.substructure);
                try self.writeValue(inner.*);
            },
            .reduce => |reduce| {
                try self.writeOpcode(if (reduce.is_new_object) .new_object else .reduce);
                try self.writeValue(reduce.header);
                try self.writeValues(reduce.items);
                try self.writeOpcode(.end);
                for (reduce.pairs) |pair| try self.writeValues(&pair);
                try self.writeOpcode(.end);
            },
        }
    }
};

/// Borrows from `file`; everything else is made in `arena`.
pub fn decode(arena: std.mem.Allocator, file: []const u8) DecodeError!Value {
    var reader: Reader = try .init(arena, file);
    const value = try reader.readValue();
    if (reader.position != reader.data.len) return error.TrailingBytes;
    return value;
}

/// Without a shared-object table, which the client accepts; caller owns the result.
pub fn encode(allocator: std.mem.Allocator, value: Value) EncodeError![]u8 {
    var writer: Writer = .{ .allocator = allocator };
    errdefer writer.out.deinit(allocator);
    try writer.append(&.{ SIGNATURE, 0, 0, 0, 0 });
    try writer.writeValue(value);
    return writer.out.toOwnedSlice(allocator);
}

/// The other types ignore SHARED_FLAG.
fn canBeShared(opcode: Opcode) bool {
    return switch (opcode) {
        .token, .buffer, .bytes, .var_int, .tuple, .list, .dict, .tuple_one, .list_one, .tuple_two, .instance, .reduce, .new_object => true,
        .none, .int64, .int32, .int16, .int8, .minus_one, .zero, .one, .float, .float_zero, .bytes_empty, .bytes_one, .bytes_short, .table_string, .utf16, .substructure, .shared_reference, .checksum, .true, .false, .tuple_empty, .list_empty, .utf16_empty, .utf16_one, .end, .utf8 => false,
    };
}

/// Drops the bytes that only repeat the sign of a little-endian two's complement number.
fn shortest(number: []const u8) []const u8 {
    if (number.len == 0) return &.{0};
    var length = number.len;
    while (length > 1) : (length -= 1) {
        const is_negative = number[length - 2] & 0x80 != 0;
        if (number[length - 1] != @as(u8, if (is_negative) 0xFF else 0)) break;
    }
    return number[0..length];
}

const testing = std.testing;

/// One of every kind of value, with the sizes and numbers at which the encoding changes.
fn sampleValue(arena: std.mem.Allocator) !Value {
    const long_bytes = try arena.alloc(u8, 70_000);
    @memset(long_bytes, 'z');
    const long_list = try arena.alloc(Value, 300);
    @memset(long_list, .{ .int = 7 });
    var numbers: std.ArrayList(Value) = .empty;
    for ([_]i64{ 0, 1, -1, 2, -128, 128, -32768, 32768, std.math.minInt(i32), std.math.maxInt(i32) + 1, std.math.minInt(i64) }) |number| {
        try numbers.append(arena, .{ .int = number });
    }
    const instance = try arena.create(Instance);
    instance.* = .{ .class = .{ .bytes = "util.Row" }, .state = .{ .dict = .{ .entries = &.{} } } };
    const reduce = try arena.create(Reduce);
    reduce.* = .{
        .is_new_object = true,
        .header = .{ .tuple = try arena.dupe(Value, &.{.{ .token = "__builtin__.set" }}) },
        .items = try arena.dupe(Value, &.{.{ .int = 300 }}),
        .pairs = try arena.dupe([2]Value, &.{.{ .{ .bytes = "first" }, .{ .bytes = "second" } }}),
    };
    var dict: Dict = .{ .entries = &.{} };
    dict = try dict.with(arena, "none", .none);
    dict = try dict.with(arena, "flags", .{ .list = try arena.dupe(Value, &.{ .{ .boolean = true }, .{ .boolean = false } }) });
    dict = try dict.with(arena, "numbers", .{ .list = numbers.items });
    dict = try dict.with(arena, "time", .{ .tuple = try arena.dupe(Value, &.{ .{ .var_int = &.{ 0x35, 0x12, 0x80, 0 } }, .{ .float = @bitCast(@as(f64, 0.9)) } }) });
    dict = try dict.with(arena, "floats", .{ .tuple = try arena.dupe(Value, &.{ .{ .float = 0 }, .{ .float = @bitCast(@as(f64, -0.0)) }, .{ .float = @bitCast(std.math.nan(f64)) } }) });
    dict = try dict.with(arena, "text", .{ .tuple = try arena.dupe(Value, &.{ .{ .utf8 = "żółć" }, .{ .utf16 = &.{ 0x7A, 0x01 } }, .{ .utf16 = "" }, .{ .utf8 = "" }, .{ .bytes = "" }, .{ .bytes = "x" } }) });
    dict = try dict.with(arena, "nested", .{ .tuple = try arena.dupe(Value, &.{ .{ .tuple = &.{} }, .{ .list = &.{} }, .{ .list = try arena.dupe(Value, &.{.{ .int = 7 }}) } }) });
    dict = try dict.with(arena, "instance", .{ .instance = instance });
    dict = try dict.with(arena, "substructure", .{ .substructure = &instance.class });
    dict = try dict.with(arena, "reduce", .{ .reduce = reduce });
    dict = try dict.with(arena, "long bytes", .{ .bytes = long_bytes });
    dict = try dict.with(arena, "long list", .{ .list = long_list });
    return .{ .dict = dict };
}

fn expectDecodeError(expected: DecodeError, file: []const u8) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    try testing.expectError(expected, decode(arena.allocator(), file));
}

/// Whatever `file` holds, decoding ends in a value that encodes and decodes the same, or in an error.
fn expectHandled(file: []const u8) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const value = decode(arena.allocator(), file) catch |err| {
        try testing.expect(err != error.OutOfMemory);
        return;
    };
    const encoded = try encode(arena.allocator(), value);
    try testing.expectEqualDeep(value, try decode(arena.allocator(), encoded));
}

test "every kind of value survives encoding and decoding" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const value = try sampleValue(arena.allocator());
    const encoded = try encode(testing.allocator, value);
    defer testing.allocator.free(encoded);
    try testing.expectEqualDeep(value, try decode(arena.allocator(), encoded));
}

test "a shared value is read from the slot the table gives it" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    // Two shared strings stored in swapped slots, then a reference to slot 1.
    const file = "\x7E\x02\x00\x00\x00\x14\x03" ++ "\x53\x02aa" ++ "\x53\x02bb" ++ "\x1B\x01" ++ "\x02\x00\x00\x00\x01\x00\x00\x00";
    const value = try decode(arena.allocator(), file);
    try testing.expectEqualDeep(Value{ .tuple = &.{ .{ .bytes = "aa" }, .{ .bytes = "bb" }, .{ .bytes = "bb" } } }, value);
}

test "a value can't refer to itself or to a slot not yet read" {
    try expectDecodeError(error.InvalidSharedReference, "\x7E\x01\x00\x00\x00\x67\x1B\x01\x01\x00\x00\x00");
    try expectDecodeError(error.InvalidSharedReference, "\x7E\x00\x00\x00\x00\x1B\x01");
}

test "shortest drops only bytes that repeat the sign" {
    try testing.expectEqualSlices(u8, &.{0}, shortest(""));
    try testing.expectEqualSlices(u8, &.{127}, shortest(&.{ 127, 0, 0 }));
    try testing.expectEqualSlices(u8, &.{ 128, 0 }, shortest(&.{ 128, 0, 0 }));
    try testing.expectEqualSlices(u8, &.{255}, shortest(&.{ 255, 255, 255 }));
    try testing.expectEqualSlices(u8, &.{ 127, 255 }, shortest(&.{ 127, 255 }));
}

test "a file cut short is an error at every length" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const encoded = try encode(arena.allocator(), try sampleValue(arena.allocator()));
    for (0..600) |length| try expectDecodeError(error.Truncated, encoded[0..length]);
}

test "a file with a changed byte is read or refused" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const encoded = try encode(arena.allocator(), try sampleValue(arena.allocator()));
    for (0..600) |index| {
        const original = encoded[index];
        defer encoded[index] = original;
        for ([_]u8{ 0x01, 0x40, 0xFF }) |flipped_bits| {
            encoded[index] = original ^ flipped_bits;
            try expectHandled(encoded);
        }
    }
}

test "random bytes are read or refused" {
    var generator: std.Random.DefaultPrng = .init(0x7E);
    const random = generator.random();
    var file: [256]u8 = undefined;
    for (0..20_000) |_| {
        random.bytes(&file);
        const slot_count = random.uintLessThan(u8, 8);
        file[0..5].* = .{ SIGNATURE, slot_count, 0, 0, 0 };
        for (0..slot_count) |index| std.mem.writeInt(i32, file[file.len - 4 * (index + 1) ..][0..4], random.intRangeAtMost(i32, 1, slot_count), .little);
        try expectHandled(&file);
    }
}

test "files that aren't settings are refused" {
    try expectDecodeError(error.InvalidSignature, "PK");
    try expectDecodeError(error.InvalidSharedTable, "\x7E\xFF\xFF\xFF\xFF\x01");
    try expectDecodeError(error.InvalidSharedTable, "\x7E\x09\x00\x00\x00\x01");
    try expectDecodeError(error.TrailingBytes, "\x7E\x00\x00\x00\x00\x01\x01");
    try expectDecodeError(error.InvalidStringIndex, "\x7E\x00\x00\x00\x00\x11\x00");
    try expectDecodeError(error.InvalidText, "\x7E\x00\x00\x00\x00\x2E\x01\xFF");
    // A list claiming two billion items.
    try expectDecodeError(error.Truncated, "\x7E\x00\x00\x00\x00\x15\xFF\xFF\xFF\xFF\x7F\x01");
}

test "nesting past the limit is refused, through shared values too" {
    const nested: [100_000]u8 = @splat(@backingInt(Opcode.list_one));
    try expectDecodeError(error.TooDeep, "\x7E\x00\x00\x00\x00" ++ nested);
    // Ten shared values, each holding the one before it 20 levels down.
    var file: std.ArrayList(u8) = .empty;
    defer file.deinit(testing.allocator);
    try file.appendSlice(testing.allocator, "\x7E\x0A\x00\x00\x00\x14\x0A");
    for (0..10) |index| {
        try file.append(testing.allocator, @backingInt(Opcode.list_one) | SHARED_FLAG);
        try file.appendNTimes(testing.allocator, @backingInt(Opcode.list_one), 19);
        if (index == 0) try file.append(testing.allocator, @backingInt(Opcode.none)) else try file.appendSlice(testing.allocator, &.{ @backingInt(Opcode.shared_reference), @intCast(index) });
    }
    for (1..11) |number| try file.appendSlice(testing.allocator, &.{ @intCast(number), 0, 0, 0 });
    try expectDecodeError(error.TooDeep, file.items);
}

test "shared values that multiply past the limit are refused" {
    // Each of 30 lists holds the one before it twice.
    var file: std.ArrayList(u8) = .empty;
    defer file.deinit(testing.allocator);
    try file.appendSlice(testing.allocator, "\x7E\x1E\x00\x00\x00\x14\x1E");
    for (0..30) |index| {
        try file.append(testing.allocator, @backingInt(Opcode.tuple_two) | SHARED_FLAG);
        for (0..2) |_| {
            if (index == 0) try file.append(testing.allocator, @backingInt(Opcode.none)) else try file.appendSlice(testing.allocator, &.{ @backingInt(Opcode.shared_reference), @intCast(index) });
        }
    }
    for (1..31) |number| try file.appendSlice(testing.allocator, &.{ @intCast(number), 0, 0, 0 });
    try expectDecodeError(error.TooLarge, file.items);
}

test "a value too large to write out is refused" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const long_bytes = try arena.allocator().alloc(u8, 1024 * 1024);
    @memset(long_bytes, 0);
    const copies = try arena.allocator().alloc(Value, 65);
    @memset(copies, .{ .bytes = long_bytes });
    try testing.expectError(error.TooLarge, encode(testing.allocator, .{ .list = copies }));
}

test "Dict.with replaces a key in place and adds a new one last" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const original: Dict = .{ .entries = &.{ .{ .value = .{ .int = 5 }, .key = .{ .bytes = "first" } }, .{ .value = .{ .int = 6 }, .key = .{ .bytes = "second" } } } };
    const replaced = try original.with(arena.allocator(), "first", .none);
    try testing.expectEqual(2, replaced.entries.len);
    try testing.expectEqual(Value.none, replaced.entries[0].value);
    try testing.expectEqual(5, original.get("first").?.int);
    const added = try original.with(arena.allocator(), "third", .none);
    try testing.expectEqualStrings("third", added.entries[2].key.bytes);
    try testing.expectEqual(null, original.get("third"));
}
