//! Processes' arguments, split from the command line Windows keeps for each.
const std = @import("std");
const win32 = @import("win32.zig");
const process_arguments = @import("../process_arguments.zig");

const Arguments = process_arguments.Arguments;
const ntdll = std.os.windows.ntdll;
const UNICODE_STRING = std.os.windows.UNICODE_STRING;

pub fn findProcesses(allocator: std.mem.Allocator, executable_name: []const u8) ![]u32 {
    const snapshot = win32.CreateToolhelp32Snapshot(win32.TH32CS_SNAPPROCESS, 0);
    if (snapshot == win32.INVALID_HANDLE_VALUE) return error.SnapshotFailed;
    defer _ = win32.CloseHandle(snapshot);

    var process_ids: std.ArrayList(u32) = .empty;
    errdefer process_ids.deinit(allocator);
    var entry: win32.PROCESSENTRY32 = undefined;
    entry.dwSize = @sizeOf(win32.PROCESSENTRY32);
    if (!win32.toBool(win32.Process32First(snapshot, &entry))) return error.SnapshotFailed;
    while (true) {
        const file_name = std.mem.sliceTo(&entry.szExeFile, 0);
        if (std.ascii.eqlIgnoreCase(file_name, executable_name)) try process_ids.append(allocator, entry.th32ProcessID);
        if (!win32.toBool(win32.Process32Next(snapshot, &entry))) break;
    }
    return process_ids.toOwnedSlice(allocator);
}

pub fn read(allocator: std.mem.Allocator, process_id: u32) !Arguments {
    const handle = win32.OpenProcess(win32.PROCESS_QUERY_LIMITED_INFORMATION, win32.FALSE, process_id) orelse return error.OpenFailed;
    defer _ = win32.CloseHandle(handle);
    // Fails for want of room, saying how much it needs.
    var unwritten: UNICODE_STRING = undefined;
    var size: win32.ULONG = 0;
    _ = ntdll.NtQueryInformationProcess(handle, .CommandLineInformation, &unwritten, 0, &size);
    if (size < @sizeOf(UNICODE_STRING)) return error.QueryFailed;
    const record = try allocator.alignedAlloc(u8, .of(UNICODE_STRING), size);
    defer {
        std.crypto.secureZero(u8, record);
        allocator.free(record);
    }
    if (ntdll.NtQueryInformationProcess(handle, .CommandLineInformation, record.ptr, size, null) != .SUCCESS) return error.QueryFailed;
    const command_line: *const UNICODE_STRING = @ptrCast(record.ptr);
    return split(allocator, command_line.slice());
}

fn split(allocator: std.mem.Allocator, command_line: []const u16) !Arguments {
    var it: std.process.Args.Iterator.Windows = try .init(allocator, command_line);
    defer {
        std.crypto.secureZero(u8, it.buffer);
        it.deinit();
    }
    // The iterator's own buffer has room for every argument and its NUL.
    var arguments: Arguments = .{ .buffer = try allocator.alloc(u8, it.buffer.len), .length = 0 };
    errdefer arguments.deinit(allocator);
    var writer: std.Io.Writer = .fixed(arguments.buffer);
    while (it.next()) |argument| {
        try writer.writeAll(argument);
        try writer.writeByte(0);
    }
    arguments.length = writer.end;
    return arguments;
}

const testing = std.testing;

test "split takes a quoted program path and a quoted argument apart" {
    var arguments = try split(testing.allocator, std.unicode.utf8ToUtf16LeStringLiteral("\"C:\\EVE Online\\exefile.exe\" /noconsole \"/settingsprofile=My Alts\""));
    defer arguments.deinit(testing.allocator);
    var it = arguments.iterate();
    try testing.expectEqualStrings("C:\\EVE Online\\exefile.exe", it.next().?);
    try testing.expectEqualStrings("/noconsole", it.next().?);
    try testing.expectEqualStrings("/settingsprofile=My Alts", it.next().?);
    try testing.expectEqual(null, it.next());
}
