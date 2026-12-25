//! Round-trip time from each EVE client to the server it's connected to, by ICMP echo.
const std = @import("std");
const icmp_echo = @import("../platform/icmp_echo.zig");
const tcp_connections = @import("../platform/tcp_connections.zig");
const scout = @import("../clients/scout.zig");
const log = @import("../log.zig");

const Ipv4Address = tcp_connections.Ipv4Address;
const slog = log.Scoped("activity_ping");

const GAME_SERVER_PORT = 26000;

pub const ClientPing = struct {
    is_connected: bool,
    /// Null until the first reply, and after a timeout.
    round_trip_ms: ?u32,
};

/// Main thread only, so unlocked.
pub const Tracker = struct {
    allocator: std.mem.Allocator,
    /// Null when ICMP couldn't be opened, so no client ever shows a ping.
    channel: ?icmp_echo.Channel,
    /// Each client process's game server.
    server_addresses: std.AutoHashMapUnmanaged(u32, Ipv4Address) = .empty,
    /// Owned; one per server, shared by every client connected to it.
    echoes: std.ArrayList(*icmp_echo.Echo) = .empty,
    connections: tcp_connections.Table = .empty,

    pub fn init(allocator: std.mem.Allocator) Tracker {
        const channel = icmp_echo.Channel.open() catch |err| blk: {
            slog.warn("Failed to open ICMP, so ping won't show: {}", .{err});
            break :blk null;
        };
        return .{ .allocator = allocator, .channel = channel };
    }

    /// Can wait up to icmp_echo.TIMEOUT_MS for an echo still on its way.
    pub fn deinit(self: *Tracker) void {
        for (self.echoes.items) |echo| echo.destroy(self.allocator);
        self.echoes.deinit(self.allocator);
        self.connections.deinit(self.allocator);
        self.server_addresses.deinit(self.allocator);
        if (self.channel) |*channel| channel.close();
    }

    pub fn pingOf(self: *const Tracker, process_id: u32) ClientPing {
        const address = self.server_addresses.get(process_id) orelse return .{ .is_connected = false, .round_trip_ms = null };
        const echo = self.findEcho(address) orelse return .{ .is_connected = true, .round_trip_ms = null };
        return .{ .is_connected = true, .round_trip_ms = echo.round_trip_ms };
    }

    /// Cheap enough for every tick; true if an echo finished, so some client's ping may have changed.
    pub fn poll(self: *Tracker) bool {
        var has_finished = false;
        for (self.echoes.items) |echo| {
            if (echo.poll()) has_finished = true;
        }
        return has_finished;
    }

    /// Finds each client's server, then echoes every server not still waiting on its last reply.
    pub fn sample(self: *Tracker, windows: []const scout.EveWindow) void {
        const channel = if (self.channel) |*channel| channel else return;
        self.refreshServerAddresses(windows) catch |err| {
            slog.warn("Failed to find the clients' game servers, so ping won't update: {}", .{err});
            return;
        };
        self.pruneEchoes();

        var it = self.server_addresses.valueIterator();
        while (it.next()) |address| {
            const echo = self.echoFor(channel, address.*) catch |err| {
                slog.warn("Failed to set up a ping to a game server: {}", .{err});
                continue;
            };
            if (!echo.is_pending) echo.send();
        }
    }

    fn refreshServerAddresses(self: *Tracker, windows: []const scout.EveWindow) !void {
        self.server_addresses.clearRetainingCapacity();
        try self.connections.refresh(self.allocator);
        for (windows) |eve_window| {
            if (eve_window.process_id == 0) continue;
            const address = self.connections.remoteAddressOf(eve_window.process_id, GAME_SERVER_PORT) orelse continue;
            try self.server_addresses.put(self.allocator, eve_window.process_id, address);
        }
    }

    fn findEcho(self: *const Tracker, address: Ipv4Address) ?*icmp_echo.Echo {
        for (self.echoes.items) |echo| {
            if (echo.address == address) return echo;
        }
        return null;
    }

    fn echoFor(self: *Tracker, channel: *const icmp_echo.Channel, address: Ipv4Address) !*icmp_echo.Echo {
        if (self.findEcho(address)) |echo| return echo;
        const echo = try icmp_echo.Echo.create(self.allocator, channel, address);
        errdefer echo.destroy(self.allocator);
        try self.echoes.append(self.allocator, echo);
        return echo;
    }

    /// Keeps a pending echo, since its reply is still to be written into it.
    fn pruneEchoes(self: *Tracker) void {
        var i: usize = 0;
        while (i < self.echoes.items.len) {
            const echo = self.echoes.items[i];
            if (echo.is_pending or self.isServerInUse(echo.address)) {
                i += 1;
                continue;
            }
            _ = self.echoes.swapRemove(i);
            echo.destroy(self.allocator);
        }
    }

    fn isServerInUse(self: *const Tracker, address: Ipv4Address) bool {
        var it = self.server_addresses.valueIterator();
        while (it.next()) |server| {
            if (server.* == address) return true;
        }
        return false;
    }
};
