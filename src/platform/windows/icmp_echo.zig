//! Windows' side of ICMP echoes: IcmpSendEcho2, which signals an event once the reply, or the timeout, has been written.
const std = @import("std");
const win32 = @import("../win32.zig");
const icmp_echo = @import("../icmp_echo.zig");
const tcp_connections = @import("../tcp_connections.zig");
const log = @import("../../log.zig");

const Ipv4Address = tcp_connections.Ipv4Address;
const slog = log.Scoped("icmp_echo");

/// Room for the reply, an ICMP error's 8 bytes, and the IO_STATUS_BLOCK an asynchronous echo also writes.
const REPLY_BUFFER_SIZE = @sizeOf(win32.ICMP_ECHO_REPLY) + icmp_echo.PAYLOAD.len + 8 + 2 * @sizeOf(usize);

pub const Channel = struct {
    handle: win32.HANDLE,

    pub fn open() !Channel {
        const handle = win32.IcmpCreateFile();
        if (handle == win32.INVALID_HANDLE_VALUE) return error.IcmpCreateFileFailed;
        return .{ .handle = handle };
    }

    pub fn close(self: *Channel) void {
        _ = win32.IcmpCloseHandle(self.handle);
    }
};

pub const Echo = struct {
    address: Ipv4Address,
    is_pending: bool = false,
    rtt_ms: ?u32 = null,
    /// Borrows the channel's handle.
    icmp: win32.HANDLE,
    /// Manual-reset; signalled once the reply, or the timeout, has been written.
    event: win32.HANDLE,
    reply: [REPLY_BUFFER_SIZE]u8 align(@alignOf(win32.ICMP_ECHO_REPLY)) = undefined,

    pub fn create(allocator: std.mem.Allocator, channel: *const Channel, address: Ipv4Address) !*Echo {
        const event = win32.CreateEventA(null, win32.TRUE, win32.FALSE, null) orelse return error.CreateEventFailed;
        errdefer _ = win32.CloseHandle(event);
        const echo = try allocator.create(Echo);
        echo.* = .{ .address = address, .icmp = channel.handle, .event = event };
        return echo;
    }

    pub fn destroy(self: *Echo, allocator: std.mem.Allocator) void {
        // Leaked rather than freed while Windows may still write into it.
        if (self.is_pending and win32.WaitForSingleObject(self.event, icmp_echo.TIMEOUT_MS) != win32.WAIT_OBJECT_0) return;
        _ = win32.CloseHandle(self.event);
        allocator.destroy(self);
    }

    pub fn send(self: *Echo) void {
        _ = win32.ResetEvent(self.event);
        const result = win32.IcmpSendEcho2(self.icmp, self.event, null, null, self.address, icmp_echo.PAYLOAD, icmp_echo.PAYLOAD.len, null, &self.reply, self.reply.len, icmp_echo.TIMEOUT_MS);
        // Given an event, success is 0 with ERROR_IO_PENDING, and the event signals the reply.
        const last_error = win32.GetLastError();
        if (result != 0 or last_error != win32.ERROR_IO_PENDING) {
            // Debug: an unreachable network would repeat this every sample.
            const octets: [4]u8 = @bitCast(self.address);
            slog.debug("Failed to ping {d}.{d}.{d}.{d}: {}", .{ octets[0], octets[1], octets[2], octets[3], last_error });
            self.rtt_ms = null;
            return;
        }
        self.is_pending = true;
    }

    pub fn poll(self: *Echo) bool {
        if (!self.is_pending or win32.WaitForSingleObject(self.event, 0) != win32.WAIT_OBJECT_0) return false;
        self.is_pending = false;
        self.rtt_ms = self.replyTime();
        return true;
    }

    /// Null on a timeout, or an ICMP error such as an unreachable host.
    fn replyTime(self: *Echo) ?u32 {
        if (win32.IcmpParseReplies(&self.reply, self.reply.len) == 0) return null;
        const reply: *const win32.ICMP_ECHO_REPLY = @ptrCast(&self.reply);
        if (reply.Status != win32.IP_SUCCESS) return null;
        return reply.RoundTripTime;
    }
};
