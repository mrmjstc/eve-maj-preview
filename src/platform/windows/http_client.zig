//! Windows' HTTP: WinHTTP, which follows redirects and the system proxy, with each phase under a timeout.
const std = @import("std");
const win32 = @import("win32.zig");
const http_client = @import("../http_client.zig");
const log = @import("../../log.zig");

const ChunkSink = http_client.ChunkSink;
const DWORD = win32.DWORD;
const FetchOptions = http_client.FetchOptions;
const HINTERNET = win32.HINTERNET;
const Response = http_client.Response;
const Verb = http_client.Verb;
const slog = log.Scoped("http_client");

const WCHAR = u16;
const USER_AGENT = std.unicode.utf8ToUtf16LeStringLiteral(http_client.USER_AGENT);
const TIMEOUT_MS: c_int = http_client.TIMEOUT_MS;
const READ_CHUNK_BYTES = 16 * 1024;
const MAX_URL_LENGTH = 2048;
/// A nonzero length with a null pointer makes WinHttpCrackUrl point the component into the input instead of copying it.
const POINT_INTO_INPUT: DWORD = std.math.maxInt(DWORD);

const RequestError = error{
    InvalidUrl,
    ConnectFailed,
    OpenRequestFailed,
    SetTimeoutsFailed,
    SendRequestFailed,
    ReceiveResponseFailed,
    QueryStatusFailed,
    QueryUrlFailed,
    ReadDataFailed,
    TimedOut,
};

/// Safe to share between threads: each request opens its own handles.
pub const Transport = struct {
    handle: HINTERNET,

    /// Logs its own failure.
    pub fn init() !Transport {
        const handle = win32.WinHttpOpen(USER_AGENT, win32.WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY, null, null, 0) orelse {
            slog.warn("Failed to open a WinHTTP session: error {d}", .{win32.GetLastError()});
            return error.OpenSessionFailed;
        };
        errdefer _ = win32.WinHttpCloseHandle(handle);
        if (!win32.toBool(win32.WinHttpSetTimeouts(handle, TIMEOUT_MS, TIMEOUT_MS, TIMEOUT_MS, TIMEOUT_MS))) {
            slog.warn("Failed to set WinHTTP timeouts: error {d}", .{win32.GetLastError()});
            return error.SetTimeoutsFailed;
        }
        // WinHTTP's default too, set so no default change can let a redirect drop to plain http.
        const redirect_policy: DWORD = win32.WINHTTP_OPTION_REDIRECT_POLICY_DISALLOW_HTTPS_TO_HTTP;
        if (!win32.toBool(win32.WinHttpSetOption(handle, win32.WINHTTP_OPTION_REDIRECT_POLICY, &redirect_policy, @sizeOf(DWORD)))) {
            slog.warn("Failed to keep WinHTTP's redirects on https: error {d}", .{win32.GetLastError()});
            return error.SetRedirectPolicyFailed;
        }
        return .{ .handle = handle };
    }

    pub fn deinit(self: *Transport) void {
        _ = win32.WinHttpCloseHandle(self.handle);
    }

    /// `sink` takes a 200 response's body, leaving Response.body empty; logs every failure itself.
    pub fn send(self: *const Transport, allocator: std.mem.Allocator, url: []const u8, options: FetchOptions, sink: ?ChunkSink) !Response {
        var win32_error: DWORD = 0;
        return self.sendUnlogged(allocator, url, options, sink, &win32_error) catch |err| {
            if (win32_error != 0) {
                slog.warn("Failed to fetch '{s}' (error {d}): {}", .{ url, win32_error, err });
            } else {
                slog.warn("Failed to fetch '{s}': {}", .{ url, err });
            }
            return err;
        };
    }

    /// Sets `win32_error` when a WinHTTP call fails, since the handle cleanup that follows would overwrite GetLastError.
    fn sendUnlogged(self: *const Transport, allocator: std.mem.Allocator, url: []const u8, options: FetchOptions, sink: ?ChunkSink, win32_error: *DWORD) !Response {
        const terminated_url = try std.unicode.utf8ToUtf16LeAllocZ(allocator, url);
        defer allocator.free(terminated_url);

        var parts: win32.URL_COMPONENTS = .{
            .dwHostNameLength = POINT_INTO_INPUT,
            .dwUrlPathLength = POINT_INTO_INPUT,
            .dwExtraInfoLength = POINT_INTO_INPUT,
        };
        if (!win32.toBool(win32.WinHttpCrackUrl(terminated_url.ptr, @intCast(terminated_url.len), 0, &parts))) return winHttpFailure(win32_error, error.InvalidUrl);
        const host_pointer = parts.lpszHostName orelse return error.InvalidUrl;
        const terminated_host = try allocator.dupeSentinel(WCHAR, host_pointer[0..parts.dwHostNameLength], 0);
        defer allocator.free(terminated_host);

        // The path and query sit next to each other in the URL, so one copy covers both.
        const path: []const WCHAR = if (parts.lpszUrlPath) |path_pointer| path_pointer[0 .. parts.dwUrlPathLength + parts.dwExtraInfoLength] else &.{};
        const terminated_object = try allocator.dupeSentinel(WCHAR, if (path.len > 0) path else std.unicode.utf8ToUtf16LeStringLiteral("/"), 0);
        defer allocator.free(terminated_object);

        const connection = win32.WinHttpConnect(self.handle, terminated_host, parts.nPort, 0) orelse return winHttpFailure(win32_error, error.ConnectFailed);
        defer _ = win32.WinHttpCloseHandle(connection);

        const verb: [*:0]const WCHAR = switch (options.verb orelse if (options.payload != null) Verb.post else Verb.get) {
            .get => std.unicode.utf8ToUtf16LeStringLiteral("GET"),
            .post => std.unicode.utf8ToUtf16LeStringLiteral("POST"),
            .put => std.unicode.utf8ToUtf16LeStringLiteral("PUT"),
        };
        // Session.send has already refused any URL but https.
        const request = win32.WinHttpOpenRequest(connection, verb, terminated_object, null, null, null, win32.WINHTTP_FLAG_SECURE) orelse return winHttpFailure(win32_error, error.OpenRequestFailed);
        defer _ = win32.WinHttpCloseHandle(request);

        if (options.receive_timeout_ms) |timeout_ms| {
            if (!win32.toBool(win32.WinHttpSetTimeouts(request, TIMEOUT_MS, TIMEOUT_MS, TIMEOUT_MS, timeout_ms))) return winHttpFailure(win32_error, error.SetTimeoutsFailed);
        }

        const headers = try headerBlock(allocator, options);
        defer allocator.free(headers);
        const payload = options.payload orelse "";
        const payload_length: DWORD = @intCast(payload.len);
        const headers_pointer: ?[*]const WCHAR = if (headers.len > 0) headers.ptr else null;
        const payload_pointer: ?*const anyopaque = if (payload.len > 0) payload.ptr else null;
        if (!win32.toBool(win32.WinHttpSendRequest(request, headers_pointer, @intCast(headers.len), payload_pointer, payload_length, payload_length, 0))) {
            return winHttpFailure(win32_error, error.SendRequestFailed);
        }
        if (!win32.toBool(win32.WinHttpReceiveResponse(request, null))) return winHttpFailure(win32_error, error.ReceiveResponseFailed);

        var status: DWORD = 0;
        var status_size: DWORD = @sizeOf(DWORD);
        if (!win32.toBool(win32.WinHttpQueryHeaders(request, win32.WINHTTP_QUERY_STATUS_CODE | win32.WINHTTP_QUERY_FLAG_NUMBER, null, &status, &status_size, null))) {
            return winHttpFailure(win32_error, error.QueryStatusFailed);
        }

        const body = try readBody(allocator, request, if (status == 200) sink else null, win32_error);
        errdefer allocator.free(body);
        const final_url = try finalUrl(allocator, request, win32_error);
        return .{ .status = status, .body = body, .url = final_url, .retry_after_seconds = retryAfterSeconds(request) };
    }
};

/// WinHTTP needs no process-wide setup.
pub fn startProcess() void {}

/// Records GetLastError before cleanup can overwrite it, and reports a timeout as error.TimedOut.
fn winHttpFailure(win32_error: *DWORD, err: RequestError) RequestError {
    win32_error.* = win32.GetLastError();
    return if (win32_error.* == win32.ERROR_WINHTTP_TIMEOUT) error.TimedOut else err;
}

/// Null when the header is absent or holds a date, which is most replies, so it isn't a failure.
fn retryAfterSeconds(request: HINTERNET) ?u32 {
    var seconds: DWORD = 0;
    var size: DWORD = @sizeOf(DWORD);
    const has_seconds = win32.toBool(win32.WinHttpQueryHeaders(request, win32.WINHTTP_QUERY_RETRY_AFTER | win32.WINHTTP_QUERY_FLAG_NUMBER, null, &seconds, &size, null));
    return if (has_seconds) seconds else null;
}

/// "Name: value\r\n" lines for WinHttpSendRequest; caller frees.
fn headerBlock(allocator: std.mem.Allocator, options: FetchOptions) ![:0]u16 {
    var text: std.Io.Writer.Allocating = .init(allocator);
    defer text.deinit();
    if (options.content_type) |content_type| try text.writer.print("Content-Type: {s}\r\n", .{content_type});
    for (options.extra_headers) |header| try text.writer.print("{s}: {s}\r\n", .{ header.name, header.value });
    return std.unicode.utf8ToUtf16LeAllocZ(allocator, text.written());
}

/// Caller frees; empty when `sink` took the body.
fn readBody(allocator: std.mem.Allocator, request: HINTERNET, sink: ?ChunkSink, win32_error: *DWORD) ![]u8 {
    var body: std.ArrayList(u8) = .empty;
    errdefer body.deinit(allocator);
    var chunk: [READ_CHUNK_BYTES]u8 = undefined;
    while (true) {
        var bytes_read: DWORD = 0;
        if (!win32.toBool(win32.WinHttpReadData(request, &chunk, chunk.len, &bytes_read))) return winHttpFailure(win32_error, error.ReadDataFailed);
        if (bytes_read == 0) break;
        if (sink) |taker| {
            try taker.write(taker.context, chunk[0..bytes_read]);
            continue;
        }
        if (body.items.len + bytes_read > http_client.MAX_BODY_BYTES) return error.ResponseTooLarge;
        try body.appendSlice(allocator, chunk[0..bytes_read]);
    }
    return body.toOwnedSlice(allocator);
}

/// Caller frees.
fn finalUrl(allocator: std.mem.Allocator, request: HINTERNET, win32_error: *DWORD) ![:0]u8 {
    var buffer: [MAX_URL_LENGTH]WCHAR = undefined;
    var size_bytes: DWORD = @sizeOf(@TypeOf(buffer));
    if (!win32.toBool(win32.WinHttpQueryOption(request, win32.WINHTTP_OPTION_URL, &buffer, &size_bytes))) return winHttpFailure(win32_error, error.QueryUrlFailed);
    const terminated_url = std.mem.sliceTo(buffer[0 .. size_bytes / @sizeOf(WCHAR)], 0);
    return std.unicode.utf16LeToUtf8AllocZ(allocator, terminated_url);
}
