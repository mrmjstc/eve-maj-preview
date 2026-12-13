//! Which host each process is connected to over TCP: Windows' extended TCP table, or Linux's /proc/net/tcp matched to each process's sockets.
const std = @import("std");
const builtin = @import("builtin");

const impl = switch (builtin.os.tag) {
    .windows => @import("windows/tcp_connections.zig"),
    .linux => @import("linux/tcp_connections.zig"),
    else => @compileError("Unsupported OS"),
};

/// IPv4, its bytes in network order in memory, as both OSes' tables hold it.
pub const Ipv4Address = u32;

/// The IPv4 connections, as of the last `refresh`.
pub const Table = struct {
    impl: impl.Table,

    pub const empty: Table = .{ .impl = .empty };

    pub fn deinit(self: *Table, allocator: std.mem.Allocator) void {
        self.impl.deinit(allocator);
    }

    /// Leaves the table empty on failure.
    pub fn refresh(self: *Table, allocator: std.mem.Allocator) !void {
        return self.impl.refresh(allocator);
    }

    /// The process's established connection to that port, if it has one.
    pub fn remoteAddressOf(self: *const Table, process_id: u32, remote_port: u16) ?Ipv4Address {
        return self.impl.remoteAddressOf(process_id, remote_port);
    }
};
