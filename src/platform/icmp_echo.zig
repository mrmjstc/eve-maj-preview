//! Timing ICMP echoes to a host without privileges: IcmpSendEcho2 on Windows, a ping socket per host on Linux.
const builtin = @import("builtin");

const impl = switch (builtin.os.tag) {
    .windows => @import("windows/icmp_echo.zig"),
    .linux => @import("linux/icmp_echo.zig"),
    else => @compileError("Unsupported OS"),
};

/// An echo with no reply by then counts as lost.
pub const TIMEOUT_MS = 1000;
pub const PAYLOAD = "eve-maj ping";

/// What every echo goes through: `open()`, which fails where ICMP isn't allowed (on Linux, a group outside net.ipv4.ping_group_range), and `close()`.
pub const Channel = impl.Channel;

/// One host's echoes, one in flight at a time; heap-allocated, since Windows writes the reply into it after `send` returns.
/// `create(allocator, channel, address)`: `channel` must outlive it.
/// `destroy(allocator)`: may wait out TIMEOUT_MS for an echo in flight.
/// `send()`: logs its own failure, leaving `rtt_ms` null.
/// `poll()`: cheap enough for every tick; true once the echo in flight has finished.
/// `rtt_ms`: null until the first reply, and after a timeout.
pub const Echo = impl.Echo;
