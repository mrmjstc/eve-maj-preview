//! Linux's side of ICMP echoes: an unprivileged ping socket per host, which net.ipv4.ping_group_range lets the user's groups open.
const std = @import("std");
const clock = @import("../clock.zig");
const icmp_echo = @import("../icmp_echo.zig");
const tcp_connections = @import("../tcp_connections.zig");
const log = @import("../../log.zig");

const Ipv4Address = tcp_connections.Ipv4Address;
const slog = log.Scoped("icmp_echo");

const ECHO_REQUEST_TYPE = 8;
const ECHO_REPLY_TYPE = 0;
const HEADER_SIZE = 8;
const SEQUENCE_OFFSET = 6;
const REQUEST_SIZE = HEADER_SIZE + icmp_echo.PAYLOAD.len;
/// A ping socket hands over the ICMP message without its IP header; a reply longer than this is cut short, which the sequence survives.
const REPLY_BUFFER_SIZE = 128;

pub const Channel = struct {
    /// Opens a ping socket once, so a user outside ping_group_range is told when ping is turned on.
    pub fn open() !Channel {
        _ = std.c.close(try openSocket());
        return .{};
    }

    pub fn close(self: *Channel) void {
        _ = self;
    }
};

pub const Echo = struct {
    address: Ipv4Address,
    is_pending: bool = false,
    rtt_ms: ?u32 = null,
    /// Connected to `address`, so it receives only that host's replies to its own echoes.
    socket: std.c.fd_t,
    /// The echo in flight's; the kernel fills in the identifier and the checksum.
    sequence: u16 = 0,
    sent_us: u64 = 0,

    pub fn create(allocator: std.mem.Allocator, channel: *const Channel, address: Ipv4Address) !*Echo {
        _ = channel;
        const socket = try openSocket();
        errdefer _ = std.c.close(socket);
        const destination: std.c.sockaddr.in = .{ .port = 0, .addr = address };
        if (std.c.connect(socket, @ptrCast(&destination), @sizeOf(std.c.sockaddr.in)) != 0) return error.ConnectFailed;
        const echo = try allocator.create(Echo);
        echo.* = .{ .address = address, .socket = socket };
        return echo;
    }

    pub fn destroy(self: *Echo, allocator: std.mem.Allocator) void {
        _ = std.c.close(self.socket);
        allocator.destroy(self);
    }

    pub fn send(self: *Echo) void {
        self.sequence +%= 1;
        const request = echoRequest(self.sequence);
        const sent = std.c.send(self.socket, &request, request.len, 0);
        if (sent < 0) {
            // Debug: an unreachable network would repeat this every sample.
            const octets: [4]u8 = @bitCast(self.address);
            slog.debug("Failed to ping {d}.{d}.{d}.{d}: {}", .{ octets[0], octets[1], octets[2], octets[3], std.c.errno(sent) });
            self.rtt_ms = null;
            return;
        }
        self.sent_us = clock.microsecondsNow();
        self.is_pending = true;
    }

    pub fn poll(self: *Echo) bool {
        if (!self.is_pending) return false;
        const elapsed_us = clock.microsecondsNow() -| self.sent_us;
        var reply: [REPLY_BUFFER_SIZE]u8 = undefined;
        while (true) {
            const received = std.c.recv(self.socket, &reply, reply.len, 0);
            if (received < 0) {
                if (std.c.errno(received) == .AGAIN) break;
                // A connected socket reports an ICMP error, such as an unreachable host, here.
                return self.finish(null);
            }
            // A late reply to an earlier echo is skipped.
            if (replySequence(reply[0..@intCast(received)]) == self.sequence) {
                return self.finish(@intCast(elapsed_us / std.time.us_per_ms));
            }
        }
        if (elapsed_us < icmp_echo.TIMEOUT_MS * std.time.us_per_ms) return false;
        return self.finish(null);
    }

    fn finish(self: *Echo, rtt_ms: ?u32) bool {
        self.is_pending = false;
        self.rtt_ms = rtt_ms;
        return true;
    }
};

fn openSocket() !std.c.fd_t {
    const socket = std.c.socket(std.c.AF.INET, std.c.SOCK.DGRAM | std.c.SOCK.NONBLOCK | std.c.SOCK.CLOEXEC, std.c.IPPROTO.ICMP);
    if (socket >= 0) return socket;
    return switch (std.c.errno(socket)) {
        .ACCES, .PERM => error.PingNotAllowed,
        else => error.SocketFailed,
    };
}

/// With the identifier and checksum left at 0 for the kernel to fill in.
fn echoRequest(sequence: u16) [REQUEST_SIZE]u8 {
    var request: [REQUEST_SIZE]u8 = @splat(0);
    request[0] = ECHO_REQUEST_TYPE;
    std.mem.writeInt(u16, request[SEQUENCE_OFFSET..][0..2], sequence, .big);
    @memcpy(request[HEADER_SIZE..], icmp_echo.PAYLOAD);
    return request;
}

/// Null for anything but an echo reply.
fn replySequence(message: []const u8) ?u16 {
    if (message.len < HEADER_SIZE or message[0] != ECHO_REPLY_TYPE) return null;
    return std.mem.readInt(u16, message[SEQUENCE_OFFSET..][0..2], .big);
}

const testing = std.testing;

test "echoRequest is an echo request carrying its sequence and the payload" {
    const request = echoRequest(0x0102);
    try testing.expectEqual(ECHO_REQUEST_TYPE, request[0]);
    try testing.expectEqualSlices(u8, &.{ 0x01, 0x02 }, request[SEQUENCE_OFFSET..][0..2]);
    try testing.expectEqualStrings(icmp_echo.PAYLOAD, request[HEADER_SIZE..]);
}

test "replySequence reads an echo reply's sequence and ignores other messages" {
    var reply = echoRequest(7);
    reply[0] = ECHO_REPLY_TYPE;
    try testing.expectEqual(7, replySequence(&reply));
    try testing.expectEqual(null, replySequence(&echoRequest(7)));
    try testing.expectEqual(null, replySequence(reply[0 .. HEADER_SIZE - 1]));
}
