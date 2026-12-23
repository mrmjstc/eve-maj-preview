//! macOS's side of finding a process's TCP connections: its sockets, read through libproc, which needs no root for the user's own processes.
const std = @import("std");
const tcp_connections = @import("../tcp_connections.zig");

const Ipv4Address = tcp_connections.Ipv4Address;

extern fn services_tcp_remote_address(process_id: i32, remote_port: u16, address: *u32) bool;

/// Holds nothing: libproc lists one process's sockets, so each lookup reads them as they are.
pub const Table = struct {
    pub const empty: Table = .{};

    pub fn deinit(_: *Table, _: std.mem.Allocator) void {}

    pub fn refresh(_: *Table, _: std.mem.Allocator) !void {}

    pub fn remoteAddressOf(_: *const Table, process_id: u32, remote_port: u16) ?Ipv4Address {
        const id = std.math.cast(i32, process_id) orelse return null;
        var address: u32 = 0;
        if (!services_tcp_remote_address(id, remote_port, &address)) return null;
        return .fromInt(address);
    }
};
