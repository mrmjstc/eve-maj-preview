//! Windows' folder and file pickers: the shell's IFileOpenDialog.
const std = @import("std");
const win32 = @import("win32.zig");
const os_error = @import("os_error.zig");
const handles = @import("handles.zig");
const file_picker = @import("../file_picker.zig");

const Request = file_picker.Request;

pub fn isAvailable() bool {
    return true;
}

pub fn show(allocator: std.mem.Allocator, io: std.Io, request: Request) !?[]const u8 {
    _ = io;
    // Every string the dialog is handed stays alive until it closes.
    var arena_state: std.heap.ArenaAllocator = .init(allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    try initDialogCom();
    defer win32.CoUninitialize();
    const dialog = try createFileOpenDialog();
    defer dialog.release();

    _ = dialog.setTitle(try std.unicode.utf8ToUtf16LeAllocZ(arena, request.title));
    if (request.start_folder) |folder| {
        var folder_item: ?*win32.IShellItem = null;
        // A missing folder leaves the picker where Windows last left it.
        if (win32.SHCreateItemFromParsingName(try std.unicode.utf8ToUtf16LeAllocZ(arena, folder), null, &win32.IID_IShellItem, &folder_item) >= 0) {
            if (folder_item) |item| {
                defer item.release();
                _ = dialog.setFolder(item);
            }
        }
    }
    if (request.filter) |filter| {
        const specs = [_]win32.COMDLG_FILTERSPEC{.{
            .pszName = try std.unicode.utf8ToUtf16LeAllocZ(arena, filter.name),
            .pszSpec = try std.unicode.utf8ToUtf16LeAllocZ(arena, filter.spec),
        }};
        _ = dialog.setFileTypes(&specs);
    } else {
        _ = dialog.setOptions(win32.FOS_PICKFOLDERS);
    }
    return showAndGetPath(allocator, dialog, if (request.owner) |owner| handles.hwndOf(owner) else null);
}

/// The caller pairs it with CoUninitialize.
fn initDialogCom() !void {
    try os_error.check(.err, win32.CoInitializeEx(null, win32.COINIT_APARTMENTTHREADED | win32.COINIT_DISABLE_OLE1DDE), error.ComInitFailed);
}

/// Caller releases it.
fn createFileOpenDialog() !*win32.IFileOpenDialog {
    var dialog_pointer: ?*anyopaque = null;
    try os_error.check(.err, win32.CoCreateInstance(&win32.CLSID_FileOpenDialog, null, win32.CLSCTX_INPROC_SERVER, &win32.IID_IFileOpenDialog, &dialog_pointer), error.CreateDialogFailed);
    const created = dialog_pointer orelse return error.CreateDialogFailed;
    return @ptrCast(@alignCast(created));
}

/// Caller frees; null if cancelled.
fn showAndGetPath(allocator: std.mem.Allocator, dialog: *win32.IFileOpenDialog, owner: ?win32.HWND) !?[]const u8 {
    const hr = dialog.show(owner);
    if (hr == win32.HRESULT_CANCELLED) return null;
    try os_error.check(.err, hr, error.PickerFailed);
    const result_item = dialog.chosenItem() orelse return error.PickerFailed;
    defer result_item.release();

    // Null for a place with no path of its own, such as a library.
    const path_wide = result_item.displayName(win32.SIGDN_FILESYSPATH) orelse return error.MissingPath;
    defer win32.CoTaskMemFree(path_wide);
    return try std.unicode.utf16LeToUtf8Alloc(allocator, std.mem.span(path_wide));
}
