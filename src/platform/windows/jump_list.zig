//! Windows' side of the taskbar menu's entries: the shell's custom destination list, holding one shortcut to this executable per task.
const std = @import("std");
const win32 = @import("win32.zig");
const jump_list = @import("../jump_list.zig");

const Task = jump_list.Task;

pub const IS_SUPPORTED = true;

pub fn setTasks(allocator: std.mem.Allocator, tasks: []const Task) !void {
    var arena_state: std.heap.ArenaAllocator = .init(allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var path_buffer: [win32.MAX_PATH:0]u16 = undefined;
    const executable_path = try win32.selfExecutablePathW(&path_buffer);

    const hr = win32.CoInitializeEx(null, win32.COINIT_APARTMENTTHREADED | win32.COINIT_DISABLE_OLE1DDE);
    if (hr < 0) return error.ComInitFailed;
    defer win32.CoUninitialize();

    const list = try create(win32.ICustomDestinationList, &win32.CLSID_DestinationList, &win32.IID_ICustomDestinationList);
    defer list.release();
    if (list.begin() < 0) return error.BeginListFailed;
    const links = try create(win32.IObjectCollection, &win32.CLSID_EnumerableObjectCollection, &win32.IID_IObjectCollection);
    defer links.release();
    for (tasks) |task| {
        const link = try createLink(arena, executable_path, task);
        defer link.release();
        if (links.add(link) < 0) return error.AddLinkFailed;
    }
    if (list.addTasks(links) < 0) return error.AddTasksFailed;
    if (list.commit() < 0) return error.CommitListFailed;
}

/// Caller releases it.
fn createLink(arena: std.mem.Allocator, executable_path: [:0]const u16, task: Task) !*win32.IShellLinkW {
    const link = try create(win32.IShellLinkW, &win32.CLSID_ShellLink, &win32.IID_IShellLinkW);
    errdefer link.release();
    if (link.setPath(executable_path) < 0) return error.SetPathFailed;
    if (link.setArguments(try std.unicode.utf8ToUtf16LeAllocZ(arena, task.argument)) < 0) return error.SetArgumentsFailed;
    if (link.setIcon(executable_path, 0) < 0) return error.SetIconFailed;

    const properties = link.properties() orelse return error.MissingProperties;
    defer properties.release();
    if (properties.setString(&win32.PKEY_Title, try std.unicode.utf8ToUtf16LeAllocZ(arena, task.label)) < 0) return error.SetTitleFailed;
    if (properties.commit() < 0) return error.CommitTitleFailed;
    return link;
}

/// Caller releases it; `interface_id` names `Interface`.
fn create(comptime Interface: type, class_id: *const win32.GUID, interface_id: *const win32.GUID) !*Interface {
    var created: ?*anyopaque = null;
    if (win32.CoCreateInstance(class_id, null, win32.CLSCTX_INPROC_SERVER, interface_id, &created) < 0) return error.CreateObjectFailed;
    return @ptrCast(@alignCast(created orelse return error.CreateObjectFailed));
}
