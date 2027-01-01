//! Where a followed log is read next and how often, as EVE appends to it or something else rewrites it; no I/O.
const std = @import("std");

pub const Backoff = struct {
    /// Unchanged polls before the interval doubles.
    idle_threshold: u32,
    max_multiplier: u8,
};

/// Which polls read a log: one in every `count`, so logs that repeat each other can take different ones.
pub const Turn = struct {
    index: usize = 0,
    /// At least 1.
    count: usize = 1,

    pub fn isDue(self: Turn, poll_index: usize) bool {
        return poll_index % self.count == self.index % self.count;
    }
};

/// How often one log is read: on every `multiplier`th poll.
pub const Pace = struct {
    multiplier: u8 = 1,
    /// Unchanged polls since the multiplier last changed.
    idle_check_count: u32 = 0,
    /// Polls skipped since the last read.
    skipped_count: u32 = 0,

    /// Called each poll; whether this one reads.
    pub fn isDue(self: *Pace, backoff: Backoff) bool {
        self.skipped_count += 1;
        if (self.skipped_count < @min(self.multiplier, backoff.max_multiplier)) return false;
        self.skipped_count = 0;
        return true;
    }

    /// After a read found the size unchanged; returns the multiplier before it doubled, or null if it didn't.
    pub fn noteUnchanged(self: *Pace, backoff: Backoff) ?u8 {
        self.idle_check_count += 1;
        if (self.idle_check_count < backoff.idle_threshold or self.multiplier >= backoff.max_multiplier) return null;
        const old_multiplier = self.multiplier;
        self.multiplier = @min(self.multiplier *| 2, backoff.max_multiplier);
        self.idle_check_count = 0;
        return old_multiplier;
    }

    /// After a read found the file changed, so the next poll reads again.
    pub fn noteChanged(self: *Pace) void {
        self.idle_check_count = 0;
        self.multiplier = 1;
    }

    /// After a read failed, so a file that keeps failing is tried less often.
    pub fn noteFailed(self: *Pace, backoff: Backoff) void {
        self.multiplier = @min(self.multiplier *| 2, backoff.max_multiplier);
    }
};

pub const Growth = enum {
    /// The size is what the last caught-up read saw.
    unchanged,
    /// Smaller than what's already been read: EVE only appends, so something else rewrote the file, and replaying it would refire old events.
    shrank,
    grew,
};

/// A chunk the backward scan reads.
pub const Window = struct { start: u64, length: u64 };

/// The chunks a scan for the latest line reads, from the end back, each overlapping the one after it so a line split across them is whole in one.
pub const ScanWindows = struct {
    /// Where the next chunk ends.
    end: u64,
    /// The scan stops once a chunk would end at or before this, though the last one can start before it.
    floor: u64,
    chunk_size: u64,
    overlap: u64,

    /// `overlap` must be shorter than `chunk_size`, and both even, so a chatlog's chunks start on a character.
    pub fn init(file_size: u64, is_chatlog: bool, chunk_size: u64, overlap: u64, max_bytes: u64) ScanWindows {
        std.debug.assert(overlap < chunk_size and chunk_size % 2 == 0 and overlap % 2 == 0);
        return .{ .end = characterBoundary(is_chatlog, file_size), .floor = file_size -| max_bytes, .chunk_size = chunk_size, .overlap = overlap };
    }

    pub fn next(self: *ScanWindows) ?Window {
        if (self.end <= self.floor) return null;
        const length = @min(self.chunk_size, self.end);
        const start = self.end - length;
        self.end = if (start > 0) start + self.overlap else 0;
        return .{ .start = start, .length = length };
    }
};

/// `last_size` is the size when reads last caught up; `position` is how far they've read.
pub fn growth(size: u64, last_size: u64, position: u64) Growth {
    if (size == last_size) return .unchanged;
    if (size < position) return .shrank;
    return .grew;
}

/// An odd offset in a UTF-16 chatlog means EVE is mid-write, and starting there would misread everything after it.
pub fn characterBoundary(is_chatlog: bool, offset: u64) u64 {
    return if (is_chatlog) offset & ~@as(u64, 1) else offset;
}

const testing = std.testing;

const BACKOFF: Backoff = .{ .idle_threshold = 3, .max_multiplier = 4 };

test "logs sharing the polls are each read once a round, on different polls" {
    for (0..8) |poll_index| {
        var due_count: usize = 0;
        for (0..4) |index| {
            const turn: Turn = .{ .index = index, .count = 4 };
            if (turn.isDue(poll_index)) due_count += 1;
        }
        try testing.expectEqual(1, due_count);
    }
}

test "a round shorter than the logs sharing it still reads them all" {
    const last: Turn = .{ .index = 9, .count = 4 };
    try testing.expect(last.isDue(1) and last.isDue(5) and !last.isDue(2));
}

test "a log with every poll to itself is always due" {
    const turn: Turn = .{};
    for (0..3) |poll_index| try testing.expect(turn.isDue(poll_index));
}

test "a pace doubles after idle_threshold unchanged reads, up to max_multiplier" {
    var pace: Pace = .{};
    try testing.expect(pace.noteUnchanged(BACKOFF) == null);
    try testing.expect(pace.noteUnchanged(BACKOFF) == null);
    try testing.expectEqual(1, pace.noteUnchanged(BACKOFF));
    try testing.expectEqual(2, pace.multiplier);
    for (0..2) |_| try testing.expect(pace.noteUnchanged(BACKOFF) == null);
    try testing.expectEqual(2, pace.noteUnchanged(BACKOFF));
    for (0..6) |_| try testing.expect(pace.noteUnchanged(BACKOFF) == null);
    try testing.expectEqual(4, pace.multiplier);
}

test "a change reads on every poll again" {
    var pace: Pace = .{ .multiplier = 4, .idle_check_count = 2 };
    pace.noteChanged();
    try testing.expectEqual(1, pace.multiplier);
    try testing.expect(pace.noteUnchanged(BACKOFF) == null);
}

test "a pace reads once every multiplier polls" {
    var pace: Pace = .{ .multiplier = 3 };
    var read_count: usize = 0;
    for (0..9) |_| {
        if (pace.isDue(BACKOFF)) read_count += 1;
    }
    try testing.expectEqual(3, read_count);
}

test "a pace never waits longer than max_multiplier polls, even if the backoff shrank" {
    var pace: Pace = .{ .multiplier = 8 };
    var read_count: usize = 0;
    for (0..8) |_| {
        if (pace.isDue(BACKOFF)) read_count += 1;
    }
    try testing.expectEqual(2, read_count);
}

test "failed reads double the multiplier up to max_multiplier" {
    var pace: Pace = .{};
    pace.noteFailed(BACKOFF);
    try testing.expectEqual(2, pace.multiplier);
    pace.noteFailed(BACKOFF);
    pace.noteFailed(BACKOFF);
    try testing.expectEqual(4, pace.multiplier);
}

test "growth tells an append from a rewrite" {
    try testing.expectEqual(Growth.unchanged, growth(100, 100, 100));
    try testing.expectEqual(Growth.grew, growth(150, 100, 100));
    try testing.expectEqual(Growth.shrank, growth(40, 100, 100));
    // Still catching up: reads stopped short of a size already seen.
    try testing.expectEqual(Growth.grew, growth(150, 100, 120));
}

test "a chatlog offset rounds down to a whole character, a gamelog's doesn't" {
    try testing.expectEqual(10, characterBoundary(true, 11));
    try testing.expectEqual(10, characterBoundary(true, 10));
    try testing.expectEqual(11, characterBoundary(false, 11));
}

test "scan windows run back from the end, each overlapping the next by overlap" {
    var windows: ScanWindows = .init(100, false, 40, 10, 1000);
    const expected = [_]Window{ .{ .start = 60, .length = 40 }, .{ .start = 30, .length = 40 }, .{ .start = 0, .length = 40 } };
    for (expected) |window| try testing.expectEqual(window, windows.next().?);
    try testing.expect(windows.next() == null);
}

test "a chatlog's scan windows start on a character" {
    var windows: ScanWindows = .init(101, true, 40, 10, 1000);
    while (windows.next()) |window| try testing.expect(window.start % 2 == 0 and window.length % 2 == 0);
}

test "scan windows stop at max_bytes from the end" {
    var windows: ScanWindows = .init(1000, false, 40, 10, 100);
    var lowest: u64 = 1000;
    while (windows.next()) |window| lowest = window.start;
    try testing.expect(lowest < 1000 - 100 + 40);
    try testing.expect(lowest >= 1000 - 100 - 40);
}

test "a file smaller than a chunk is read in one window" {
    var windows: ScanWindows = .init(25, false, 40, 10, 1000);
    try testing.expectEqual(Window{ .start = 0, .length = 25 }, windows.next().?);
    try testing.expect(windows.next() == null);
}

test "an empty file has no scan windows" {
    var windows: ScanWindows = .init(0, true, 40, 10, 1000);
    try testing.expect(windows.next() == null);
}
