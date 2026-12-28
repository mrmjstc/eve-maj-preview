//! macOS's side of ICMP echoes: an unprivileged ping socket per host, whose replies carry their IP header and keep the identifier they were sent with.
const std = @import("std");
const clock = @import("../clock.zig");
const icmp_echo = @import("../icmp_echo.zig");
const tcp_connections = @import("../tcp_connections.zig");
const log = @import("../../log.zig");

const Finished = icmp_echo.Finished;
const Ipv4Address = tcp_connections.Ipv4Address;
const slog = log.Scoped("icmp_echo");

const ECHO_REQUEST_TYPE = 8;
const ECHO_REPLY_TYPE = 0;
const HEADER_SIZE = 8;
const CHECKSUM_OFFSET = 2;
const IDENTIFIER_OFFSET = 4;
const SEQUENCE_OFFSET = 6;
const REQUEST_SIZE = HEADER_SIZE + icmp_echo.PAYLOAD.len;
const IP_HEADER_SIZE = 20;
const IP_SOURCE_OFFSET = 12;
/// Past the longest IP header and the message the app sends.
const REPLY_BUFFER_SIZE = 128;

pub const Channel = struct {
    /// Opens a ping socket once, so a refusal is told when ping is turned on.
    pub fn open() !Channel {
        _ = std.c.close(try openSocket());
        return .{};
    }

    pub fn close(self: *Channel) void {
        _ = self;
    }
};

pub const Echo = struct {
    socket: std.c.fd_t,
    address: Ipv4Address,
    identifier: u16,
    /// The echo in flight's.
    sequence: u16 = 0,
    sent_us: u64 = 0,

    pub fn init(channel: *const Channel, address: Ipv4Address) !Echo {
        _ = channel;
        const socket = try openSocket();
        errdefer _ = std.c.close(socket);
        const destination: std.c.sockaddr.in = .{ .port = 0, .addr = address.toInt() };
        if (std.c.connect(socket, @ptrCast(&destination), @sizeOf(std.c.sockaddr.in)) != 0) return error.ConnectFailed;
        // Offset by the process, so another copy's echoes aren't taken for these.
        const identifier = @as(u16, @truncate(@as(u32, @intCast(std.c.getpid())))) +% g_echo_count.fetchAdd(1, .monotonic);
        return .{ .socket = socket, .address = address, .identifier = identifier };
    }

    pub fn release(self: *const Echo, is_pending: bool) bool {
        _ = is_pending;
        _ = std.c.close(self.socket);
        return true;
    }

    pub fn send(self: *Echo, address: Ipv4Address) bool {
        self.sequence +%= 1;
        const request = echoRequest(self.identifier, self.sequence);
        const sent = std.c.send(self.socket, &request, request.len, 0);
        if (sent < 0) {
            // Debug: an unreachable network would repeat this every sample.
            const octets = address.octets();
            slog.debug("Failed to ping {d}.{d}.{d}.{d}: {}", .{ octets[0], octets[1], octets[2], octets[3], std.c.errno(sent) });
            return false;
        }
        self.sent_us = clock.microsecondsNow();
        return true;
    }

    pub fn poll(self: *const Echo) ?Finished {
        const elapsed_us = clock.microsecondsNow() -| self.sent_us;
        var reply: [REPLY_BUFFER_SIZE]u8 = undefined;
        while (true) {
            const received = std.c.recv(self.socket, &reply, reply.len, 0);
            if (received < 0) {
                if (std.c.errno(received) == .AGAIN) break;
                return .{ .round_trip_ms = null };
            }
            // Other hosts' and programs' replies, and late ones to earlier echoes, are skipped.
            if (isReplyTo(reply[0..@intCast(received)], self.address, self.identifier, self.sequence)) {
                return .{ .round_trip_ms = @intCast(elapsed_us / std.time.us_per_ms) };
            }
        }
        if (elapsed_us < icmp_echo.TIMEOUT_MS * std.time.us_per_ms) return null;
        return .{ .round_trip_ms = null };
    }
};

/// Counted up so no two hosts' echoes share an identifier.
var g_echo_count: std.atomic.Value(u16) = .init(0);

fn openSocket() !std.c.fd_t {
    const socket = std.c.socket(std.c.AF.INET, std.c.SOCK.DGRAM, std.c.IPPROTO.ICMP);
    if (socket < 0) return switch (std.c.errno(socket)) {
        .ACCES, .PERM => error.PingNotAllowed,
        else => error.SocketFailed,
    };
    errdefer _ = std.c.close(socket);
    // macOS's socket() takes neither flag in its type.
    const nonblocking: std.c.O = .{ .NONBLOCK = true };
    if (std.c.fcntl(socket, std.c.F.SETFL, @as(c_int, @bitCast(nonblocking))) != 0) return error.SocketFailed;
    if (std.c.fcntl(socket, std.c.F.SETFD, @as(c_int, std.c.FD_CLOEXEC)) != 0) return error.SocketFailed;
    return socket;
}

/// The kernel leaves a ping socket's checksum to the sender on macOS.
fn echoRequest(identifier: u16, sequence: u16) [REQUEST_SIZE]u8 {
    var request: [REQUEST_SIZE]u8 = @splat(0);
    request[0] = ECHO_REQUEST_TYPE;
    std.mem.writeInt(u16, request[IDENTIFIER_OFFSET..][0..2], identifier, .big);
    std.mem.writeInt(u16, request[SEQUENCE_OFFSET..][0..2], sequence, .big);
    @memcpy(request[HEADER_SIZE..], icmp_echo.PAYLOAD);
    std.mem.writeInt(u16, request[CHECKSUM_OFFSET..][0..2], checksum(&request), .big);
    return request;
}

/// RFC 1071's: the complement of the ones' complement sum of 16-bit words.
fn checksum(message: []const u8) u16 {
    var sum: u32 = 0;
    var offset: usize = 0;
    while (offset + 1 < message.len) : (offset += 2) sum += std.mem.readInt(u16, message[offset..][0..2], .big);
    if (offset < message.len) sum += @as(u32, message[offset]) << 8;
    while (sum > 0xFFFF) sum = (sum & 0xFFFF) + (sum >> 16);
    return ~@as(u16, @intCast(sum));
}

/// Whether `packet`, an IP header and the ICMP message in it, answers that echo.
fn isReplyTo(packet: []const u8, address: Ipv4Address, identifier: u16, sequence: u16) bool {
    if (packet.len < IP_HEADER_SIZE or packet[0] >> 4 != 4) return false;
    const header_size = @as(usize, packet[0] & 0x0F) * 4;
    if (header_size < IP_HEADER_SIZE or packet.len < header_size + HEADER_SIZE) return false;
    if (!std.mem.eql(u8, packet[IP_SOURCE_OFFSET..][0..4], &address.octets())) return false;
    const message = packet[header_size..];
    return message[0] == ECHO_REPLY_TYPE and
        std.mem.readInt(u16, message[IDENTIFIER_OFFSET..][0..2], .big) == identifier and
        std.mem.readInt(u16, message[SEQUENCE_OFFSET..][0..2], .big) == sequence;
}

const testing = std.testing;

const TEST_HOST: [4]u8 = .{ 10, 0, 0, 1 };

fn testReply(identifier: u16, sequence: u16) [IP_HEADER_SIZE + REQUEST_SIZE]u8 {
    var packet: [IP_HEADER_SIZE + REQUEST_SIZE]u8 = @splat(0);
    packet[0] = 0x45;
    @memcpy(packet[IP_SOURCE_OFFSET..][0..4], &TEST_HOST);
    packet[IP_HEADER_SIZE..].* = echoRequest(identifier, sequence);
    packet[IP_HEADER_SIZE] = ECHO_REPLY_TYPE;
    return packet;
}

test "echoRequest is a checksummed echo request carrying its identifier, sequence and payload" {
    const request = echoRequest(0x0304, 0x0102);
    try testing.expectEqual(ECHO_REQUEST_TYPE, request[0]);
    try testing.expectEqualSlices(u8, &.{ 0x03, 0x04, 0x01, 0x02 }, request[IDENTIFIER_OFFSET..HEADER_SIZE]);
    try testing.expectEqualStrings(icmp_echo.PAYLOAD, request[HEADER_SIZE..]);
    // A message with its checksum in place sums to zero.
    try testing.expectEqual(0, checksum(&request));
}

test "checksum pads an odd last byte with zero" {
    try testing.expectEqual(~@as(u16, 0x0100), checksum(&.{0x01}));
}

test "isReplyTo matches the host, identifier and sequence past the IP header" {
    const address: Ipv4Address = .fromInt(@bitCast(TEST_HOST));
    const reply = testReply(5, 7);
    try testing.expect(isReplyTo(&reply, address, 5, 7));
    try testing.expect(!isReplyTo(&reply, address, 6, 7));
    try testing.expect(!isReplyTo(&reply, address, 5, 8));
    try testing.expect(!isReplyTo(&reply, .fromInt(0), 5, 7));
    try testing.expect(!isReplyTo(reply[0 .. IP_HEADER_SIZE + HEADER_SIZE - 1], address, 5, 7));
}

test "isReplyTo ignores the request itself and a message with no IP header" {
    const address: Ipv4Address = .fromInt(@bitCast(TEST_HOST));
    var request = testReply(5, 7);
    request[IP_HEADER_SIZE] = ECHO_REQUEST_TYPE;
    try testing.expect(!isReplyTo(&request, address, 5, 7));
    try testing.expect(!isReplyTo(testReply(5, 7)[IP_HEADER_SIZE..], address, 5, 7));
}
