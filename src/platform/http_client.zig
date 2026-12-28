//! One-shot HTTPS requests, each bounded by timeouts so none can hang its thread: WinHTTP on Windows, libcurl on Linux and macOS.
const std = @import("std");
const builtin = @import("builtin");
const strings = @import("../util/strings.zig");
const log = @import("../log.zig");

const slog = log.Scoped("http_client");

pub const USER_AGENT = "EVE-Maj-Preview";
/// For each phase on its own: resolving, connecting, sending and receiving on Windows; connecting, then any stall, on Linux.
pub const TIMEOUT_MS = 10_000;
/// Far above any feed's real reply; stops a misbehaving proxy streaming without end.
pub const MAX_BODY_BYTES = 16 * 1024 * 1024;
/// Enough for a JSON error, short of a captive portal's HTML page.
const MAX_LOGGED_BODY_BYTES = 200;

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/http_client.zig"),
    .linux => @import("linux/http_client.zig"),
    .macos => @import("macos/http_client.zig"),
    else => @compileError("Unsupported OS"),
};

pub const Header = struct {
    /// Borrows from the caller.
    name: []const u8,
    /// Borrows from the caller.
    value: []const u8,
};

pub const Verb = enum { get, post, put };

pub const FetchOptions = struct {
    /// Borrows from the caller.
    content_type: ?[]const u8 = null,
    /// Sent as the body; borrows from the caller.
    payload: ?[]const u8 = null,
    /// Null for POST with a payload, else GET.
    verb: ?Verb = null,
    /// Borrows from the caller.
    extra_headers: []const Header = &.{},
    /// How long the response may take, for a server that works before it answers; null for TIMEOUT_MS.
    receive_timeout_ms: ?c_int = null,
};

/// Where download sends a body as it arrives.
pub const ChunkSink = struct {
    context: *anyopaque,
    /// Called with each part of the body in order; an error stops the download.
    write: *const fn (context: *anyopaque, chunk: []const u8) anyerror!void,
};

pub const Response = struct {
    status: u32,
    /// Owned; freed in deinit.
    body: []u8,
    /// Where the response came from, after any redirects; owned, freed in deinit.
    url: [:0]u8,
    /// From a Retry-After header given in seconds.
    retry_after_seconds: ?u32 = null,

    pub fn deinit(self: *Response, allocator: std.mem.Allocator) void {
        allocator.free(self.body);
        allocator.free(self.url);
    }
};

/// Safe to share between threads.
pub const Session = struct {
    transport: impl.Transport,

    /// Logs its own failure.
    pub fn init() !Session {
        return .{ .transport = try .init() };
    }

    pub fn deinit(self: *Session) void {
        self.transport.deinit();
    }

    /// The body of a 200 response, which the caller frees; logs every failure itself.
    pub fn fetch(self: *const Session, allocator: std.mem.Allocator, url: []const u8, options: FetchOptions) ![]u8 {
        const response = try self.send(allocator, url, options);
        allocator.free(response.url);
        if (response.status != 200) {
            slog.warn("Failed to fetch '{s}': status {d}: {s}", .{ url, response.status, loggedBody(response.body) });
            allocator.free(response.body);
            return error.RequestFailed;
        }
        return response.body;
    }

    /// Follows redirects, to https only, and returns whatever status the final response has; logs every failure itself.
    pub fn send(self: *const Session, allocator: std.mem.Allocator, url: []const u8, options: FetchOptions) !Response {
        try requireHttps(url);
        return self.transport.send(allocator, url, options, null);
    }

    /// A GET whose 200 body goes to `sink` as it arrives rather than into memory; logs every failure itself.
    pub fn download(self: *const Session, allocator: std.mem.Allocator, url: []const u8, sink: ChunkSink) !void {
        try requireHttps(url);
        var response = try self.transport.send(allocator, url, .{}, sink);
        defer response.deinit(allocator);
        if (response.status != 200) {
            slog.warn("Failed to download '{s}': status {d}: {s}", .{ url, response.status, loggedBody(response.body) });
            return error.RequestFailed;
        }
    }
};

/// Once, before any thread sends a request; libcurl sets itself up here on Linux and macOS, as its first request otherwise would, unsafely.
pub fn startProcess() void {
    impl.startProcess();
}

/// The start of a response body, short enough to log.
pub fn loggedBody(body: []const u8) []const u8 {
    return body[0..@min(body.len, MAX_LOGGED_BODY_BYTES)];
}

/// The backends refuse a redirect to anything else.
fn requireHttps(url: []const u8) !void {
    if (strings.isHttpsUrl(url)) return;
    slog.err("Failed to fetch '{s}': only https is allowed", .{url});
    return error.InsecureUrl;
}
