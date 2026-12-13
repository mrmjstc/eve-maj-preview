//! Windows' side of finding a process's TCP connections: the extended TCP table, which names each connection's process.
const std = @import("std");
const win32 = @import("../win32.zig");
const tcp_connections = @import("../tcp_connections.zig");

const Ipv4Address = tcp_connections.Ipv4Address;

/// The table can grow between the size query and the read.
const TABLE_READ_ATTEMPTS = 3;
const TABLE_HEADER_DWORDS = 1;
const ROW_DWORDS = @sizeOf(win32.MIB_TCPROW_OWNER_PID) / @sizeOf(win32.DWORD);

pub const Table = struct {
    /// DWORDs, since the table's fields are; reused between reads.
    dwords: std.ArrayList(win32.DWORD),

    pub const empty: Table = .{ .dwords = .empty };

    pub fn deinit(self: *Table, allocator: std.mem.Allocator) void {
        self.dwords.deinit(allocator);
    }

    /// Leaves the table empty on failure.
    pub fn refresh(self: *Table, allocator: std.mem.Allocator) !void {
        errdefer self.dwords.clearRetainingCapacity();
        for (0..TABLE_READ_ATTEMPTS) |_| {
            var size: win32.DWORD = @intCast(self.dwords.items.len * @sizeOf(win32.DWORD));
            const buffer: ?*anyopaque = if (self.dwords.items.len > 0) self.dwords.items.ptr else null;
            const status = win32.GetExtendedTcpTable(buffer, &size, win32.FALSE, win32.AF_INET, win32.TCP_TABLE_OWNER_PID_CONNECTIONS, 0);
            if (status == 0) return;
            if (status != win32.ERROR_INSUFFICIENT_BUFFER) return error.GetTcpTableFailed;
            try self.dwords.resize(allocator, (@as(usize, size) + @sizeOf(win32.DWORD) - 1) / @sizeOf(win32.DWORD));
        }
        return error.GetTcpTableFailed;
    }

    pub fn remoteAddressOf(self: *const Table, process_id: u32, remote_port: u16) ?Ipv4Address {
        return remoteAddressIn(tableRows(self.dwords.items), process_id, remote_port);
    }
};

/// Trusts the table's row count no further than `table` goes.
fn tableRows(table: []const win32.DWORD) []const win32.MIB_TCPROW_OWNER_PID {
    if (table.len < TABLE_HEADER_DWORDS) return &.{};
    const row_count = @min(table[0], (table.len - TABLE_HEADER_DWORDS) / ROW_DWORDS);
    const rows: [*]const win32.MIB_TCPROW_OWNER_PID = @ptrCast(table[TABLE_HEADER_DWORDS..].ptr);
    return rows[0..row_count];
}

fn remoteAddressIn(rows: []const win32.MIB_TCPROW_OWNER_PID, process_id: u32, remote_port: u16) ?Ipv4Address {
    for (rows) |row| {
        if (row.dwOwningPid != process_id or row.dwState != win32.MIB_TCP_STATE_ESTAB) continue;
        if (std.mem.bigToNative(u16, @truncate(row.dwRemotePort)) != remote_port) continue;
        return row.dwRemoteAddr;
    }
    return null;
}

const testing = std.testing;
const TEST_PORT = 26000;

fn testRow(process_id: win32.DWORD, state: win32.DWORD, remote_address: win32.IPAddr, remote_port: u16) win32.MIB_TCPROW_OWNER_PID {
    return .{
        .dwState = state,
        .dwLocalAddr = 0,
        .dwLocalPort = 0,
        .dwRemoteAddr = remote_address,
        .dwRemotePort = std.mem.nativeToBig(u16, remote_port),
        .dwOwningPid = process_id,
    };
}

test "remoteAddressIn picks the process's established connection to the port over others" {
    const rows = [_]win32.MIB_TCPROW_OWNER_PID{
        testRow(42, win32.MIB_TCP_STATE_ESTAB, 1, 443),
        testRow(42, win32.MIB_TCP_STATE_ESTAB, 2, 5222),
        testRow(7, win32.MIB_TCP_STATE_ESTAB, 3, TEST_PORT),
        testRow(42, 8, 4, TEST_PORT),
        testRow(42, win32.MIB_TCP_STATE_ESTAB, 5, TEST_PORT),
    };
    try testing.expectEqual(5, remoteAddressIn(&rows, 42, TEST_PORT));
    try testing.expectEqual(null, remoteAddressIn(&rows, 99, TEST_PORT));
}

test "tableRows ignores a row count the buffer can't hold" {
    const table = [_]win32.DWORD{ 5, 1, 2, 3, 4, 5, 6 };
    const rows = tableRows(&table);
    try testing.expectEqual(1, rows.len);
    try testing.expectEqual(6, rows[0].dwOwningPid);
    try testing.expectEqual(0, tableRows(&.{}).len);
}
