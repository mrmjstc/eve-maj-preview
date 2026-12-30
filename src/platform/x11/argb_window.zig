//! Windows with per-pixel alpha (a 32-bit ARGB visual) that the compositor blends over what's beneath: X11's layered windows, as a thumbnail's text and border use.
const xlib = @import("xlib.zig");
const connection_mod = @import("connection.zig");
const event_decoder = @import("event_decoder.zig");
const topmost = @import("topmost.zig");
const dirty_rows = @import("../../util/dirty_rows.zig");
const geometry = @import("../../util/geometry.zig");
const pixel_buffer = @import("../../util/pixel_buffer.zig");

const Canvas = pixel_buffer.Canvas;
const Connection = connection_mod.Connection;
const Point = geometry.Point;
const Size = geometry.Size;

pub const ARGB_DEPTH = 32;

pub const Kind = union(enum) {
    /// Override-redirect, so the app places and stacks it.
    popup,
    /// The window manager's, to move, stack, focus and size, without its frame; it takes the keyboard too.
    managed,
    /// The window manager's to stack, but placed and sized by the app.
    overlay,
    /// Inside this window, for the app to blend into it.
    child: xlib.Window,
};

pub const ArgbWindow = struct {
    window: xlib.Window,
    colormap: xlib.Colormap,
    gc: xlib.GC,

    /// Hidden until mapped, and clear until the first present; reports its exposures and the pointer's presses, moves and leaving.
    pub fn init(connection: *const Connection, position: Point, size: Size, name: [*:0]const u8, kind: Kind) !ArgbWindow {
        var info: xlib.XVisualInfo = undefined;
        if (xlib.XMatchVisualInfo(connection.display, xlib.XDefaultScreen(connection.display), ARGB_DEPTH, xlib.TrueColor, &info) == 0) return error.MissingArgbVisual;
        const visual = info.visual orelse return error.MissingArgbVisual;
        const colormap = xlib.XCreateColormap(connection.display, connection.root, visual, xlib.AllocNone);
        errdefer _ = xlib.XFreeColormap(connection.display, colormap);
        // A window of another depth than its parent needs its own colormap and border pixel, or the server refuses it.
        var attributes: xlib.XSetWindowAttributes = .{
            .background_pixel = 0,
            .border_pixel = 0,
            .colormap = colormap,
            .override_redirect = @intFromBool(kind == .popup),
            .event_mask = event_decoder.INPUT_MASK | switch (kind) {
                .popup, .child => xlib.NoEventMask,
                .managed => xlib.KeyPressMask | xlib.FocusChangeMask | xlib.StructureNotifyMask | xlib.PropertyChangeMask,
                .overlay => xlib.PropertyChangeMask,
            },
        };
        const mask = xlib.CWBackPixel | xlib.CWBorderPixel | xlib.CWColormap | xlib.CWOverrideRedirect | xlib.CWEventMask;
        const parent = switch (kind) {
            .popup, .managed, .overlay => connection.root,
            .child => |window| window,
        };
        const window = xlib.XCreateWindow(connection.display, parent, position.x, position.y, xlib.dimensionOf(size.width), xlib.dimensionOf(size.height), 0, ARGB_DEPTH, xlib.InputOutput, visual, mask, &attributes);
        if (window == .none) return error.CreateWindowFailed;
        errdefer _ = xlib.XDestroyWindow(connection.display, window);
        const gc = xlib.XCreateGC(connection.display, window.drawable(), 0, null) orelse return error.CreateGcFailed;
        _ = xlib.XStoreName(connection.display, window, name);
        connection.setAppClass(window);
        return .{ .window = window, .colormap = colormap, .gc = gc };
    }

    pub fn deinit(self: *ArgbWindow, connection: *const Connection) void {
        _ = xlib.XFreeGC(connection.display, self.gc);
        _ = xlib.XDestroyWindow(connection.display, self.window);
        _ = xlib.XFreeColormap(connection.display, self.colormap);
    }

    /// Raises and maps a popup, then waits for the server, since pixels put or keyboard grabs made before it's mapped are lost.
    pub fn mapAndWait(self: *const ArgbWindow, connection: *const Connection) void {
        topmost.show(connection, self.window);
        _ = xlib.XSync(connection.display, 0);
    }

    /// Replaces the window's pixels with `canvas`, premultiplied as pixel_buffer draws it, from the top-left corner.
    pub fn present(self: *const ArgbWindow, connection: *const Connection, canvas: Canvas) !void {
        try self.presentRows(connection, canvas, .{ .top = 0, .bottom = canvas.height });
    }

    /// As present, but sends only the rows in `rows`; the rest must already show.
    pub fn presentRows(self: *const ArgbWindow, connection: *const Connection, canvas: Canvas, rows: dirty_rows.Band) !void {
        var image: xlib.XImage = .{
            .width = @intCast(canvas.width),
            .height = @intCast(canvas.height),
            .format = xlib.ZPixmap,
            .data = @ptrCast(canvas.pixels.ptr),
            .byte_order = xlib.LSBFirst,
            .bitmap_unit = ARGB_DEPTH,
            .bitmap_bit_order = xlib.LSBFirst,
            .bitmap_pad = ARGB_DEPTH,
            .depth = ARGB_DEPTH,
            .bytes_per_line = @intCast(canvas.width * @sizeOf(u32)),
            .bits_per_pixel = ARGB_DEPTH,
            .red_mask = 0x00ff0000,
            .green_mask = 0x0000ff00,
            .blue_mask = 0x000000ff,
        };
        if (xlib.XInitImage(&image) == 0) return error.InitImageFailed;
        _ = xlib.XPutImage(connection.display, self.window.drawable(), self.gc, &image, 0, @intCast(rows.top), 0, @intCast(rows.top), @intCast(canvas.width), @intCast(rows.height()));
    }
};
