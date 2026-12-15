//! Fills a notification's custom text with the event's values; no I/O.
const std = @import("std");

pub const Field = enum { source, target, character, channel, message, jumps };

pub const Placeholder = struct {
    name: []const u8,
    field: Field,
};

/// Borrowed; null where the event didn't carry that value.
pub const Values = struct {
    source: ?[]const u8 = null,
    target: ?[]const u8 = null,
    character: ?[]const u8 = null,
    channel: ?[]const u8 = null,
    message: ?[]const u8 = null,
    jumps: ?[]const u8 = null,

    fn get(self: Values, field: Field) ?[]const u8 {
        return switch (field) {
            .source => self.source,
            .target => self.target,
            .character => self.character,
            .channel => self.channel,
            .message => self.message,
            .jumps => self.jumps,
        };
    }
};

const Output = struct {
    buffer: []u8,
    length: usize = 0,
    is_full: bool = false,

    fn write(self: *Output, bytes: []const u8) void {
        if (self.is_full) return;
        var byte_count = bytes.len;
        if (byte_count > self.buffer.len - self.length) {
            byte_count = self.buffer.len - self.length;
            while (byte_count > 0 and isContinuationByte(bytes[byte_count])) byte_count -= 1;
            self.is_full = true;
        }
        @memcpy(self.buffer[self.length..][0..byte_count], bytes[0..byte_count]);
        self.length += byte_count;
    }

    fn slice(self: *const Output) []const u8 {
        return self.buffer[0..self.length];
    }
};

/// Null if a known `{name}` has no value, else in `buffer`; a typed `\n` breaks the line, and unknown names and other backslashes stay as typed.
pub fn render(template: []const u8, placeholders: []const Placeholder, values: Values, buffer: []u8) ?[]const u8 {
    var out: Output = .{ .buffer = buffer };
    var i: usize = 0;
    while (i < template.len) {
        const special = std.mem.findAnyPos(u8, template, i, "{\\") orelse template.len;
        out.write(template[i..special]);
        if (special == template.len) break;

        if (template[special] == '\\') {
            const is_newline = special + 1 < template.len and template[special + 1] == 'n';
            out.write(if (is_newline) "\n" else "\\");
            i = special + if (is_newline) @as(usize, 2) else 1;
            continue;
        }

        const brace = special;
        if (std.mem.findScalarPos(u8, template, brace + 1, '}')) |close| {
            if (find(placeholders, template[brace + 1 .. close])) |placeholder| {
                const value = values.get(placeholder.field) orelse return null;
                if (value.len == 0) return null;
                out.write(value);
                i = close + 1;
                continue;
            }
        }
        out.write("{");
        i = brace + 1;
    }
    return out.slice();
}

/// For displays with one row per notification: line breaks become spaces, truncated on a UTF-8 boundary; the result points into `buffer`.
pub fn oneLine(text: []const u8, buffer: []u8) []const u8 {
    var copy_length = @min(text.len, buffer.len);
    if (copy_length < text.len) {
        while (copy_length > 0 and isContinuationByte(text[copy_length])) copy_length -= 1;
    }
    @memcpy(buffer[0..copy_length], text[0..copy_length]);
    std.mem.replaceScalar(u8, buffer[0..copy_length], '\n', ' ');
    return buffer[0..copy_length];
}

fn find(placeholders: []const Placeholder, name: []const u8) ?Placeholder {
    for (placeholders) |placeholder| {
        if (std.ascii.eqlIgnoreCase(placeholder.name, name)) return placeholder;
    }
    return null;
}

fn isContinuationByte(byte: u8) bool {
    return byte & 0xC0 == 0x80;
}

const testing = std.testing;

const TEST_PLACEHOLDERS = [_]Placeholder{
    .{ .name = "pilot", .field = .source },
    .{ .name = "system", .field = .target },
    .{ .name = "character", .field = .character },
};

test "render fills each placeholder, ignoring case" {
    var buffer: [64]u8 = undefined;
    const values: Values = .{ .source = "Some Pilot", .target = "Jita", .character = "Main" };
    try testing.expectEqualStrings("Main: Some Pilot in Jita", render("{character}: {PILOT} in {System}", &TEST_PLACEHOLDERS, values, &buffer).?);
}

test "render keeps unknown names and stray braces as typed" {
    var buffer: [64]u8 = undefined;
    try testing.expectEqualStrings("{ship} {x Some Pilot }", render("{ship} {x {pilot} }", &TEST_PLACEHOLDERS, .{ .source = "Some Pilot" }, &buffer).?);
    try testing.expectEqualStrings("Ends with {", render("Ends with {", &TEST_PLACEHOLDERS, .{}, &buffer).?);
}

test "render gives up when a used placeholder has no value" {
    var buffer: [64]u8 = undefined;
    try testing.expect(render("Invite from {pilot}", &TEST_PLACEHOLDERS, .{}, &buffer) == null);
    try testing.expect(render("{character} invited", &TEST_PLACEHOLDERS, .{ .character = "" }, &buffer) == null);
    try testing.expectEqualStrings("Invite", render("Invite", &TEST_PLACEHOLDERS, .{}, &buffer).?);
}

test "render turns a typed \\n into a line break and keeps other backslashes" {
    var buffer: [64]u8 = undefined;
    try testing.expectEqualStrings("Main\nin Jita", render("{character}\\nin {system}", &TEST_PLACEHOLDERS, .{ .character = "Main", .target = "Jita" }, &buffer).?);
    try testing.expectEqualStrings("a\\b\\", render("a\\b\\", &TEST_PLACEHOLDERS, .{}, &buffer).?);
}

test "oneLine turns line breaks into spaces" {
    var buffer: [64]u8 = undefined;
    try testing.expectEqualStrings("Some Rat scrambling you", oneLine("Some Rat\nscrambling you", &buffer));
}

test "oneLine truncates on a UTF-8 boundary" {
    var buffer: [4]u8 = undefined;
    try testing.expectEqualStrings("abc", oneLine("abc\u{00e9}", &buffer));
}

test "render truncates on a UTF-8 boundary" {
    var buffer: [4]u8 = undefined;
    try testing.expectEqualStrings("abc", render("abc\u{00e9}", &TEST_PLACEHOLDERS, .{}, &buffer).?);
    try testing.expectEqualStrings("Hi J", render("Hi {system}!", &TEST_PLACEHOLDERS, .{ .target = "Jita" }, &buffer).?);
}
