//! Processes' arguments from /proc/<pid>/cmdline, where a Wine program's start with its Windows path.
const std = @import("std");
const proc = @import("proc.zig");
const process_arguments = @import("../process_arguments.zig");

const Arguments = process_arguments.Arguments;

/// Far past an EVE client's, which run to a few KB.
const MAX_ARGUMENTS_SIZE = 128 * 1024;
const MAX_PROGRAM_LENGTH = 4096;

pub fn findProcesses(allocator: std.mem.Allocator, executable_name: []const u8) ![]u32 {
    const dir = std.c.opendir("/proc") orelse return error.OpenFailed;
    defer _ = std.c.closedir(dir);
    var process_ids: std.ArrayList(u32) = .empty;
    errdefer process_ids.deinit(allocator);
    while (std.c.readdir(dir)) |entry| {
        // The rest of /proc isn't processes.
        const process_id = std.fmt.parseInt(u32, std.mem.sliceTo(&entry.name, 0), 10) catch continue;
        var program_buffer: [MAX_PROGRAM_LENGTH]u8 = undefined;
        const program = proc.program(process_id, &program_buffer) orelse continue;
        if (std.ascii.eqlIgnoreCase(fileName(program), executable_name)) try process_ids.append(allocator, process_id);
    }
    return process_ids.toOwnedSlice(allocator);
}

pub fn read(allocator: std.mem.Allocator, process_id: u32) !Arguments {
    var path_buffer: [64]u8 = undefined;
    const path = std.mem.printSentinel(&path_buffer, "/proc/{d}/cmdline", .{process_id}, 0) catch unreachable;
    const buffer = try allocator.alloc(u8, MAX_ARGUMENTS_SIZE);
    var arguments: Arguments = .{ .buffer = buffer, .length = 0 };
    errdefer arguments.deinit(allocator);
    const text = proc.readAll(path, buffer) orelse return error.OpenFailed;
    if (text.len == 0) return error.MissingArguments;
    arguments.length = text.len;
    return arguments;
}

/// Past the last separator of a Linux or Windows path.
fn fileName(path: []const u8) []const u8 {
    const separator_index = std.mem.findLastAny(u8, path, "/\\") orelse return path;
    return path[separator_index + 1 ..];
}

const testing = std.testing;

test "fileName takes the end of Wine's Windows paths and of Linux ones" {
    try testing.expectEqualStrings("exefile.exe", fileName("C:\\EVE\\SharedCache\\tq\\bin64\\exefile.exe"));
    try testing.expectEqualStrings("exefile.exe", fileName("/games/eve/exefile.exe"));
    try testing.expectEqualStrings("exefile.exe", fileName("exefile.exe"));
}

test "this test's own process is found by its file name, with its arguments" {
    const own_process_id: u32 = @intCast(std.c.getpid());
    var arguments = try read(testing.allocator, own_process_id);
    defer arguments.deinit(testing.allocator);
    var it = arguments.iterate();
    const process_ids = try findProcesses(testing.allocator, fileName(it.next().?));
    defer testing.allocator.free(process_ids);
    try testing.expect(std.mem.findScalar(u32, process_ids, own_process_id) != null);
}
