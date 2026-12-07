//! How chat intel marks systems, for every view that shows it: the Map Panel's pins and the thumbnails' connection maps.
const std = @import("std");
const wire = @import("wire.zig");
const ranges_mod = @import("ranges.zig");

pub const Intel = struct {
    /// How long an intel pin shows, its halo shrinking all the while.
    shrink_sec: i32 = 300,
    /// Turns a pin yellow when intel calls its system clear; off, those messages leave pins alone.
    show_clear: bool = true,

    pub const ranges = .{
        .shrink_sec = .{ 1, 900 },
    };

    pub fn validate(self: *Intel) void {
        ranges_mod.clamp(Intel, self);
    }

    pub fn shrinkMs(self: *const Intel) u64 {
        return @as(u64, @intCast(@max(0, self.shrink_sec))) * std.time.ms_per_s;
    }

    pub const Wire = wire.Wire(Intel);
};
