//! Downloading the found release, checking it against the signed checksums, and handing over to it.
const std = @import("std");
const http_client = @import("../platform/http_client.zig");
const mailbox_mod = @import("../platform/mailbox.zig");
const detached_start = @import("../platform/detached_start.zig");
const detached = @import("../util/detached.zig");
const arguments = @import("../arguments.zig");
const events = @import("../events.zig");
const release = @import("release.zig");
const os_release = @import("os_release.zig");
const signature = @import("signature.zig");
const swap = @import("swap.zig");
const log = @import("../log.zig");

const Dir = std.Io.Dir;
const Found = release.Found;
const Kind = release.Kind;
const Sha256 = std.crypto.hash.sha2.Sha256;
const slog = log.Scoped("update");

pub const detectKind = os_release.detectKind;

/// installer/eve-maj-preview.iss waits for the app to exit, then starts it again for /relaunch=1.
const INSTALLER_ARGUMENTS = [_][:0]const u8{ "/VERYSILENT", "/SUPPRESSMSGBOXES", "/NORESTART", "/relaunch=1" };
const PROGRESS_STEP_BYTES = 256 * 1024;
const FILE_BUFFER_BYTES = 64 * 1024;

pub const Stage = enum(u8) { idle, downloading, verifying, installing, restarting, failed };

/// Why the last install stopped.
pub const Failure = enum(u8) {
    none,
    download,
    /// The checksums' signature or the file's checksum didn't match.
    verify,
    install,
    /// Installed, but the new version couldn't be started.
    restart,
};

/// Posted to `mailbox` as knots commands, which carry no pointer.
pub const Notify = struct {
    mailbox: mailbox_mod.Mailbox,
    /// Posted after each stage and every PROGRESS_STEP_BYTES.
    progress_command: usize,
    /// Posted once the new version is starting, so the app exits.
    ready_command: usize,
};

/// App's, lent to the configuration window, since its thread can outlive the window that started it.
pub const Install = struct {
    /// Set by start on the main thread, then moved on by the install thread.
    stage: std.atomic.Value(Stage) = .init(.idle),
    /// Cleared by start on the main thread, set by the install thread when it stops.
    failure: std.atomic.Value(Failure) = .init(.none),
    /// Zeroed by start on the main thread, counted up by the install thread.
    received_bytes: std.atomic.Value(u64) = .init(0),
    /// Set by start on the main thread; the update notice and the startup splash read it.
    total_bytes: std.atomic.Value(u64) = .init(0),

    /// From 0 to 1, nearly all of it the download; 0 once it has failed.
    pub fn doneFraction(self: *const Install) f32 {
        return switch (self.stage.load(.acquire)) {
            .idle, .failed => 0,
            .downloading => blk: {
                const total_bytes = self.total_bytes.load(.acquire);
                if (total_bytes == 0) break :blk 0;
                const received_bytes: f32 = @floatFromInt(self.received_bytes.load(.acquire));
                break :blk @min(1, received_bytes / @as(f32, @floatFromInt(total_bytes)));
            },
            .verifying, .installing, .restarting => 1,
        };
    }

    pub fn isRunning(self: *const Install) bool {
        return switch (self.stage.load(.acquire)) {
            .idle, .failed => false,
            .downloading, .verifying, .installing, .restarting => true,
        };
    }

    /// The new version is starting, so this copy should exit.
    pub fn hasHandedOver(self: *const Install) bool {
        return self.stage.load(.acquire) == .restarting;
    }

    /// Main thread only; false if it didn't start, logged unless one is already running. `found` is copied.
    /// `notify`: null when the caller watches the Install itself, as the install at startup does.
    pub fn start(self: *Install, allocator: std.mem.Allocator, io: std.Io, found: Found, kind: Kind, notify: ?Notify) bool {
        if (self.isRunning()) return false;
        const files = release.filesFor(found, kind) orelse {
            slog.warn("Failed to install {s}: it lacks a file for a {s} copy, or signed checksums", .{ found.version, @tagName(kind) });
            return false;
        };
        const job = Job.create(allocator, io, kind, found.version, files, notify) catch |err| {
            slog.err("Failed to prepare to install {s}: {}", .{ found.version, err });
            return false;
        };
        self.failure.store(.none, .release);
        self.received_bytes.store(0, .release);
        self.total_bytes.store(files.asset.size_bytes, .release);
        self.stage.store(.downloading, .release);
        detached.spawn(run, .{ self, job }) catch |err| {
            slog.err("Failed to start the update install thread: {}", .{err});
            job.destroy();
            self.stage.store(.idle, .release);
            return false;
        };
        slog.info("Installing {s} as a {s} copy", .{ found.version, @tagName(kind) });
        return true;
    }
};

/// What the install thread works from; it destroys it.
const Job = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    /// Holds the strings below and the thread's downloads.
    arena: std.heap.ArenaAllocator,
    kind: Kind,
    /// Borrows from arena.
    version: []const u8 = "",
    /// Borrows from arena.
    files: release.Files = undefined,
    notify: ?Notify,

    /// Copies `version` and `files`.
    fn create(allocator: std.mem.Allocator, io: std.Io, kind: Kind, version: []const u8, files: release.Files, notify: ?Notify) !*Job {
        const job = try allocator.create(Job);
        errdefer allocator.destroy(job);
        job.* = .{ .allocator = allocator, .io = io, .arena = .init(allocator), .kind = kind, .notify = notify };
        errdefer job.arena.deinit();
        const arena = job.arena.allocator();
        job.version = try arena.dupe(u8, version);
        job.files = try files.clone(arena);
        return job;
    }

    fn destroy(self: *Job) void {
        self.arena.deinit();
        self.allocator.destroy(self);
    }
};

/// Writes a download to its file, hashing and counting it on the way.
const Download = struct {
    install: *Install,
    notify: ?Notify,
    writer: *std.Io.Writer,
    hasher: Sha256 = .init(.{}),
    received_bytes: u64 = 0,
    expected_bytes: u64,
    /// Where the last progress post was sent.
    posted_bytes: u64 = 0,

    fn write(context: *anyopaque, chunk: []const u8) anyerror!void {
        const self: *Download = @ptrCast(@alignCast(context));
        if (self.received_bytes + chunk.len > self.expected_bytes) return error.SizeMismatch;
        self.hasher.update(chunk);
        try self.writer.writeAll(chunk);
        self.received_bytes += chunk.len;
        self.install.received_bytes.store(self.received_bytes, .release);
        if (self.received_bytes - self.posted_bytes < PROGRESS_STEP_BYTES) return;
        self.posted_bytes = self.received_bytes;
        postProgress(self.notify);
    }
};

/// The install thread's entry point.
fn run(install: *Install, job: *Job) void {
    defer job.destroy();
    if (handOver(install, job)) |failure| {
        install.failure.store(failure, .release);
        install.stage.store(.failed, .release);
        postProgress(job.notify);
        return;
    }
    install.stage.store(.restarting, .release);
    slog.info("Handed over to {s}, exiting", .{job.version});
    postReady(job.notify);
}

/// Null once the new version is starting; else why it stopped, having logged it.
fn handOver(install: *Install, job: *Job) ?Failure {
    const io = job.io;
    const arena = job.arena.allocator();
    const asset = job.files.asset;
    var executable_path_buffer: [Dir.max_path_bytes]u8 = undefined;
    const executable_path = swap.selfExecutablePath(io, &executable_path_buffer) catch |err| {
        slog.err("Failed to find the exe to update: {}", .{err});
        return .install;
    };
    const executable_dir_path = Dir.path.dirname(executable_path) orelse {
        slog.err("Failed to find the folder of '{s}' to update", .{executable_path});
        return .install;
    };
    var executable_dir = Dir.openDirAbsolute(io, executable_dir_path, .{}) catch |err| {
        slog.err("Failed to open '{s}' to update: {}", .{ executable_dir_path, err });
        return .install;
    };
    defer executable_dir.close(io);
    var staging = swap.openStaging(io, executable_dir) catch |err| {
        slog.err("Failed to make the '{s}' folder in '{s}': {}", .{ swap.STAGING_DIR, executable_dir_path, err });
        return .install;
    };
    defer staging.close(io);

    // Each of these logs its own failure.
    var session = http_client.Session.init() catch return .download;
    defer session.deinit();
    const sums = session.fetch(arena, job.files.sums.url, .{}) catch return .download;
    const signature_text = session.fetch(arena, job.files.signature.url, .{}) catch return .download;

    signature.verify(sums, signature_text, signature.PUBLIC_KEY) catch |err| {
        slog.err("Failed to verify {s}'s checksums against the release key: {}", .{ job.version, err });
        return .verify;
    };
    const expected = signature.findDigest(sums, asset.name) orelse {
        slog.err("Failed to find '{s}' in {s}'s checksums", .{ asset.name, job.version });
        return .verify;
    };
    const actual = downloadAsset(install, job, &session, staging) catch |err| {
        slog.err("Failed to download '{s}': {}", .{ asset.name, err });
        return .download;
    };
    install.stage.store(.verifying, .release);
    postProgress(job.notify);
    if (!std.mem.eql(u8, &expected, &actual)) {
        slog.err("Failed to verify '{s}': its checksum isn't the signed one", .{asset.name});
        return .verify;
    }

    install.stage.store(.installing, .release);
    postProgress(job.notify);
    switch (job.kind) {
        .installed => startInstaller(arena, executable_dir_path, asset.name) catch |err| {
            slog.err("Failed to start {s}'s installer: {}", .{ job.version, err });
            return .install;
        },
        .portable, .linux_archive => {
            swap.apply(io, arena, executable_dir, staging, asset.name, executable_path) catch |err| {
                slog.err("Failed to put {s} in place: {}", .{ job.version, err });
                return .install;
            };
            detached_start.start(arena, executable_path, &.{arguments.AFTER_UPDATE}) catch |err| {
                slog.err("Failed to start {s} after putting it in place: {}", .{ job.version, err });
                return .restart;
            };
        },
    }
    return null;
}

/// The downloaded file's checksum; refuses one longer or shorter than its listed size.
fn downloadAsset(install: *Install, job: *Job, session: *const http_client.Session, staging: Dir) !signature.Digest {
    const io = job.io;
    const asset = job.files.asset;
    const file = try staging.createFile(io, asset.name, .{});
    defer file.close(io);
    var buffer: [FILE_BUFFER_BYTES]u8 = undefined;
    var file_writer = file.writer(io, &buffer);
    var download: Download = .{ .install = install, .notify = job.notify, .writer = &file_writer.interface, .expected_bytes = asset.size_bytes };
    try session.download(job.arena.allocator(), asset.url, .{ .context = &download, .write = Download.write });
    try file_writer.interface.flush();
    if (download.received_bytes != asset.size_bytes) return error.SizeMismatch;
    return download.hasher.finalResult();
}

fn startInstaller(arena: std.mem.Allocator, executable_dir_path: []const u8, installer_name: []const u8) !void {
    const installer_path = try Dir.path.join(arena, &.{ executable_dir_path, swap.STAGING_DIR, installer_name });
    try detached_start.start(arena, installer_path, &INSTALLER_ARGUMENTS);
}

fn postProgress(notify: ?Notify) void {
    const target = notify orelse return;
    events.AppEvent.post(.{ .knots_command = target.progress_command }, target.mailbox) catch |err| {
        slog.warn("Failed to report the update's progress: {}", .{err});
    };
}

fn postReady(notify: ?Notify) void {
    const target = notify orelse return;
    events.AppEvent.post(.{ .knots_command = target.ready_command }, target.mailbox) catch |err| {
        slog.err("Failed to report that the update is ready, so the app won't restart into it: {}", .{err});
    };
}
