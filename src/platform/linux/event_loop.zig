//! The main thread's loop off Windows: a Mailbox's posts arrive through a pipe from any thread, and its timers by the loop's own clock.
const std = @import("std");
const clock = @import("../clock.zig");
const mailbox_mod = @import("../mailbox.zig");
const log = @import("../../log.zig");

const Delivery = mailbox_mod.Delivery;
const slog = log.Scoped("event_loop");

/// Enough for the app's own timers.
pub const MAX_TIMERS = 16;
/// The X server's connection, the session bus and the configuration window's two.
const MAX_WATCHED = 4;
/// Posts read from the pipe at once.
const READ_BATCH = 32;

/// One post as it crosses the pipe; far below the pipe's atomic write size, so each write lands whole and posting threads need no lock.
const Record = extern struct { kind: usize, payload: usize };

const Timer = struct {
    id: usize,
    interval_ms: u32,
    /// Ticks ms when it next fires.
    due_ms: u64,
};

pub const EventLoop = struct {
    /// Main thread only.
    read_fd: std.c.fd_t,
    /// Any thread.
    write_fd: std.c.fd_t,
    /// Main thread only.
    timers: [MAX_TIMERS]?Timer = @splat(null),
    /// Main thread only; set by Mailbox.requestQuit, and read by the entry point's loop.
    has_quit_request: bool = false,

    pub fn init() !EventLoop {
        var fds: [2]std.c.fd_t = undefined;
        if (std.c.pipe2(&fds, .{ .NONBLOCK = true, .CLOEXEC = true }) != 0) return error.PipeFailed;
        return .{ .read_fd = fds[0], .write_fd = fds[1] };
    }

    pub fn deinit(self: *EventLoop) void {
        _ = std.c.close(self.read_fd);
        _ = std.c.close(self.write_fd);
    }

    pub fn mailbox(self: *EventLoop) mailbox_mod.Mailbox {
        return .{ .impl = .{ .loop = self } };
    }

    /// Blocks until a post, a due timer, `timeout_ms` (-1 for none) or a readable fd of `watched`, whose `revents` it fills in.
    /// `deliver`: called with `context` for each post and due timer.
    pub fn wait(self: *EventLoop, watched: []std.c.pollfd, timeout_ms: c_int, context: anytype, comptime deliver: fn (@TypeOf(context), Delivery) void) !void {
        var fds: [1 + MAX_WATCHED]std.c.pollfd = undefined;
        if (watched.len > MAX_WATCHED) return error.TooManyWatched;
        fds[0] = .{ .fd = self.read_fd, .events = std.c.POLL.IN, .revents = 0 };
        @memcpy(fds[1..][0..watched.len], watched);
        const timer_ms = self.msUntilNextTimer();
        const limit = if (timer_ms < 0) timeout_ms else if (timeout_ms < 0) timer_ms else @min(timer_ms, timeout_ms);
        if (std.c.poll(&fds, @intCast(1 + watched.len), limit) < 0) {
            if (std.c.errno(-1) == .INTR) return;
            return error.PollFailed;
        }
        for (watched, fds[1..][0..watched.len]) |*mine, polled| mine.revents = polled.revents;
        if (fds[0].revents & std.c.POLL.IN != 0) self.drainPosts(context, deliver);
        self.fireDueTimers(context, deliver);
    }

    /// -1, which poll reads as forever, when no timer runs.
    fn msUntilNextTimer(self: *const EventLoop) c_int {
        var soonest: ?u64 = null;
        for (self.timers) |slot| {
            const timer = slot orelse continue;
            soonest = if (soonest) |found| @min(found, timer.due_ms) else timer.due_ms;
        }
        const due_ms = soonest orelse return -1;
        return std.math.cast(c_int, due_ms -| clock.Ticks.now().ms) orelse std.math.maxInt(c_int);
    }

    /// `context`: as wait's.
    fn drainPosts(self: *const EventLoop, context: anytype, comptime deliver: fn (@TypeOf(context), Delivery) void) void {
        var records: [READ_BATCH]Record = undefined;
        const bytes = std.mem.sliceAsBytes(&records);
        while (true) {
            const read_count = std.c.read(self.read_fd, bytes.ptr, bytes.len);
            if (read_count <= 0) {
                switch (std.c.errno(read_count)) {
                    // Empty, as the pipe doesn't block, or interrupted, which the next poll tries again.
                    .SUCCESS, .AGAIN, .INTR => {},
                    else => |err| slog.err("Failed to read what other threads posted: {}", .{err}),
                }
                return;
            }
            const record_count = @as(usize, @intCast(read_count)) / @sizeOf(Record);
            for (records[0..record_count]) |record| {
                const kind = std.math.cast(u32, record.kind) orelse continue;
                deliver(context, .{ .posted = .{ .kind = kind, .payload = record.payload } });
            }
            if (record_count < READ_BATCH) return;
        }
    }

    /// Each due timer is rescheduled before it's delivered, so `deliver` may stop or restart it.
    fn fireDueTimers(self: *EventLoop, context: anytype, comptime deliver: fn (@TypeOf(context), Delivery) void) void {
        const now_ms = clock.Ticks.now().ms;
        for (&self.timers) |*slot| {
            const timer = if (slot.*) |*running| running else continue;
            if (timer.due_ms > now_ms) continue;
            timer.due_ms = now_ms + timer.interval_ms;
            deliver(context, .{ .timer = timer.id });
        }
    }

    fn slotOf(self: *EventLoop, id: usize) ?*?Timer {
        for (&self.timers) |*slot| {
            const timer = slot.* orelse continue;
            if (timer.id == id) return slot;
        }
        return null;
    }

    fn freeSlot(self: *EventLoop) ?*?Timer {
        for (&self.timers) |*slot| {
            if (slot.* == null) return slot;
        }
        return null;
    }
};

pub const Mailbox = struct {
    loop: *EventLoop,

    pub fn post(self: Mailbox, kind: u32, payload: usize) !void {
        const record: Record = .{ .kind = kind, .payload = payload };
        const bytes = std.mem.asBytes(&record);
        if (std.c.write(self.loop.write_fd, bytes.ptr, bytes.len) != bytes.len) return error.PostFailed;
    }

    pub fn startTimer(self: Mailbox, id: usize, interval_ms: u32) !void {
        const slot = self.loop.slotOf(id) orelse self.loop.freeSlot() orelse return error.SetTimerFailed;
        slot.* = .{ .id = id, .interval_ms = interval_ms, .due_ms = clock.Ticks.now().ms + interval_ms };
    }

    pub fn stopTimer(self: Mailbox, id: usize) void {
        const slot = self.loop.slotOf(id) orelse return;
        slot.* = null;
    }

    pub fn requestQuit(self: Mailbox) void {
        self.loop.has_quit_request = true;
    }
};

const testing = std.testing;

/// What a test's waits delivered, in order.
const Collected = struct {
    deliveries: [READ_BATCH * 2]Delivery = undefined,
    delivery_count: usize = 0,

    fn add(self: *Collected, delivery: Delivery) void {
        if (self.delivery_count == self.deliveries.len) return;
        self.deliveries[self.delivery_count] = delivery;
        self.delivery_count += 1;
    }

    fn slice(self: *const Collected) []const Delivery {
        return self.deliveries[0..self.delivery_count];
    }
};

fn postFromThread(mailbox: mailbox_mod.Mailbox) !void {
    try mailbox.post(7, 42);
}

test "a post from another thread arrives with its kind and payload" {
    var loop: EventLoop = try .init();
    defer loop.deinit();
    const thread = try std.Thread.spawn(.{}, postFromThread, .{loop.mailbox()});
    thread.join();
    var collected: Collected = .{};
    try loop.wait(&.{}, -1, &collected, Collected.add);
    try testing.expectEqualSlices(Delivery, &.{.{ .posted = .{ .kind = 7, .payload = 42 } }}, collected.slice());
}

test "a running timer fires, and a stopped one never does" {
    var loop: EventLoop = try .init();
    defer loop.deinit();
    const mailbox = loop.mailbox();
    try mailbox.startTimer(1, 1);
    try mailbox.startTimer(2, 1);
    mailbox.stopTimer(2);
    var collected: Collected = .{};
    while (collected.delivery_count == 0) try loop.wait(&.{}, -1, &collected, Collected.add);
    try testing.expectEqualSlices(Delivery, &.{.{ .timer = 1 }}, collected.slice());
}

test "restarting a timer keeps one slot, and a full table refuses another" {
    var loop: EventLoop = try .init();
    defer loop.deinit();
    const mailbox = loop.mailbox();
    for (0..MAX_TIMERS) |id| try mailbox.startTimer(id, 1000);
    try mailbox.startTimer(0, 500);
    try testing.expectError(error.SetTimerFailed, mailbox.startTimer(MAX_TIMERS, 1000));
}

test "a full queue refuses a post rather than blocking" {
    var loop: EventLoop = try .init();
    defer loop.deinit();
    const mailbox = loop.mailbox();
    var posted_count: usize = 0;
    while (mailbox.post(1, posted_count)) : (posted_count += 1) {} else |err| try testing.expectEqual(error.PostFailed, err);
    try testing.expect(posted_count > 0);
}
