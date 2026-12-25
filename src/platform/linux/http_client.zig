//! Linux's HTTP: libcurl, which follows redirects and the proxy environment variables, with connecting and each stall under a timeout.
const std = @import("std");
const curl = @import("curl.zig");
const http_client = @import("../http_client.zig");
const log = @import("../../log.zig");

const ChunkSink = http_client.ChunkSink;
const FetchOptions = http_client.FetchOptions;
const Response = http_client.Response;
const slog = log.Scoped("http_client");

const TIMEOUT_SECONDS = http_client.TIMEOUT_MS / std.time.ms_per_s;
const RETRY_AFTER = "retry-after:";
/// About as many as run at once: the feeds' threads, an update check and a portrait.
const MAX_IDLE_HANDLES = 4;

/// Holds nothing: each request takes a curl handle from g_idle_handles, so threads never share one.
pub const Transport = struct {
    pub fn init() !Transport {
        return .{};
    }

    pub fn deinit(self: *Transport) void {
        _ = self;
    }

    /// `sink` takes a 200 response's body, leaving Response.body empty; logs every failure itself.
    pub fn send(self: *const Transport, allocator: std.mem.Allocator, url: []const u8, options: FetchOptions, sink: ?ChunkSink) !Response {
        _ = self;
        var error_text: [curl.CURL_ERROR_SIZE]u8 = @splat(0);
        return sendUnlogged(allocator, url, options, sink, &error_text) catch |err| {
            const detail = std.mem.sliceTo(&error_text, 0);
            if (detail.len > 0) {
                slog.warn("Failed to fetch '{s}' ({s}): {}", .{ url, detail, err });
            } else {
                slog.warn("Failed to fetch '{s}': {}", .{ url, err });
            }
            return err;
        };
    }
};

/// What curl's callbacks write into for one request.
const Transfer = struct {
    allocator: std.mem.Allocator,
    handle: *curl.CURL,
    /// Takes a 200 response's body instead of `body`.
    sink: ?ChunkSink,
    body: std.ArrayList(u8) = .empty,
    retry_after_seconds: ?u32 = null,
    /// Why a callback stopped the transfer, which curl itself reports only as a write error.
    failure: ?anyerror = null,

    /// 0 until a response has come, as curl has it.
    fn status(self: *const Transfer) u32 {
        var code: c_long = 0;
        if (curl.curl_easy_getinfo(self.handle, curl.CURLINFO_RESPONSE_CODE, &code) != curl.CURLE_OK) return 0;
        return @intCast(code);
    }

    fn take(self: *Transfer, chunk: []const u8) !void {
        if (self.sink) |taker| {
            if (self.status() == 200) return taker.write(taker.context, chunk);
        }
        if (self.body.items.len + chunk.len > http_client.MAX_BODY_BYTES) return error.ResponseTooLarge;
        try self.body.appendSlice(self.allocator, chunk);
    }

    /// Each header line of each response, redirects included, so a later response's status line forgets an earlier one's Retry-After.
    fn takeHeader(self: *Transfer, line: []const u8) void {
        if (std.mem.startsWith(u8, line, "HTTP/")) {
            self.retry_after_seconds = null;
            return;
        }
        if (line.len < RETRY_AFTER.len or !std.ascii.eqlIgnoreCase(line[0..RETRY_AFTER.len], RETRY_AFTER)) return;
        const value = std.mem.trim(u8, line[RETRY_AFTER.len..], " \t\r\n");
        // A date instead, which most servers don't send, isn't a failure.
        self.retry_after_seconds = std.fmt.parseInt(u32, value, 10) catch null;
    }
};

/// Kept for the next request, which reuses their connections and loaded CA certificates; any thread.
var g_idle_handles: [MAX_IDLE_HANDLES]std.atomic.Value(?*curl.CURL) = @splat(.init(null));

/// Before any request: libcurl's first request sets it up otherwise, which isn't safe while another thread might too.
pub fn startProcess() void {
    const code = curl.curl_global_init(curl.CURL_GLOBAL_DEFAULT);
    if (code != curl.CURLE_OK) slog.err("Failed to set up libcurl, so web requests may fail: {s}", .{curl.curl_easy_strerror(code)});
}

fn sendUnlogged(allocator: std.mem.Allocator, url: []const u8, options: FetchOptions, sink: ?ChunkSink, error_text: *[curl.CURL_ERROR_SIZE]u8) !Response {
    const handle = takeHandle() orelse return error.CurlInitFailed;
    defer giveBack(handle);

    var arena_state: std.heap.ArenaAllocator = .init(allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const terminated_url = try arena.dupeSentinel(u8, url, 0);
    var headers: ?*curl.struct_curl_slist = null;
    defer curl.curl_slist_free_all(headers);
    if (options.content_type) |content_type| headers = try appendHeader(arena, headers, "Content-Type", content_type);
    for (options.extra_headers) |header| headers = try appendHeader(arena, headers, header.name, header.value);

    var transfer: Transfer = .{ .allocator = allocator, .handle = handle, .sink = sink };
    errdefer transfer.body.deinit(allocator);

    try setOption(handle, curl.CURLOPT_ERRORBUFFER, @as([*]u8, error_text));
    try setOption(handle, curl.CURLOPT_URL, terminated_url.ptr);
    try setOption(handle, curl.CURLOPT_USERAGENT, @as([*:0]const u8, http_client.USER_AGENT));
    try setOption(handle, curl.CURLOPT_FOLLOWLOCATION, @as(c_long, 1));
    // The bitmask forms, as the _STR ones need libcurl 7.85, newer than the oldest distribution the package runs on.
    try setOption(handle, curl.CURLOPT_PROTOCOLS, curl.CURLPROTO_HTTPS);
    try setOption(handle, curl.CURLOPT_REDIR_PROTOCOLS, curl.CURLPROTO_HTTPS);
    // Threads mustn't take signals for curl's timeouts.
    try setOption(handle, curl.CURLOPT_NOSIGNAL, @as(c_long, 1));
    try setOption(handle, curl.CURLOPT_CONNECTTIMEOUT_MS, @as(c_long, http_client.TIMEOUT_MS));
    // A stall rather than a total, so a long download still finishes: no byte for the timeout ends it.
    const stall_seconds: c_long = if (options.receive_timeout_ms) |timeout_ms| @divTrunc(timeout_ms, std.time.ms_per_s) else TIMEOUT_SECONDS;
    try setOption(handle, curl.CURLOPT_LOW_SPEED_LIMIT, @as(c_long, 1));
    try setOption(handle, curl.CURLOPT_LOW_SPEED_TIME, @as(c_long, @max(stall_seconds, 1)));
    if (headers) |list| try setOption(handle, curl.CURLOPT_HTTPHEADER, list);
    if (options.payload) |payload| {
        try setOption(handle, curl.CURLOPT_POSTFIELDS, payload.ptr);
        try setOption(handle, curl.CURLOPT_POSTFIELDSIZE, @as(c_long, @intCast(payload.len)));
    }
    switch (options.verb orelse if (options.payload != null) http_client.Verb.post else http_client.Verb.get) {
        // The default, and POSTFIELDS makes one a POST.
        .get, .post => {},
        .put => try setOption(handle, curl.CURLOPT_CUSTOMREQUEST, @as([*:0]const u8, "PUT")),
    }
    try setOption(handle, curl.CURLOPT_WRITEFUNCTION, @as(curl.curl_write_callback, onBody));
    try setOption(handle, curl.CURLOPT_WRITEDATA, @as(*anyopaque, &transfer));
    try setOption(handle, curl.CURLOPT_HEADERFUNCTION, @as(curl.curl_write_callback, onHeader));
    try setOption(handle, curl.CURLOPT_HEADERDATA, @as(*anyopaque, &transfer));

    const code = curl.curl_easy_perform(handle);
    if (transfer.failure) |err| return err;
    if (code == curl.CURLE_OPERATION_TIMEDOUT) return error.TimedOut;
    if (code != curl.CURLE_OK) {
        if (error_text[0] == 0) {
            const reason = std.mem.span(curl.curl_easy_strerror(code));
            const length = @min(reason.len, error_text.len - 1);
            @memcpy(error_text[0..length], reason[0..length]);
            error_text[length] = 0;
        }
        return error.RequestFailed;
    }

    var final_url: ?[*:0]const u8 = null;
    if (curl.curl_easy_getinfo(handle, curl.CURLINFO_EFFECTIVE_URL, &final_url) != curl.CURLE_OK) return error.QueryUrlFailed;
    const owned_url = try allocator.dupeSentinel(u8, std.mem.span(final_url orelse return error.QueryUrlFailed), 0);
    errdefer allocator.free(owned_url);
    return .{ .status = transfer.status(), .body = try transfer.body.toOwnedSlice(allocator), .url = owned_url, .retry_after_seconds = transfer.retry_after_seconds };
}

/// An idle handle, else a new one; null if curl can't make one.
fn takeHandle() ?*curl.CURL {
    for (&g_idle_handles) |*slot| {
        if (slot.swap(null, .acquire)) |handle| return handle;
    }
    return curl.curl_easy_init();
}

/// Reset first, as its options point into the finished request; freed when every slot is full.
fn giveBack(handle: *curl.CURL) void {
    curl.curl_easy_reset(handle);
    for (&g_idle_handles) |*slot| {
        if (slot.cmpxchgStrong(null, handle, .release, .monotonic) == null) return;
    }
    curl.curl_easy_cleanup(handle);
}

fn setOption(handle: *curl.CURL, option: c_int, value: anytype) !void {
    if (curl.curl_easy_setopt(handle, option, value) != curl.CURLE_OK) return error.SetOptionFailed;
}

/// "Name: value", copied by curl into the list it returns.
fn appendHeader(arena: std.mem.Allocator, list: ?*curl.struct_curl_slist, name: []const u8, value: []const u8) !*curl.struct_curl_slist {
    const line = try arena.printSentinel("{s}: {s}", .{ name, value }, 0);
    return curl.curl_slist_append(list, line.ptr) orelse error.OutOfMemory;
}

/// Returning less than it was given fails the transfer, which Transfer.failure then explains.
fn onBody(data: [*]const u8, size: usize, count: usize, context: *anyopaque) callconv(.c) usize {
    const transfer: *Transfer = @ptrCast(@alignCast(context));
    const length = size * count;
    transfer.take(data[0..length]) catch |err| {
        transfer.failure = err;
        return 0;
    };
    return length;
}

fn onHeader(data: [*]const u8, size: usize, count: usize, context: *anyopaque) callconv(.c) usize {
    const transfer: *Transfer = @ptrCast(@alignCast(context));
    const length = size * count;
    transfer.takeHeader(data[0..length]);
    return length;
}

const testing = std.testing;

test "Retry-After is read in seconds, and a later response's status line forgets it" {
    var transfer: Transfer = .{ .allocator = testing.allocator, .handle = undefined, .sink = null };
    transfer.takeHeader("HTTP/1.1 429 Too Many Requests\r\n");
    transfer.takeHeader("Retry-After: 30\r\n");
    try testing.expectEqual(30, transfer.retry_after_seconds);
    transfer.takeHeader("HTTP/1.1 200 OK\r\n");
    try testing.expectEqual(null, transfer.retry_after_seconds);
}

test "a Retry-After date reads as none" {
    var transfer: Transfer = .{ .allocator = testing.allocator, .handle = undefined, .sink = null };
    transfer.takeHeader("retry-after: Wed, 21 Oct 2026 07:28:00 GMT\r\n");
    try testing.expectEqual(null, transfer.retry_after_seconds);
}
