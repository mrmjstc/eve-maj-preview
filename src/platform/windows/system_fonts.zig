//! Windows' installed fonts: GDI matches a font setting to a face, whose file it reads back.
const std = @import("std");
const win32 = @import("win32.zig");
const fonts = @import("../fonts.zig");
const system_fonts = @import("../system_fonts.zig");
const font_collection = @import("../../util/font_collection.zig");
const log = @import("../../log.zig");

const FontFile = system_fonts.FontFile;
const slog = log.Scoped("system_fonts");

/// GetFontData's table for a whole .ttc file: the tag 'ttcf' read as a little-endian DWORD.
const COLLECTION_TABLE: win32.DWORD = 0x6663_7474;
/// GetFontData's table for the selected face itself, from its table directory on.
const FACE_TABLE: win32.DWORD = 0;
/// Any size will do, as GDI matches the same face at every size.
const MATCH_HEIGHT = 16;

pub fn find(allocator: std.mem.Allocator, name: []const u8, weight: fonts.Weight) !?FontFile {
    const terminated_name = try allocator.dupeSentinel(u8, name, 0);
    defer allocator.free(terminated_name);
    const font = createFont(terminated_name, weight) orelse return error.CreateFontFailed;
    defer _ = win32.DeleteObject(win32.gdiObject(font));
    const hdc = win32.CreateCompatibleDC(null) orelse return error.CreateDCFailed;
    defer _ = win32.DeleteDC(hdc);
    const original_font = win32.SelectObject(hdc, win32.gdiObject(font)) orelse return error.SelectObjectFailed;
    defer _ = win32.SelectObject(hdc, original_font);

    if (try fontData(allocator, hdc, COLLECTION_TABLE)) |collection| {
        errdefer allocator.free(collection);
        return .{ .data = collection, .face_index = try collectionIndex(allocator, hdc, name, collection) };
    }
    // GDI has no file data to give for a bitmap or vector font, such as Fixedsys.
    const data = try fontData(allocator, hdc, FACE_TABLE) orelse return error.GetFontDataFailed;
    return .{ .data = data, .face_index = 0 };
}

fn createFont(name: [:0]const u8, weight: fonts.Weight) ?win32.HFONT {
    return win32.CreateFontA(
        -MATCH_HEIGHT,
        0,
        0,
        0,
        if (weight.isBold()) win32.FW_BOLD else win32.FW_NORMAL,
        if (weight.isItalic()) 1 else 0,
        0,
        0,
        win32.DEFAULT_CHARSET,
        win32.OUT_DEFAULT_PRECIS,
        win32.CLIP_DEFAULT_PRECIS,
        win32.DEFAULT_QUALITY,
        win32.DEFAULT_PITCH,
        name.ptr,
    );
}

/// Null when the selected font has no such table.
fn fontData(allocator: std.mem.Allocator, hdc: win32.HDC, table: win32.DWORD) !?[]u8 {
    const length = win32.GetFontData(hdc, table, 0, null, 0);
    if (length == win32.GDI_ERROR or length == 0) return null;
    const data = try allocator.alloc(u8, length);
    errdefer allocator.free(data);
    if (win32.GetFontData(hdc, table, 0, data.ptr, length) != length) return error.GetFontDataFailed;
    return data;
}

/// Which face of `collection` the DC's font is, by its table directory; the first face, logged, if none matches.
fn collectionIndex(allocator: std.mem.Allocator, hdc: win32.HDC, name: []const u8, collection: []const u8) !u32 {
    var offset_table: [font_collection.OFFSET_TABLE_LENGTH]u8 = undefined;
    if (win32.GetFontData(hdc, FACE_TABLE, 0, &offset_table, offset_table.len) != offset_table.len) return error.GetFontDataFailed;
    const length = font_collection.directoryLength(&offset_table) orelse return error.GetFontDataFailed;
    const directory = try allocator.alloc(u8, length);
    defer allocator.free(directory);
    if (win32.GetFontData(hdc, FACE_TABLE, 0, directory.ptr, @intCast(length)) != length) return error.GetFontDataFailed;
    return font_collection.faceIndex(collection, directory) orelse {
        slog.warn("Failed to find font '{s}' in its collection, so its first face is drawn", .{name});
        return 0;
    };
}
