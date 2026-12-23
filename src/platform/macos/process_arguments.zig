//! Processes' arguments from the kernel's copy of what each was started with.
const std = @import("std");
const native = @import("native.zig");
const process_arguments = @import("../process_arguments.zig");

const Arguments = process_arguments.Arguments;

// sys/sysctl.h.
const CTL_KERN = 1;
const KERN_ARGMAX = 8;
const KERN_PROCARGS2 = 49;
/// PROC_PIDPATHINFO_MAXSIZE.
const MAX_PATH_LENGTH = 4096;
/// Room for processes started between counting them and listing them.
const SPARE_PROCESSES = 64;

/// Fills `process_ids` and returns how many processes it wrote, or how many there are when it's null; 0 or less on failure.
extern "c" fn proc_listallpids(process_ids: ?[*]c_int, size_bytes: c_int) c_int;

pub fn findProcesses(allocator: std.mem.Allocator, executable_name: []const u8) ![]u32 {
    const count = proc_listallpids(null, 0);
    if (count <= 0) return error.ListFailed;
    const all = try allocator.alloc(c_int, @as(usize, @intCast(count)) + SPARE_PROCESSES);
    defer allocator.free(all);
    const listed_count = proc_listallpids(all.ptr, @intCast(all.len * @sizeOf(c_int)));
    if (listed_count <= 0) return error.ListFailed;
    var process_ids: std.ArrayList(u32) = .empty;
    errdefer process_ids.deinit(allocator);
    for (all[0..@min(all.len, @as(usize, @intCast(listed_count)))]) |process_id| {
        var path_buffer: [MAX_PATH_LENGTH]u8 = undefined;
        const length = native.maj_process_path(process_id, &path_buffer, path_buffer.len);
        if (endsInPath(path_buffer[0..length], executable_name)) try process_ids.append(allocator, @intCast(process_id));
    }
    return process_ids.toOwnedSlice(allocator);
}

pub fn read(allocator: std.mem.Allocator, process_id: u32) !Arguments {
    var max_size: c_int = 0;
    var max_size_length: usize = @sizeOf(c_int);
    if (std.c.sysctl(&.{ CTL_KERN, KERN_ARGMAX }, 2, &max_size, &max_size_length, null, 0) != 0 or max_size <= 0) return error.ReadFailed;
    const buffer = try allocator.alloc(u8, @intCast(max_size));
    // All of it, as what's cut away below holds the process's environment.
    var arguments: Arguments = .{ .buffer = buffer, .length = 0 };
    errdefer arguments.deinit(allocator);
    var size = buffer.len;
    const id = std.math.cast(c_int, process_id) orelse return error.ReadFailed;
    if (std.c.sysctl(&.{ CTL_KERN, KERN_PROCARGS2, id }, 3, buffer.ptr, &size, null, 0) != 0) return error.ReadFailed;
    const found = argumentsIn(buffer[0..size]) orelse return error.MissingArguments;
    arguments.length = found.len;
    @memmove(buffer[0..found.len], found);
    std.crypto.secureZero(u8, buffer[found.len..]);
    return arguments;
}

/// Whether `path` is, or ends in a folder's, `name`, in any case.
fn endsInPath(path: []const u8, name: []const u8) bool {
    if (!std.ascii.endsWithIgnoreCase(path, name)) return false;
    return path.len == name.len or path[path.len - name.len - 1] == '/';
}

/// The arguments alone in KERN_PROCARGS2's record: their count, the executable's path, NULs to an even address, the arguments, then the environment.
fn argumentsIn(record: []const u8) ?[]const u8 {
    if (record.len < @sizeOf(c_int)) return null;
    const count = std.mem.readInt(c_int, record[0..@sizeOf(c_int)], .native);
    const path_and_rest = record[@sizeOf(c_int)..];
    const path_length = std.mem.findScalar(u8, path_and_rest, 0) orelse return null;
    const padded = path_and_rest[path_length..];
    const start = std.mem.findNone(u8, padded, "\x00") orelse return null;
    const rest = padded[start..];
    var end: usize = 0;
    var remaining = count;
    while (remaining > 0) : (remaining -= 1) {
        end = (std.mem.findScalarPos(u8, rest, end, 0) orelse return null) + 1;
    }
    return if (end == 0) null else rest[0..end];
}

const testing = std.testing;

test "argumentsIn leaves out the executable's path and the environment" {
    const record = std.mem.toBytes(@as(c_int, 3)) ++ "/Games/EVE\x00\x00\x00EVE\x00/LauncherData=YTox\x00\x00HOME=/Users/a\x00SECRET=b\x00";
    try testing.expectEqualStrings("EVE\x00/LauncherData=YTox\x00\x00", argumentsIn(record).?);
}

test "argumentsIn is null for a record cut short" {
    try testing.expectEqual(null, argumentsIn("ab"));
    try testing.expectEqual(null, argumentsIn(&std.mem.toBytes(@as(c_int, 1))));
    try testing.expectEqual(null, argumentsIn(std.mem.toBytes(@as(c_int, 2)) ++ "/a\x00a\x00b"));
}

test "endsInPath takes whole path parts only" {
    try testing.expect(endsInPath("/tq/EVE.app/Contents/Resources/build/bin64/exefile", "EVE.app/Contents/Resources/build/bin64/exefile"));
    try testing.expect(!endsInPath("/tq/MyEVE.app/Contents/Resources/build/bin64/exefile", "EVE.app/Contents/Resources/build/bin64/exefile"));
    try testing.expect(!endsInPath("", "EVE"));
}

test "this test's own process is found by its file name, with its arguments" {
    const own_process_id: u32 = @intCast(std.c.getpid());
    var arguments = try read(testing.allocator, own_process_id);
    defer arguments.deinit(testing.allocator);
    var it = arguments.iterate();
    const program = it.next().?;
    const name_index = if (std.mem.findScalarLast(u8, program, '/')) |separator_index| separator_index + 1 else 0;
    const process_ids = try findProcesses(testing.allocator, program[name_index..]);
    defer testing.allocator.free(process_ids);
    try testing.expect(std.mem.findScalar(u32, process_ids, own_process_id) != null);
}
