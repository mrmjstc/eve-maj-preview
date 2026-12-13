//! Which host each process is connected to over TCP: Windows' extended TCP table, or Linux's /proc/net/tcp matched to each process's sockets.
const builtin = @import("builtin");

const impl = switch (builtin.os.tag) {
    .windows => @import("windows/tcp_connections.zig"),
    .linux => @import("linux/tcp_connections.zig"),
    else => @compileError("Unsupported OS"),
};

/// IPv4, its bytes in network order in memory, as both OSes' tables hold it.
pub const Ipv4Address = u32;

/// The IPv4 connections, as of the last `refresh(allocator)`; start from `.empty`, and `deinit(allocator)`.
/// `remoteAddressOf(process_id, remote_port)`: the process's established connection to that port, if it has one.
pub const Table = impl.Table;
