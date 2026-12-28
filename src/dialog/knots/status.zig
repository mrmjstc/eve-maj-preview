//! The configuration window's status line: the outcome of the last action, shown in the footer for a few seconds; main thread only.
const std = @import("std");
const lang = @import("../../lang/lang.zig");
const strings = @import("../../util/strings.zig");
const log = @import("../../log.zig");

const slog = log.Scoped("dialog_knots");

/// Room for a refused Save that names several long holders, in Cyrillic too, at two bytes a letter.
const MAX_LENGTH = 320;
const SHOW_MS = 5000;
/// Longer, so an error can be read in full.
const FAILURE_SHOW_MS = 10000;

pub const Kind = enum {
    info,
    success,
    /// What Save shows: a success that stops being true with the next edit.
    saved,
    failure,
};

pub const Status = struct {
    /// Only the first `length` bytes are written; the one past MAX_LENGTH shows whether a cut lands inside a character.
    buffer: [MAX_LENGTH + 1]u8 = undefined,
    length: usize = 0,
    shown_kind: Kind = .info,
    /// Set by show until takeShownMs reports it.
    is_new: bool = false,

    /// `english` translated, with its {placeholders} filled from `args` (see wording.fill); truncated to MAX_LENGTH.
    pub fn show(self: *Status, message_kind: Kind, english: []const u8, args: anytype) void {
        var writer: std.Io.Writer = .fixed(&self.buffer);
        lang.write(&writer, english, args) catch |err| {
            slog.warn("Failed to fit a status message, showing what fit: {}", .{err});
        };
        // knots fails a frame that draws half a character.
        self.length = strings.utf8Prefix(writer.buffered(), MAX_LENGTH).len;
        self.shown_kind = message_kind;
        self.is_new = true;
    }

    /// How long to show the message shown since the last call, if any, before clearing it.
    pub fn takeShownMs(self: *Status) ?u32 {
        if (!self.is_new) return null;
        self.is_new = false;
        if (self.length == 0) return null;
        return switch (self.shown_kind) {
            .info, .success, .saved => SHOW_MS,
            .failure => FAILURE_SHOW_MS,
        };
    }

    pub fn clear(self: *Status) void {
        self.length = 0;
    }

    /// For once something is edited again.
    pub fn clearSaved(self: *Status) void {
        if (self.shown_kind == .saved) self.clear();
    }

    /// Borrows from `self` until the next show or clear.
    pub fn text(self: *const Status) []const u8 {
        return self.buffer[0..self.length];
    }

    pub fn kind(self: *const Status) Kind {
        return self.shown_kind;
    }
};

const testing = std.testing;

test "a message past MAX_LENGTH is cut between characters" {
    const letters: [MAX_LENGTH][2]u8 = @splat("\u{0436}".*);
    var status: Status = .{};
    status.show(.failure, "a{name}", .{ .name = std.mem.sliceAsBytes(letters[0..]) });
    try testing.expectEqual(MAX_LENGTH - 1, status.text().len);
    try testing.expect(std.unicode.utf8ValidateSlice(status.text()));
}

test "a message of exactly MAX_LENGTH is shown whole" {
    const letters: [MAX_LENGTH]u8 = @splat('a');
    var status: Status = .{};
    status.show(.info, "{name}", .{ .name = letters[0..] });
    try testing.expectEqual(MAX_LENGTH, status.text().len);
}

test "an edit clears what Save showed, but no other message" {
    var status: Status = .{};
    status.show(.saved, "Changes saved", .{});
    status.clearSaved();
    try testing.expectEqualStrings("", status.text());
    status.show(.success, "Added", .{});
    status.clearSaved();
    try testing.expectEqualStrings("Added", status.text());
}
