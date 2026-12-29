//! Runs work on one-shot background threads that share only a counted cell with their owner, so either may end first.
const std = @import("std");
const detached = @import("detached.zig");
const handoff = @import("handoff.zig");

/// One run at a time and its newest result, for an owner on one thread, which may deinit mid-run: the run then frees what's left.
/// `destroy_result`: frees a result nobody takes.
pub fn Job(comptime Result: type, comptime destroy_result: fn (std.mem.Allocator, *Result) void) type {
    return struct {
        /// Null until the first run; shared with each run's thread from then on.
        cell: ?*Cell = null,

        const Self = @This();
        const Cell = Shared(State);

        const State = struct {
            /// Set by a run when nothing arrived; cleared by takeFailure.
            has_failed: std.atomic.Value(bool) = .init(false),
            /// Filled by a run, emptied by the owner.
            result: handoff.Slot(Result) = .{},

            fn deinit(state: *State, allocator: std.mem.Allocator) void {
                if (state.result.take()) |result| destroy_result(allocator, result);
            }
        };

        /// What a run's work is handed in place of its owner.
        pub const Run = struct {
            cell: *Cell,

            /// The one start was given, which results come from.
            pub fn allocator(run: Run) std.mem.Allocator {
                return run.cell.allocator;
            }

            /// `result` passes to the job, which frees it if a newer one replaces it or nobody takes it.
            pub fn deliver(run: Run, result: *Result) void {
                if (run.cell.state.result.put(result)) |replaced| destroy_result(run.cell.allocator, replaced);
            }

            /// Once the work has logged why nothing arrived.
            pub fn fail(run: Run) void {
                run.cell.state.has_failed.store(true, .release);
            }

            /// Ends a run begun with beginHere.
            pub fn end(run: Run) void {
                run.cell.release();
            }
        };

        /// Gives up the owner's share; a run still going frees the rest as it ends.
        pub fn deinit(self: *Self) void {
            if (self.cell) |cell| cell.release();
            self.cell = null;
        }

        pub fn isBusy(self: *const Self) bool {
            const cell = self.cell orelse return false;
            return cell.runCount() > 0;
        }

        /// Owner's thread, while not busy: calls `work(run, args...)` on a thread of its own.
        /// `allocator`: thread-safe, and the same at each start.
        /// `args`: passed to the run once this returns, and still the caller's if it fails.
        pub fn start(self: *Self, allocator: std.mem.Allocator, comptime work: anytype, args: anytype) !void {
            std.debug.assert(!self.isBusy());
            const cell = try Cell.ensure(&self.cell, allocator);
            try cell.spawn(Run, work, args);
        }

        /// A run on the caller's own thread, ended with Run.end; for tests standing in for a run's thread.
        pub fn beginHere(self: *Self, allocator: std.mem.Allocator) !Run {
            const cell = try Cell.ensure(&self.cell, allocator);
            cell.retain();
            return .{ .cell = cell };
        }

        /// Owner's thread; the caller owns the result.
        pub fn take(self: *Self) ?*Result {
            const cell = self.cell orelse return null;
            return cell.state.result.take();
        }

        pub fn hasResult(self: *const Self) bool {
            const cell = self.cell orelse return false;
            return !cell.state.result.isEmpty();
        }

        /// Owner's thread: whether a run failed since this was last asked.
        pub fn takeFailure(self: *Self) bool {
            const cell = self.cell orelse return false;
            return cell.state.has_failed.swap(false, .acq_rel);
        }
    };
}

/// Runs started any number at a time, whose results wait together for an owner on one thread, which may deinit mid-run: the runs then free what's left.
/// `Result`: has a `next: ?*Result` field for the stack's use.
/// `destroy_result`: frees a result nobody takes.
pub fn Queue(comptime Result: type, comptime destroy_result: fn (std.mem.Allocator, *Result) void) type {
    return struct {
        /// Null until the first run; shared with each run's thread from then on.
        cell: ?*Cell = null,

        const Self = @This();
        const Cell = Shared(State);

        const State = struct {
            /// Pushed by runs, emptied by the owner.
            results: handoff.Stack(Result) = .{},

            fn deinit(state: *State, allocator: std.mem.Allocator) void {
                var next = state.results.takeAll();
                while (next) |result| {
                    next = result.next;
                    destroy_result(allocator, result);
                }
            }
        };

        /// What a run's work is handed in place of its owner.
        pub const Run = struct {
            cell: *Cell,

            /// The one start was given, which results come from.
            pub fn allocator(run: Run) std.mem.Allocator {
                return run.cell.allocator;
            }

            /// `result` passes to the queue, which frees it if nobody takes it.
            pub fn push(run: Run, result: *Result) void {
                run.cell.state.results.push(result);
            }

            /// Ends a run begun with beginHere.
            pub fn end(run: Run) void {
                run.cell.release();
            }
        };

        /// Gives up the owner's share; runs still going free the rest as the last one ends.
        pub fn deinit(self: *Self) void {
            if (self.cell) |cell| cell.release();
            self.cell = null;
        }

        /// Owner's thread; only it starts runs, so a run can't start between this and the next start.
        pub fn runCount(self: *const Self) u32 {
            const cell = self.cell orelse return 0;
            return cell.runCount();
        }

        /// Owner's thread: calls `work(run, args...)` on a thread of its own.
        /// `allocator`: thread-safe, and the same at each start.
        /// `args`: passed to the run once this returns, and still the caller's if it fails.
        pub fn start(self: *Self, allocator: std.mem.Allocator, comptime work: anytype, args: anytype) !void {
            const cell = try Cell.ensure(&self.cell, allocator);
            try cell.spawn(Run, work, args);
        }

        /// A run on the caller's own thread, ended with Run.end; for tests standing in for a run's thread.
        pub fn beginHere(self: *Self, allocator: std.mem.Allocator) !Run {
            const cell = try Cell.ensure(&self.cell, allocator);
            cell.retain();
            return .{ .cell = cell };
        }

        /// Owner's thread: the results pushed since the last call, oldest first through `next`; the caller owns each.
        pub fn takeAll(self: *Self) ?*Result {
            const cell = self.cell orelse return null;
            return cell.state.results.takeAll();
        }
    };
}

/// Freed by whichever of the owner and its runs lets go last.
/// `State`: defaults for every field, and `deinit(state, allocator)` to free what's left in it.
fn Shared(comptime State: type) type {
    return struct {
        /// Thread-safe, as the owner and every run use it.
        allocator: std.mem.Allocator,
        /// One for the owner, and one for each run still going.
        references: std.atomic.Value(u32) = .init(1),
        state: State = .{},

        const Self = @This();

        /// Owner's thread: the cell in `slot`, created there with `allocator` if there's none yet.
        fn ensure(slot: *?*Self, allocator: std.mem.Allocator) !*Self {
            if (slot.*) |cell| return cell;
            const cell = try allocator.create(Self);
            cell.* = .{ .allocator = allocator };
            slot.* = cell;
            return cell;
        }

        fn runCount(self: *const Self) u32 {
            return self.references.load(.acquire) - 1;
        }

        fn retain(self: *Self) void {
            _ = self.references.fetchAdd(1, .monotonic);
        }

        fn release(self: *Self) void {
            if (self.references.fetchSub(1, .acq_rel) != 1) return;
            self.state.deinit(self.allocator);
            self.allocator.destroy(self);
        }

        /// Owner's thread, which still holds its share, so a failed spawn's release never frees the cell.
        fn spawn(self: *Self, comptime Run: type, comptime work: anytype, args: anytype) !void {
            self.retain();
            errdefer self.release();
            try detached.spawn(Thread(Run, work, @TypeOf(args)).run, .{ self, args });
        }

        /// `work` takes a Run, then the fields of `Args`.
        fn Thread(comptime Run: type, comptime work: anytype, comptime Args: type) type {
            return struct {
                fn run(self: *Self, args: Args) void {
                    defer self.release();
                    @call(.auto, work, .{Run{ .cell = self }} ++ args);
                }
            };
        }
    };
}

const testing = std.testing;

const THREAD_WAIT_MS = 5000;
const QUEUED_RUN_COUNT = 8;

const TestResult = struct {
    value: u32,
    next: ?*TestResult = null,
};

const TestJob = Job(TestResult, destroyTestResult);
const TestQueue = Queue(TestResult, destroyTestResult);

fn destroyTestResult(allocator: std.mem.Allocator, result: *TestResult) void {
    allocator.destroy(result);
}

fn deliverOnceSet(run: TestJob.Run, gate: *std.Io.Event, result: *TestResult) void {
    gate.waitUncancelable(testing.io);
    run.deliver(result);
}

fn pushResult(run: TestQueue.Run, result: *TestResult) void {
    run.push(result);
}

test "a job's owner may deinit mid-run, and the run then frees what it delivers" {
    var job: TestJob = .{};
    var gate: std.Io.Event = .unset;
    const result = try testing.allocator.create(TestResult);
    result.* = .{ .value = 1 };
    job.start(testing.allocator, deliverOnceSet, .{ &gate, result }) catch |err| {
        testing.allocator.destroy(result);
        return err;
    };
    try testing.expect(job.isBusy());
    job.deinit();
    gate.set(testing.io);
    try testing.expect(detached.waitForAll(testing.io, THREAD_WAIT_MS));
}

test "a job hands over its run's result, and is busy only while the run goes" {
    var job: TestJob = .{};
    defer job.deinit();
    var gate: std.Io.Event = .unset;
    const result = try testing.allocator.create(TestResult);
    result.* = .{ .value = 2 };
    job.start(testing.allocator, deliverOnceSet, .{ &gate, result }) catch |err| {
        testing.allocator.destroy(result);
        return err;
    };
    gate.set(testing.io);
    try testing.expect(detached.waitForAll(testing.io, THREAD_WAIT_MS));
    try testing.expect(!job.isBusy());
    const taken = job.take() orelse return error.TestUnexpectedResult;
    defer testing.allocator.destroy(taken);
    try testing.expectEqual(2, taken.value);
    try testing.expect(job.take() == null);
}

test "a newer delivery frees the result it replaces, and deinit frees one never taken" {
    var job: TestJob = .{};
    defer job.deinit();
    const run = try job.beginHere(testing.allocator);
    defer run.end();
    for (0..2) |i| {
        const result = try testing.allocator.create(TestResult);
        result.* = .{ .value = @intCast(i) };
        run.deliver(result);
    }
    try testing.expect(job.hasResult());
    try testing.expect(job.isBusy());
}

test "a failed run is reported once" {
    var job: TestJob = .{};
    defer job.deinit();
    try testing.expect(!job.takeFailure());
    const run = try job.beginHere(testing.allocator);
    run.fail();
    run.end();
    try testing.expect(job.takeFailure());
    try testing.expect(!job.takeFailure());
}

test "a queue keeps every result its runs push at once" {
    var queue: TestQueue = .{};
    defer queue.deinit();
    for (0..QUEUED_RUN_COUNT) |i| {
        const result = try testing.allocator.create(TestResult);
        result.* = .{ .value = @intCast(i) };
        queue.start(testing.allocator, pushResult, .{result}) catch |err| {
            testing.allocator.destroy(result);
            return err;
        };
    }
    try testing.expect(detached.waitForAll(testing.io, THREAD_WAIT_MS));
    try testing.expectEqual(0, queue.runCount());

    var count: usize = 0;
    var next = queue.takeAll();
    while (next) |result| {
        next = result.next;
        testing.allocator.destroy(result);
        count += 1;
    }
    try testing.expectEqual(QUEUED_RUN_COUNT, count);
}

test "a queue's deinit frees the results never taken" {
    var queue: TestQueue = .{};
    defer queue.deinit();
    const run = try queue.beginHere(testing.allocator);
    defer run.end();
    try testing.expectEqual(1, queue.runCount());
    for (0..2) |i| {
        const result = try testing.allocator.create(TestResult);
        result.* = .{ .value = @intCast(i) };
        run.push(result);
    }
}
