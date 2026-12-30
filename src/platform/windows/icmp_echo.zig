//! Windows' side of ICMP echoes: IcmpSendEcho2, which signals an event once the reply, or the timeout, has been written.
const win32 = @import("win32.zig");
const os_error = @import("os_error.zig");
const icmp_echo = @import("../icmp_echo.zig");
const tcp_connections = @import("../tcp_connections.zig");
const log = @import("../../log.zig");

const Finished = icmp_echo.Finished;
const Ipv4Address = tcp_connections.Ipv4Address;
const slog = log.Scoped("icmp_echo");

/// Room for the reply, an ICMP error's 8 bytes, and the IO_STATUS_BLOCK an asynchronous echo also writes.
const REPLY_BUFFER_SIZE = @sizeOf(win32.ICMP_ECHO_REPLY) + icmp_echo.PAYLOAD.len + 8 + 2 * @sizeOf(usize);

pub const Channel = struct {
    handle: win32.HICMP,

    pub fn open() !Channel {
        const handle = win32.IcmpCreateFile();
        if (win32.isInvalidHandle(handle)) return os_error.last(.warn, error.IcmpCreateFileFailed);
        return .{ .handle = handle };
    }

    pub fn close(self: *Channel) void {
        _ = win32.IcmpCloseHandle(self.handle);
    }
};

pub const Echo = struct {
    /// Borrows the channel's handle.
    icmp: win32.HICMP,
    /// Manual-reset; signalled once the reply, or the timeout, has been written.
    event: win32.HANDLE,
    reply: [REPLY_BUFFER_SIZE]u8 align(@alignOf(win32.ICMP_ECHO_REPLY)) = undefined,

    pub fn init(channel: *const Channel, address: Ipv4Address) !Echo {
        _ = address;
        const event = win32.CreateEventA(null, win32.TRUE, win32.FALSE, null) orelse return os_error.last(.warn, error.CreateEventFailed);
        return .{ .icmp = channel.handle, .event = event };
    }

    /// False while Windows may still write the reply into it, so it must be leaked rather than freed.
    pub fn release(self: *const Echo, is_pending: bool) bool {
        if (is_pending and win32.WaitForSingleObject(self.event, icmp_echo.TIMEOUT_MS) != win32.WAIT_OBJECT_0) return false;
        _ = win32.CloseHandle(self.event);
        return true;
    }

    pub fn send(self: *Echo, address: Ipv4Address) bool {
        _ = win32.ResetEvent(self.event);
        const result = win32.IcmpSendEcho2(self.icmp, self.event, null, null, address.toInt(), icmp_echo.PAYLOAD, icmp_echo.PAYLOAD.len, null, &self.reply, self.reply.len, icmp_echo.TIMEOUT_MS);
        // Given an event, success is 0 with ERROR_IO_PENDING, and the event signals the reply.
        const last_error = win32.GetLastError();
        if (result == 0 and last_error == win32.ERROR_IO_PENDING) return true;
        // Debug: an unreachable network would repeat this every sample.
        const octets = address.octets();
        slog.debug("Failed to ping {d}.{d}.{d}.{d}: error {d}", .{ octets[0], octets[1], octets[2], octets[3], last_error });
        return false;
    }

    pub fn poll(self: *Echo) ?Finished {
        if (win32.WaitForSingleObject(self.event, 0) != win32.WAIT_OBJECT_0) return null;
        return .{ .round_trip_ms = self.replyTime() };
    }

    /// Null on a timeout, or an ICMP error such as an unreachable host.
    fn replyTime(self: *Echo) ?u32 {
        if (win32.IcmpParseReplies(&self.reply, self.reply.len) == 0) return null;
        const reply: *const win32.ICMP_ECHO_REPLY = @ptrCast(&self.reply);
        if (reply.Status != win32.IP_SUCCESS) return null;
        return reply.RoundTripTime;
    }
};
