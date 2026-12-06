//! Throwaway Linux prototype: finds EVE clients under X11, shows a live thumbnail of each, cycles them on F12 and focuses one on a click.
const std = @import("std");
const x = @import("x11.zig");

const MAX_CLIENTS = 8;
const THUMBNAIL_WIDTH = 320;
const THUMBNAIL_HEIGHT = 180;
const THUMBNAIL_GAP = 20;
const TITLE_PREFIX = "EVE";
const EXECUTABLE_NAME = "exefile.exe";

const Atoms = struct {
    net_client_list: x.Atom,
    net_active_window: x.Atom,
    net_wm_name: x.Atom,
    net_wm_pid: x.Atom,
    utf8_string: x.Atom,
    wm_name: x.Atom,

    fn init(display: *x.Display) Atoms {
        return .{
            .net_client_list = x.XInternAtom(display, "_NET_CLIENT_LIST", 0),
            .net_active_window = x.XInternAtom(display, "_NET_ACTIVE_WINDOW", 0),
            .net_wm_name = x.XInternAtom(display, "_NET_WM_NAME", 0),
            .net_wm_pid = x.XInternAtom(display, "_NET_WM_PID", 0),
            .utf8_string = x.XInternAtom(display, "UTF8_STRING", 0),
            .wm_name = x.XInternAtom(display, "WM_NAME", 0),
        };
    }
};

const Thumbnail = struct {
    window: x.Window,
    picture: x.Picture,
    source_pixmap: x.Pixmap,
    source_picture: x.Picture,
    damage: x.Damage,
};

const Client = struct {
    window: x.Window,
    title_buffer: [128]u8 = undefined,
    title_length: usize = 0,
    source_width: c_int = 0,
    source_height: c_int = 0,
    thumbnail: ?Thumbnail = null,

    fn title(self: *const Client) []const u8 {
        return self.title_buffer[0..self.title_length];
    }
};

const App = struct {
    io: std.Io,
    allocator: std.mem.Allocator,
    display: *x.Display,
    screen: c_int,
    root: x.Window,
    atoms: Atoms,
    damage_event_base: c_int,
    hotkey_code: u8,
    clients: [MAX_CLIENTS]Client = undefined,
    client_count: usize = 0,

    fn rebuild(self: *App) void {
        self.clear();
        self.client_count = self.scan(&self.clients);
        for (self.clients[0..self.client_count], 0..) |*client, i| {
            client.thumbnail = self.makeThumbnail(client, i);
            if (client.thumbnail) |*thumbnail| self.draw(client, thumbnail);
        }
        _ = x.XSync(self.display, 0);
        std.debug.print("{d} EVE client(s):", .{self.client_count});
        for (self.clients[0..self.client_count]) |*client| std.debug.print(" '{s}'", .{client.title()});
        std.debug.print("\n", .{});
    }

    fn clear(self: *App) void {
        for (self.clients[0..self.client_count]) |*client| {
            const thumbnail = client.thumbnail orelse continue;
            x.XDamageDestroy(self.display, thumbnail.damage);
            x.XRenderFreePicture(self.display, thumbnail.source_picture);
            x.XRenderFreePicture(self.display, thumbnail.picture);
            _ = x.XFreePixmap(self.display, thumbnail.source_pixmap);
            _ = x.XDestroyWindow(self.display, thumbnail.window);
        }
        self.client_count = 0;
    }

    /// The window manager's clients whose title starts with TITLE_PREFIX and whose process runs EXECUTABLE_NAME, written to `found`; their count.
    fn scan(self: *App, found: *[MAX_CLIENTS]Client) usize {
        var found_count: usize = 0;
        var item_count: usize = 0;
        const list = self.property(self.root, self.atoms.net_client_list, x.XA_WINDOW, &item_count) orelse {
            std.debug.print("No _NET_CLIENT_LIST: is a window manager running?\n", .{});
            return 0;
        };
        defer _ = x.XFree(list);
        const windows: [*]const c_ulong = @ptrCast(@alignCast(list));
        for (windows[0..item_count]) |window| {
            if (found_count == MAX_CLIENTS) break;
            var client: Client = .{ .window = window };
            client.title_length = self.readTitle(window, &client.title_buffer);
            if (!std.mem.startsWith(u8, client.title(), TITLE_PREFIX)) continue;
            if (!self.runsEve(window)) continue;
            // Title changes (login) and resizes both rebuild.
            _ = x.XSelectInput(self.display, window, x.PropertyChangeMask | x.StructureNotifyMask);
            found[found_count] = client;
            found_count += 1;
        }
        return found_count;
    }

    /// Whether the EVE windows differ from the shown ones; the client list also changes for every window KWin maps, ours included.
    fn haveClientsChanged(self: *App) bool {
        var found: [MAX_CLIENTS]Client = undefined;
        const found_count = self.scan(&found);
        if (found_count != self.client_count) return true;
        for (found[0..found_count], self.clients[0..self.client_count]) |fresh, shown| {
            if (fresh.window != shown.window) return true;
        }
        return false;
    }

    fn makeThumbnail(self: *App, client: *Client, index: usize) ?Thumbnail {
        var attributes: x.XWindowAttributes = undefined;
        if (x.XGetWindowAttributes(self.display, client.window, &attributes) == 0) return null;
        const source_visual = attributes.visual orelse return null;
        client.source_width = attributes.width;
        client.source_height = attributes.height;

        // A compositor already redirects top-level frames; the client window inside needs it too, to have a pixmap of its own.
        x.XCompositeRedirectWindow(self.display, client.window, x.CompositeRedirectAutomatic);
        const source_pixmap = x.XCompositeNameWindowPixmap(self.display, client.window);
        const source_format = x.XRenderFindVisualFormat(self.display, source_visual) orelse return null;
        const source_picture = x.XRenderCreatePicture(self.display, source_pixmap, source_format, 0, null);
        x.XRenderSetPictureFilter(self.display, source_picture, "bilinear", null, 0);
        var transform: x.XTransform = .{ .matrix = .{
            .{ x.toFixed(@as(f64, @floatFromInt(attributes.width)) / THUMBNAIL_WIDTH), 0, 0 },
            .{ 0, x.toFixed(@as(f64, @floatFromInt(attributes.height)) / THUMBNAIL_HEIGHT), 0 },
            .{ 0, 0, x.toFixed(1) },
        } };
        x.XRenderSetPictureTransform(self.display, source_picture, &transform);

        const visual = x.XDefaultVisual(self.display, self.screen);
        var window_attributes: x.XSetWindowAttributes = .{
            .background_pixel = 0,
            .override_redirect = 1,
            .event_mask = x.ExposureMask | x.ButtonPressMask,
        };
        const left: c_int = @intCast(THUMBNAIL_GAP + index * (THUMBNAIL_WIDTH + THUMBNAIL_GAP));
        const window = x.XCreateWindow(self.display, self.root, left, THUMBNAIL_GAP, THUMBNAIL_WIDTH, THUMBNAIL_HEIGHT, 0, x.XDefaultDepth(self.display, self.screen), x.InputOutput, visual, x.CWBackPixel | x.CWOverrideRedirect | x.CWEventMask, &window_attributes);
        _ = x.XStoreName(self.display, window, "EVE-Maj spike thumbnail");
        _ = x.XMapRaised(self.display, window);
        const window_format = x.XRenderFindVisualFormat(self.display, visual) orelse return null;
        const picture = x.XRenderCreatePicture(self.display, window, window_format, 0, null);
        const damage = x.XDamageCreate(self.display, client.window, x.XDamageReportNonEmpty);
        return .{ .window = window, .picture = picture, .source_pixmap = source_pixmap, .source_picture = source_picture, .damage = damage };
    }

    fn draw(self: *App, client: *const Client, thumbnail: *const Thumbnail) void {
        _ = client;
        x.XRenderComposite(self.display, x.PictOpSrc, thumbnail.source_picture, x.None, thumbnail.picture, 0, 0, 0, 0, 0, 0, THUMBNAIL_WIDTH, THUMBNAIL_HEIGHT);
    }

    fn handle(self: *App, event: *x.XEvent) void {
        switch (event.type) {
            x.KeyPress => if (event.xkey.keycode == self.hotkey_code) self.cycle(),
            x.ButtonPress => if (self.clientByThumbnail(event.xbutton.window)) |client| self.activate(client.window),
            x.Expose => if (self.clientByThumbnail(event.xany.window)) |client| self.draw(client, &client.thumbnail.?),
            x.PropertyNotify => {
                const atom = event.xproperty.atom;
                if (event.xproperty.window == self.root and atom == self.atoms.net_client_list) {
                    if (!self.haveClientsChanged()) return;
                    std.debug.print("Rebuild: the EVE windows changed\n", .{});
                    return self.rebuild();
                }
                if (event.xproperty.window != self.root and (atom == self.atoms.net_wm_name or atom == self.atoms.wm_name)) {
                    std.debug.print("Rebuild: title of 0x{x} changed\n", .{event.xproperty.window});
                    return self.rebuild();
                }
            },
            x.MapNotify => {
                // A remapped window gets a new backing pixmap, so the one named earlier stops updating.
                const client = self.clientByWindow(event.xany.window) orelse return;
                std.debug.print("Rebuild: '{s}' was mapped again\n", .{client.title()});
                self.rebuild();
            },
            x.ConfigureNotify => {
                const configure = event.xconfigure;
                const client = self.clientByWindow(configure.window) orelse return;
                if (configure.width != client.source_width or configure.height != client.source_height) {
                    std.debug.print("Rebuild: 0x{x} resized from {d}x{d} to {d}x{d}\n", .{ configure.window, client.source_width, client.source_height, configure.width, configure.height });
                    self.rebuild();
                }
            },
            else => {
                if (event.type != self.damage_event_base + x.XDamageNotify) return;
                const damage = event.xdamage.damage;
                x.XDamageSubtract(self.display, damage, x.None, x.None);
                for (self.clients[0..self.client_count]) |*client| {
                    const thumbnail = &(client.thumbnail orelse continue);
                    if (thumbnail.damage == damage) self.draw(client, thumbnail);
                }
            },
        }
    }

    /// Focuses the client after the active one, wrapping.
    fn cycle(self: *App) void {
        if (self.client_count == 0) return;
        const active = self.activeWindow();
        var next_index: usize = 0;
        for (self.clients[0..self.client_count], 0..) |client, i| {
            if (client.window == active) next_index = (i + 1) % self.client_count;
        }
        const next = &self.clients[next_index];
        std.debug.print("F12: focusing '{s}'\n", .{next.title()});
        self.activate(next.window);
    }

    /// Asks the window manager, as a pager would (source 2), which a focus-stealing guard lets through.
    fn activate(self: *App, window: x.Window) void {
        var event: x.XEvent = .{ .xclient = .{
            .type = x.ClientMessage,
            .serial = 0,
            .send_event = 1,
            .display = self.display,
            .window = window,
            .message_type = self.atoms.net_active_window,
            .format = 32,
            .data = .{ .l = .{ 2, x.CurrentTime, 0, 0, 0 } },
        } };
        _ = x.XSendEvent(self.display, self.root, 0, x.SubstructureRedirectMask | x.SubstructureNotifyMask, &event);
        _ = x.XFlush(self.display);
    }

    fn activeWindow(self: *App) x.Window {
        var item_count: usize = 0;
        const data = self.property(self.root, self.atoms.net_active_window, x.XA_WINDOW, &item_count) orelse return x.None;
        defer _ = x.XFree(data);
        if (item_count == 0) return x.None;
        return @as([*]const c_ulong, @ptrCast(@alignCast(data)))[0];
    }

    fn clientByThumbnail(self: *App, window: x.Window) ?*Client {
        for (self.clients[0..self.client_count]) |*client| {
            const thumbnail = client.thumbnail orelse continue;
            if (thumbnail.window == window) return client;
        }
        return null;
    }

    fn clientByWindow(self: *App, window: x.Window) ?*Client {
        for (self.clients[0..self.client_count]) |*client| {
            if (client.window == window) return client;
        }
        return null;
    }

    /// The UTF-8 _NET_WM_NAME, else WM_NAME, copied into `buffer`; its length.
    fn readTitle(self: *App, window: x.Window, buffer: []u8) usize {
        var item_count: usize = 0;
        const data = self.property(window, self.atoms.net_wm_name, self.atoms.utf8_string, &item_count) orelse
            self.property(window, self.atoms.wm_name, x.AnyPropertyType, &item_count) orelse return 0;
        defer _ = x.XFree(data);
        const length = @min(item_count, buffer.len);
        @memcpy(buffer[0..length], data[0..length]);
        return length;
    }

    /// Whether the window's process command line names EXECUTABLE_NAME, as Wine's and Proton's do.
    fn runsEve(self: *App, window: x.Window) bool {
        var item_count: usize = 0;
        const data = self.property(window, self.atoms.net_wm_pid, x.XA_CARDINAL, &item_count) orelse return false;
        defer _ = x.XFree(data);
        if (item_count == 0) return false;
        const process_id = @as([*]const c_ulong, @ptrCast(@alignCast(data)))[0];
        var path_buffer: [64]u8 = undefined;
        const path = std.mem.printSentinel(&path_buffer, "/proc/{d}/cmdline", .{process_id}, 0) catch return false;
        // /proc files report a size of 0, so read until the end rather than by the size.
        const fd = std.c.open(path.ptr, .{ .ACCMODE = .RDONLY });
        if (fd < 0) {
            std.debug.print("Failed to open '{s}'\n", .{path});
            return false;
        }
        defer _ = std.c.close(fd);
        var buffer: [16 * 1024]u8 = undefined;
        var length: usize = 0;
        while (length < buffer.len) {
            const count = std.c.read(fd, buffer[length..].ptr, buffer.len - length);
            if (count <= 0) break;
            length += @intCast(count);
        }
        return containsIgnoreCase(buffer[0..length], EXECUTABLE_NAME);
    }

    /// The property's items, which the caller frees with XFree; null if it's missing or empty.
    fn property(self: *App, window: x.Window, atom: x.Atom, wanted_type: x.Atom, item_count: *usize) ?[*]u8 {
        var actual_type: x.Atom = 0;
        var actual_format: c_int = 0;
        var count: c_ulong = 0;
        var bytes_after: c_ulong = 0;
        var data: ?[*]u8 = null;
        if (x.XGetWindowProperty(self.display, window, atom, 0, 1024, 0, wanted_type, &actual_type, &actual_format, &count, &bytes_after, &data) != 0) return null;
        const items = data orelse return null;
        if (count == 0) {
            _ = x.XFree(items);
            return null;
        }
        item_count.* = count;
        return items;
    }
};

fn containsIgnoreCase(haystack: []const u8, needle: []const u8) bool {
    if (needle.len > haystack.len) return false;
    for (0..haystack.len - needle.len + 1) |start| {
        if (std.ascii.eqlIgnoreCase(haystack[start..][0..needle.len], needle)) return true;
    }
    return false;
}

/// Windows vanish between a scan and a request; log it rather than letting Xlib exit.
fn onXError(_: ?*x.Display, event: *x.XErrorEvent) callconv(.c) c_int {
    std.debug.print("X error {d} on request {d}.{d} for 0x{x}\n", .{ event.error_code, event.request_code, event.minor_code, event.resourceid });
    return 0;
}

pub fn main(init: std.process.Init) !void {
    const display = x.XOpenDisplay(null) orelse {
        std.debug.print("Failed to open the X display: is DISPLAY set?\n", .{});
        return error.OpenDisplayFailed;
    };
    defer _ = x.XCloseDisplay(display);
    _ = x.XSetErrorHandler(onXError);

    var unused_error_base: c_int = 0;
    var composite_event_base: c_int = 0;
    if (x.XCompositeQueryExtension(display, &composite_event_base, &unused_error_base) == 0) return error.MissingComposite;
    var damage_event_base: c_int = 0;
    if (x.XDamageQueryExtension(display, &damage_event_base, &unused_error_base) == 0) return error.MissingDamage;

    const screen = x.XDefaultScreen(display);
    const root = x.XRootWindow(display, screen);
    var app: App = .{
        .io = init.io,
        .allocator = init.gpa,
        .display = display,
        .screen = screen,
        .root = root,
        .atoms = .init(display),
        .damage_event_base = damage_event_base,
        .hotkey_code = x.XKeysymToKeycode(display, x.XK_F12),
    };
    _ = x.XSelectInput(display, root, x.PropertyChangeMask);
    // Each lock-key combination is its own grab, so F12 works with Num Lock or Caps Lock on.
    for ([_]c_uint{ 0, x.LockMask, x.Mod2Mask, x.LockMask | x.Mod2Mask }) |modifiers| {
        _ = x.XGrabKey(display, app.hotkey_code, modifiers, root, 0, x.GrabModeAsync, x.GrabModeAsync);
    }
    std.debug.print("Watching for EVE clients; F12 cycles, a click on a thumbnail focuses its client, Ctrl+C quits\n", .{});
    app.rebuild();

    var event: x.XEvent = undefined;
    while (true) {
        _ = x.XNextEvent(display, &event);
        app.handle(&event);
    }
}
