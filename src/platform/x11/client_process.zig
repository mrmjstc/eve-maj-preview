//! Which process owns an X client, as the X server learned it from the client's socket, so it's the host's ID even for a client in a Flatpak.
const std = @import("std");
const xcb = @import("xcb.zig");
const log = @import("../../log.zig");

const slog = log.Scoped("x11");

/// X-Resource 1.2's QueryClientIds.
const QUERY_CLIENT_IDS = 4;
const CLIENT_ID_PID_MASK = 1 << 1;
/// Every X reply's fixed part, which QueryClientIds' value count sits in.
const REPLY_HEADER_SIZE = 32;
/// A client ID value's spec and length, before the value itself.
const VALUE_HEADER_SIZE = 12;

/// One connection of its own, as Xlib can't send a request it doesn't know; main thread only.
pub const ProcessQuery = struct {
    connection: *xcb.xcb_connection_t,

    /// Null if the server lacks X-Resource.
    pub fn open() ?ProcessQuery {
        const connection = xcb.xcb_connect(null, null);
        if (xcb.xcb_connection_has_error(connection) != 0) {
            slog.warn("Failed to open a second X connection, so clients started from a Flatpak may not be found", .{});
            xcb.xcb_disconnect(connection);
            return null;
        }
        const is_present = if (xcb.xcb_get_extension_data(connection, &g_x_resource)) |extension| extension.present != 0 else false;
        if (!is_present) {
            slog.warn("Failed to find the X server's X-Resource extension, so clients started from a Flatpak may not be found", .{});
            xcb.xcb_disconnect(connection);
            return null;
        }
        return .{ .connection = connection };
    }

    pub fn close(self: ProcessQuery) void {
        xcb.xcb_disconnect(self.connection);
    }

    /// Null if the server can't tell, e.g. for a client connected over TCP.
    pub fn processId(self: ProcessQuery, window: u32) error{RequestFailed}!?u32 {
        // The opcodes and length, which libxcb fills in, then one client spec.
        var request = [_]u32{ 0, 1, window, CLIENT_ID_PID_MASK };
        // libxcb uses the two iovecs before the request's own.
        var parts: [3]std.posix.iovec = undefined;
        parts[2] = .{ .base = std.mem.asBytes(&request), .len = @sizeOf(@TypeOf(request)) };
        const protocol_request: xcb.xcb_protocol_request_t = .{ .count = 1, .ext = &g_x_resource, .opcode = QUERY_CLIENT_IDS, .isvoid = 0 };
        const sequence = xcb.xcb_send_request(self.connection, xcb.XCB_REQUEST_CHECKED, parts[2..].ptr, &protocol_request);
        if (sequence == 0) return error.RequestFailed;

        var reply_error: ?*xcb.xcb_generic_error_t = null;
        const reply = xcb.xcb_wait_for_reply(self.connection, sequence, &reply_error);
        if (reply_error) |server_error| {
            slog.debug("X-Resource refused window {x}: error {d}", .{ window, server_error.error_code });
            std.c.free(server_error);
            return null;
        }
        const reply_pointer = reply orelse return error.RequestFailed;
        defer std.c.free(reply_pointer);
        const bytes: [*]const u8 = @ptrCast(reply_pointer);
        const extra_units = std.mem.readInt(u32, bytes[4..8], .native);
        return processIdFromReply(bytes[0 .. REPLY_HEADER_SIZE + @as(usize, extra_units) * 4]);
    }
};

/// libxcb keeps the extension's opcode against this, so it lives as long as the process.
var g_x_resource: xcb.xcb_extension_t = .{ .name = "X-Resource", .global_id = 0 };

/// `reply` is a whole QueryClientIds reply, header included.
fn processIdFromReply(reply: []const u8) ?u32 {
    if (reply.len < REPLY_HEADER_SIZE) return null;
    const value_count = std.mem.readInt(u32, reply[8..12], .native);
    var offset: usize = REPLY_HEADER_SIZE;
    for (0..value_count) |_| {
        if (reply.len - offset < VALUE_HEADER_SIZE) return null;
        const mask = std.mem.readInt(u32, reply[offset + 4 ..][0..4], .native);
        const value_length = std.mem.readInt(u32, reply[offset + 8 ..][0..4], .native);
        const value_start = offset + VALUE_HEADER_SIZE;
        if (reply.len - value_start < value_length) return null;
        if (mask == CLIENT_ID_PID_MASK and value_length == 4) {
            const process_id = std.mem.readInt(u32, reply[value_start..][0..4], .native);
            return if (process_id == 0) null else process_id;
        }
        offset = value_start + value_length;
    }
    return null;
}

const testing = std.testing;

fn appendValue(reply: *std.ArrayList(u8), mask: u32, value: []const u32) !void {
    for ([_]u32{ 0x0400_0000, mask, @intCast(value.len * 4) }) |word| try reply.appendSlice(testing.allocator, std.mem.asBytes(&word));
    for (value) |word| try reply.appendSlice(testing.allocator, std.mem.asBytes(&word));
}

fn replyHeader(value_count: u32) [REPLY_HEADER_SIZE]u8 {
    var header: [REPLY_HEADER_SIZE]u8 = @splat(0);
    std.mem.writeInt(u32, header[8..12], value_count, .native);
    return header;
}

test "the process ID is read from the value with the PID mask, past any other" {
    var reply: std.ArrayList(u8) = .empty;
    defer reply.deinit(testing.allocator);
    try reply.appendSlice(testing.allocator, &replyHeader(2));
    try appendValue(&reply, 1, &.{0x0400_0000});
    try appendValue(&reply, CLIENT_ID_PID_MASK, &.{48213});
    try testing.expectEqual(48213, processIdFromReply(reply.items));
}

test "a reply without a PID value names no process" {
    var reply: std.ArrayList(u8) = .empty;
    defer reply.deinit(testing.allocator);
    try reply.appendSlice(testing.allocator, &replyHeader(1));
    try appendValue(&reply, 1, &.{0x0400_0000});
    try testing.expectEqual(null, processIdFromReply(reply.items));
}

test "a value count past the reply's end names no process" {
    var reply: std.ArrayList(u8) = .empty;
    defer reply.deinit(testing.allocator);
    try reply.appendSlice(testing.allocator, &replyHeader(3));
    try appendValue(&reply, 1, &.{0x0400_0000});
    try testing.expectEqual(null, processIdFromReply(reply.items));
}
