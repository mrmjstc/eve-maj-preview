//! Pointing log folders that don't exist at a running client's, since off Windows EVE's Wine prefix is a guess until a client runs.
const std = @import("std");
const documents_folder = @import("../platform/documents_folder.zig");
const config = @import("../config.zig");
const scout = @import("../clients/scout.zig");
const log = @import("../log.zig");

const slog = log.Scoped("chatlog");

/// A copy of `global` following a client's log folders, for the caller to adopt and deinit; null when there's none to follow.
pub fn followClients(allocator: std.mem.Allocator, io: std.Io, global: *const config.Global, windows: []const scout.EveWindow) ?config.Global {
    if (!documents_folder.FINDS_CLIENT_FOLDERS) return null;
    if (!global.chatlog.hasMissingDir(io)) return null;
    var draft = global.clone(allocator) catch |err| {
        slog.warn("Failed to copy the settings to follow a client's log folders: {}", .{err});
        return null;
    };
    for (windows) |window| {
        const changed = draft.chatlog.followClient(allocator, io, window.process_id) catch |err| {
            slog.warn("Failed to find the log folders of process {d}: {}", .{ window.process_id, err });
            continue;
        };
        if (changed) break;
    } else {
        draft.deinit();
        return null;
    }
    slog.info("Following a client's log folders: '{s}' and '{s}'", .{ draft.chatlog.chatlog_dir, draft.chatlog.gamelog_dir });
    return draft;
}
