//! Opening links in the default browser and folders in Finder.
const std = @import("std");

extern fn services_open_url(url: [*]const u8, url_length: usize) bool;
extern fn services_open_folder(path: [*]const u8, path_length: usize) bool;

pub fn openUrl(url: []const u8) !void {
    if (!services_open_url(url.ptr, url.len)) return error.OpenFailed;
}

pub fn openFolder(_: std.mem.Allocator, path: []const u8) !void {
    if (!services_open_folder(path.ptr, path.len)) return error.OpenFailed;
}
