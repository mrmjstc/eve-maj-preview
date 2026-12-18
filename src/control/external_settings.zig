//! Applies the global settings that reach outside the app: the log, the startup entry and the protocol handler.
const std = @import("std");
const protocol_handler = @import("../platform/protocol_handler.zig");
const run_on_startup = @import("../platform/run_on_startup.zig");
const config = @import("../config.zig");
const log = @import("../log.zig");

/// At launch and after each Save.
pub fn apply(allocator: std.mem.Allocator, io: std.Io, settings: *const config.Global) void {
    // Before the level, whose first setting writes out the lines held until then.
    if (settings.logNameKey()) |key| log.setNameKey(key);
    log.setHidesNames(settings.hide_names_in_logs);
    log.setLevel(settings.log_level);
    if (settings.log_level == .debug) log.openDebugConsole() else log.closeDebugConsole();
    // Every launch too, since the startup entry can be lost or point at a moved executable while the setting stays on.
    run_on_startup.apply(allocator, io, settings.run_on_startup);
    if (settings.auto_register_protocol) protocol_handler.ensureRegistered(allocator, io);
}
