//! Linux's side of finding a process's TCP connections: /proc/net/tcp's established connections, matched to a process by the socket inodes its fds hold.
const std = @import("std");
const proc = @import("proc.zig");
const tcp_connections = @import("../tcp_connections.zig");
const log = @import("../../log.zig");

const Ipv4Address = tcp_connections.Ipv4Address;
const slog = log.Scoped("tcp_connections");

/// /proc/net/tcp's `st` for an established connection.
const STATE_ESTABLISHED = 0x01;
/// What readlink gives for a socket's fd: "socket:[<inode>]".
const SOCKET_LINK_PREFIX = "socket:[";
/// Past "socket:[" and the longest inode.
const MAX_LINK_LENGTH = 64;
/// The columns of /proc/net/tcp the app reads.
const REMOTE_FIELD_INDEX = 2;
const STATE_FIELD_INDEX = 3;
const INODE_FIELD_INDEX = 9;

const Connection = struct {
    remote_address: Ipv4Address,
    remote_port: u16,
    inode: u64,
};

pub const Table = struct {
    /// Established connections only.
    connections: std.ArrayList(Connection),
    /// The file's text, reused between reads.
    text: std.ArrayList(u8),

    pub const empty: Table = .{ .connections = .empty, .text = .empty };

    pub fn deinit(self: *Table, allocator: std.mem.Allocator) void {
        self.connections.deinit(allocator);
        self.text.deinit(allocator);
    }

    pub fn refresh(self: *Table, allocator: std.mem.Allocator) !void {
        self.connections.clearRetainingCapacity();
        errdefer self.connections.clearRetainingCapacity();
        try proc.readGrowing(allocator, "/proc/net/tcp", &self.text);
        var lines = std.mem.tokenizeScalar(u8, self.text.items, '\n');
        while (lines.next()) |line| {
            const connection = parseLine(line) orelse continue;
            try self.connections.append(allocator, connection);
        }
    }

    /// Lists the process's fds only when some connection goes to `remote_port`.
    pub fn remoteAddressOf(self: *const Table, process_id: u32, remote_port: u16) ?Ipv4Address {
        const has_candidate = for (self.connections.items) |connection| {
            if (connection.remote_port == remote_port) break true;
        } else false;
        if (!has_candidate) return null;

        var dir_path_buffer: [64]u8 = undefined;
        const dir_path = std.mem.printSentinel(&dir_path_buffer, "/proc/{d}/fd", .{process_id}, 0) catch unreachable;
        const dir = std.c.opendir(dir_path.ptr) orelse {
            // Debug only, as each ping sample asks again.
            slog.debug("Failed to list '{s}' to find a client's game server: error {d}", .{ dir_path, std.c.errno(-1) });
            return null;
        };
        defer _ = std.c.closedir(dir);
        while (std.c.readdir(dir)) |entry| {
            const name = std.mem.sliceTo(&entry.name, 0);
            if (name[0] == '.') continue;
            // Holds the longest name `entry` can.
            var link_path_buffer: [@sizeOf(@TypeOf(entry.name)) + 32]u8 = undefined;
            const link_path = std.mem.printSentinel(&link_path_buffer, "/proc/{d}/fd/{s}", .{ process_id, name }, 0) catch unreachable;
            var link_buffer: [MAX_LINK_LENGTH]u8 = undefined;
            const link_length = std.c.readlink(link_path.ptr, &link_buffer, link_buffer.len);
            if (link_length <= 0) continue;
            const inode = socketInode(link_buffer[0..@intCast(link_length)]) orelse continue;
            for (self.connections.items) |connection| {
                if (connection.inode == inode and connection.remote_port == remote_port) return connection.remote_address;
            }
        }
        return null;
    }
};

/// One of /proc/net/tcp's lines; null for the header, a malformed line, or a connection that isn't established.
fn parseLine(line: []const u8) ?Connection {
    var fields: [INODE_FIELD_INDEX + 1][]const u8 = undefined;
    var it = std.mem.tokenizeScalar(u8, line, ' ');
    for (&fields) |*field| field.* = it.next() orelse return null;
    const state = std.fmt.parseInt(u8, fields[STATE_FIELD_INDEX], 16) catch return null;
    if (state != STATE_ESTABLISHED) return null;
    const address_text, const port_text = std.mem.cutScalar(u8, fields[REMOTE_FIELD_INDEX], ':') orelse return null;
    return .{
        // Printed as the native u32 holding the network-order bytes, so it reads back to the same bytes.
        .remote_address = .fromInt(std.fmt.parseInt(u32, address_text, 16) catch return null),
        .remote_port = std.fmt.parseInt(u16, port_text, 16) catch return null,
        .inode = std.fmt.parseInt(u64, fields[INODE_FIELD_INDEX], 10) catch return null,
    };
}

/// Null for an fd that isn't a socket.
fn socketInode(link: []const u8) ?u64 {
    const rest = std.mem.cutPrefix(u8, link, SOCKET_LINK_PREFIX) orelse return null;
    const digits = std.mem.cutSuffix(u8, rest, "]") orelse return null;
    return std.fmt.parseInt(u64, digits, 10) catch null;
}

const testing = std.testing;

test "parseLine reads an established connection's remote end and inode" {
    const line = "   3: 0F02000A:C350 2B2F3A57:6590 01 00000000:00000000 02:000A7B2F 00000000  1000        0 531623 2 0000000000000000 20 4 30 10 -1";
    const connection = parseLine(line).?;
    try testing.expectEqual(0x2B2F3A57, connection.remote_address.toInt());
    try testing.expectEqual(26000, connection.remote_port);
    try testing.expectEqual(531623, connection.inode);
}

test "parseLine skips the header, listening sockets and cut-off lines" {
    try testing.expectEqual(null, parseLine("  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode"));
    try testing.expectEqual(null, parseLine("   0: 0100007F:0277 00000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 349457 1 0000000000000000 100 0 0 10 0"));
    try testing.expectEqual(null, parseLine("   3: 0F02000A:C350 2B2F3A57:6590 01 00000000:00000000"));
}

test "socketInode reads a socket's link and ignores other fds" {
    try testing.expectEqual(531623, socketInode("socket:[531623]"));
    try testing.expectEqual(null, socketInode("pipe:[529719]"));
    try testing.expectEqual(null, socketInode("/dev/null"));
    try testing.expectEqual(null, socketInode("socket:[12"));
}
