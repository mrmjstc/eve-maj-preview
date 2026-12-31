//! A stand-in EVE client: one window with a client's class, title and size, showing its character's name.
const std = @import("std");

const log = std.log.scoped(.client);

/// What preview tools recognise a client's window by, besides the exe's name.
const CLASS_NAME = "trinityWindow";
const USAGE = "Usage: exefile --client <character name>\n";
/// EVE's own limit.
const MAX_NAME_LENGTH = 37;
/// 16:9, like the game's own window.
const WIDTH = 1024;
const HEIGHT = 576;
/// 0xBBGGRR, one per character, so previews tell clients apart at a glance.
const TINTS = [_]u32{ 0x412A1B, 0x411B2D, 0x30411B, 0x1B3041, 0x2A1B41, 0x413B1B, 0x1B4133, 0x1B1B3A };
const NAME_COLOR: u32 = 0xE1E6E8;
const STATE_COLOR: u32 = 0x8F9496;

const WM_DESTROY = 0x0002;
const WM_PAINT = 0x000F;
const WM_ERASEBKGND = 0x0014;
const CS_REDRAW = 0x0001 | 0x0002;
const WS_OVERLAPPEDWINDOW = 0x00CF0000;
const WS_VISIBLE = 0x10000000;
const CW_USEDEFAULT: c_int = std.math.minInt(c_int);
const TRANSPARENT = 1;
const TA_CENTER_BASELINE = 6 | 24;
const FW_NORMAL = 400;
const FW_SEMIBOLD = 600;
const DEFAULT_CHARSET = 1;
const ANTIALIASED_QUALITY = 4;
const PER_MONITOR_AWARE_V2: isize = -4;

const HWND = *opaque {};
const HDC = *opaque {};
const HGDIOBJ = *opaque {};
const HCURSOR = *opaque {};
const HINSTANCE = *opaque {};
const WindowProc = *const fn (HWND, c_uint, usize, isize) callconv(.c) isize;

const Rect = extern struct { left: c_int, top: c_int, right: c_int, bottom: c_int };

const Message = extern struct { hwnd: ?HWND, message: c_uint, wParam: usize, lParam: isize, time: u32, x: c_int, y: c_int };

const PaintStruct = extern struct { hdc: ?HDC, erase: c_int, paint: Rect, restore: c_int, update: c_int, reserved: [32]u8 };

const WindowClass = extern struct {
    size: c_uint = @sizeOf(WindowClass),
    style: c_uint,
    window_proc: WindowProc,
    class_extra: c_int = 0,
    window_extra: c_int = 0,
    instance: ?HINSTANCE,
    icon: ?*anyopaque = null,
    cursor: ?HCURSOR,
    background: ?HGDIOBJ = null,
    menu_name: ?[*:0]const u8 = null,
    class_name: [*:0]const u8,
    small_icon: ?*anyopaque = null,
};

extern "kernel32" fn GetModuleHandleA(name: ?[*:0]const u8) callconv(.c) ?HINSTANCE;
extern "kernel32" fn GetLastError() callconv(.c) u32;
extern "user32" fn SetProcessDpiAwarenessContext(context: isize) callconv(.c) c_int;
extern "user32" fn LoadCursorA(instance: ?HINSTANCE, name: usize) callconv(.c) ?HCURSOR;
extern "user32" fn RegisterClassExA(class: *const WindowClass) callconv(.c) u16;
extern "user32" fn CreateWindowExA(ex_style: u32, class_name: [*:0]const u8, title: [*:0]const u8, style: u32, x: c_int, y: c_int, width: c_int, height: c_int, parent: ?HWND, menu: ?*anyopaque, instance: ?HINSTANCE, parameter: ?*anyopaque) callconv(.c) ?HWND;
extern "user32" fn DefWindowProcA(hwnd: HWND, msg: c_uint, wParam: usize, lParam: isize) callconv(.c) isize;
extern "user32" fn GetMessageA(message: *Message, hwnd: ?HWND, first: c_uint, last: c_uint) callconv(.c) c_int;
extern "user32" fn TranslateMessage(message: *const Message) callconv(.c) c_int;
extern "user32" fn DispatchMessageA(message: *const Message) callconv(.c) isize;
extern "user32" fn PostQuitMessage(exit_code: c_int) callconv(.c) void;
extern "user32" fn BeginPaint(hwnd: HWND, paint: *PaintStruct) callconv(.c) ?HDC;
extern "user32" fn EndPaint(hwnd: HWND, paint: *const PaintStruct) callconv(.c) c_int;
extern "user32" fn GetClientRect(hwnd: HWND, rect: *Rect) callconv(.c) c_int;
extern "user32" fn FillRect(hdc: HDC, rect: *const Rect, brush: HGDIOBJ) callconv(.c) c_int;
extern "gdi32" fn CreateSolidBrush(color: u32) callconv(.c) ?HGDIOBJ;
extern "gdi32" fn CreateFontA(height: c_int, width: c_int, escapement: c_int, orientation: c_int, weight: c_int, italic: u32, underline: u32, strike_out: u32, charset: u32, out_precision: u32, clip_precision: u32, quality: u32, pitch: u32, face: [*:0]const u8) callconv(.c) ?HGDIOBJ;
extern "gdi32" fn SelectObject(hdc: HDC, object: HGDIOBJ) callconv(.c) ?HGDIOBJ;
extern "gdi32" fn SetBkMode(hdc: HDC, mode: c_int) callconv(.c) c_int;
extern "gdi32" fn SetTextAlign(hdc: HDC, alignment: c_uint) callconv(.c) c_uint;
extern "gdi32" fn SetTextColor(hdc: HDC, color: u32) callconv(.c) u32;
extern "gdi32" fn TextOutA(hdc: HDC, x: c_int, y: c_int, text: [*]const u8, length: c_int) callconv(.c) c_int;

var g_name: []const u8 = "";
// These three end with the process.
var g_background: ?HGDIOBJ = null;
var g_name_font: ?HGDIOBJ = null;
var g_state_font: ?HGDIOBJ = null;

pub fn main(init: std.process.Init) !void {
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    if (arguments.len != 3 or !std.mem.eql(u8, arguments[1], "--client") or arguments[2].len == 0 or arguments[2].len > MAX_NAME_LENGTH) {
        std.debug.print(USAGE, .{});
        return error.InvalidArguments;
    }
    g_name = arguments[2];
    // Before any window, or Windows stretches it on scaled monitors.
    _ = SetProcessDpiAwarenessContext(PER_MONITOR_AWARE_V2);
    g_background = CreateSolidBrush(TINTS[std.hash.Crc32.hash(g_name) % TINTS.len]);
    g_name_font = createFont(-56, FW_SEMIBOLD);
    g_state_font = createFont(-24, FW_NORMAL);

    const instance = GetModuleHandleA(null);
    const class: WindowClass = .{ .style = CS_REDRAW, .window_proc = windowProc, .instance = instance, .cursor = LoadCursorA(null, 32512), .class_name = CLASS_NAME };
    if (RegisterClassExA(&class) == 0) {
        log.err("Failed to register the window class: error {d}", .{GetLastError()});
        return error.RegisterClassFailed;
    }
    const title = try std.fmt.allocPrintSentinel(init.arena.allocator(), "EVE - {s}", .{g_name}, 0);
    _ = CreateWindowExA(0, CLASS_NAME, title, WS_OVERLAPPEDWINDOW | WS_VISIBLE, CW_USEDEFAULT, CW_USEDEFAULT, WIDTH, HEIGHT, null, null, instance, null) orelse {
        log.err("Failed to create the window for '{s}': error {d}", .{ g_name, GetLastError() });
        return error.CreateWindowFailed;
    };

    var message: Message = undefined;
    while (GetMessageA(&message, null, 0, 0) > 0) {
        _ = TranslateMessage(&message);
        _ = DispatchMessageA(&message);
    }
}

fn windowProc(hwnd: HWND, msg: c_uint, wParam: usize, lParam: isize) callconv(.c) isize {
    switch (msg) {
        WM_PAINT => paint(hwnd),
        WM_ERASEBKGND => return 1,
        WM_DESTROY => PostQuitMessage(0),
        else => return DefWindowProcA(hwnd, msg, wParam, lParam),
    }
    return 0;
}

fn paint(hwnd: HWND) void {
    var paint_struct: PaintStruct = undefined;
    const hdc = BeginPaint(hwnd, &paint_struct) orelse return;
    defer _ = EndPaint(hwnd, &paint_struct);
    var rect: Rect = undefined;
    if (GetClientRect(hwnd, &rect) == 0) return;
    if (g_background) |brush| _ = FillRect(hdc, &rect, brush);
    _ = SetBkMode(hdc, TRANSPARENT);
    _ = SetTextAlign(hdc, TA_CENTER_BASELINE);
    const center_x = @divTrunc(rect.right, 2);
    const middle = @divTrunc(rect.bottom, 2);
    drawText(hdc, center_x, middle - 8, g_name_font, NAME_COLOR, g_name);
    drawText(hdc, center_x, middle + 48, g_state_font, STATE_COLOR, "Logged in");
}

fn drawText(hdc: HDC, x: c_int, baseline: c_int, font: ?HGDIOBJ, color: u32, text: []const u8) void {
    if (font) |chosen| _ = SelectObject(hdc, chosen);
    _ = SetTextColor(hdc, color);
    _ = TextOutA(hdc, x, baseline, text.ptr, @intCast(text.len));
}

/// Null falls back to the window's own font.
fn createFont(height: c_int, weight: c_int) ?HGDIOBJ {
    return CreateFontA(height, 0, 0, 0, weight, 0, 0, 0, DEFAULT_CHARSET, 0, 0, ANTIALIASED_QUALITY, 0, "Segoe UI");
}
