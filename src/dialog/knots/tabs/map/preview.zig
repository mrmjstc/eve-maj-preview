//! A made-up map for a tab's scene, lighting up what the row under the mouse changes; main thread only.
const std = @import("std");
const ui = @import("ui");
const config_mod = @import("../../../../config.zig");
const highlight = @import("../../../../panels/map/highlight.zig");
const panel_look = @import("../../../../panels/panel_look.zig");
const preview_mod = @import("../../../../panels/map/preview.zig");
const geometry = @import("../../../../util/geometry.zig");
const rgba = @import("../../../../util/rgba.zig");
const bind = @import("../../bind.zig");
const session = @import("../../session.zig");
const preview_scene = @import("../preview_scene.zig");
const window_mod = @import("../../window.zig");
const log = @import("../../../../log.zig");

const ColorsRef = session.Ref(config_mod.MapColors);
const Focus = highlight.Focus;
const Image = ui.component.Image;
const Size = geometry.Size;
const Window = window_mod.Window;
const slog = log.Scoped("dialog_knots");

/// What a row lights stays lit this long after the mouse leaves it, so crossing the gap to the next row doesn't flash.
const HOLD_MS = 150;
/// Keys the map among what's in its scene.
const IMAGE_INDEX = 100;

/// What a tab shows of the map.
pub const Shown = struct {
    /// Borrowed for the draw.
    config: *const config_mod.Config,
    /// What the page's settings need on the map to show their effect, e.g. a route.
    staged: ?Focus = null,
    is_one_region: bool = false,
    /// Taken up at the right by what's drawn over the map, in the window's logical pixels.
    covered_width: f32 = 0,
    /// Under 1, the map is drawn for more room than the scene has and shrunk into it.
    scale: f32 = 1,
};

/// One per tab that shows a map; reset each time the window opens.
pub const State = struct {
    /// Owned; created when the tab first shows.
    preview: ?*preview_mod.Preview = null,
    /// The preview couldn't be drawn, so it's left out rather than tried and logged every frame.
    has_failed: bool = false,
    /// Straight RGBA, `size` pixels, with the game behind a see-through map; owned.
    pixels: []u8 = &.{},
    size: Size = .{ .width = 0, .height = 0 },
    /// Counts the redraws, for the image's upload.
    version: u64 = 0,
    /// signatureOf what `pixels` shows.
    signature: u64 = 0,
    /// What the preview lights.
    focus: ?Focus = null,
    /// What the rows drawn so far this frame light.
    pointed: ?Focus = null,
    /// `pointed` is the colour whose picker is open, which lights whatever row the mouse is over.
    is_picking: bool = false,
    /// When the mouse left the row that lit `focus`; null while it's on one.
    left_ms: ?i64 = null,

    pub fn deinit(self: *State, allocator: std.mem.Allocator) void {
        if (self.preview) |preview| preview.destroy();
        allocator.free(self.pixels);
    }

    /// Fills the scene.
    pub fn show(self: *State, window: *Window, context: *ui.Frame, scene: *const preview_scene.Scene, shown: Shown) !void {
        const scale = context.ui().content_scale / shown.scale;
        const view: preview_mod.View = .{
            .size = .{ .width = @intFromFloat(@round(scene.room[0] * scale)), .height = @intFromFloat(@round(scene.room[1] * scale)) },
            .staged = shown.staged,
            .focus = self.focus,
            .is_one_region = shown.is_one_region,
            .covered_width = @intFromFloat(@round(shown.covered_width * scale)),
        };
        if (self.has_failed or view.size.width <= 0 or view.size.height <= 0) return;
        self.draw(window, shown.config, view) catch |err| {
            slog.err("Failed to draw the map preview: {}", .{err});
            self.has_failed = true;
            context.requestRedraw();
            return;
        };
        if (self.preview) |preview| if (preview.isWaiting()) context.requestRedraw();

        const image_style = try context.arena().create(ui.Style);
        // From whole pixels, so at full scale each of the map's lands on one of the screen's.
        image_style.* = .{ .width = .fixed(@as(f32, @floatFromInt(view.size.width)) / scale), .height = .fixed(@as(f32, @floatFromInt(view.size.height)) / scale) };
        try context.e(Image{
            .key = scene.box.key.indexed(IMAGE_INDEX),
            .source = .{
                .pixels = .{
                    .data = self.pixels,
                    .width = @intCast(self.size.width),
                    .height = @intCast(self.size.height),
                    // As for the bundled images, plain rgba8 would be read as linear and wash out.
                    .format = .rgba8_srgb,
                    .upload_policy = .versioned,
                    .version = self.version,
                },
            },
            .style = image_style,
        });
    }

    /// Lights `focus` from the next frame, unless an open colour picker holds the light.
    pub fn point(self: *State, focus: Focus) void {
        if (!self.is_picking) self.pointed = focus;
    }

    /// Goes after a row: lights `focus` while that row is under the mouse.
    pub fn lightRow(self: *State, window: *Window, focus: Focus) void {
        if (window.widgets.wasRowLit()) self.point(focus);
    }

    /// lightRow for the row of colour `field`, which stays lit while its picker is open.
    pub fn lightColorRow(self: *State, window: *Window, context: *ui.Frame, ref: anytype, comptime field: []const u8, focus: Focus) void {
        self.lightRow(window, focus);
        self.lightPicker(context, ref, field, focus);
    }

    /// Lights `focus` while the picker of colour `field` is open, wherever the mouse is.
    pub fn lightPicker(self: *State, context: *ui.Frame, ref: anytype, comptime field: []const u8, focus: Focus) void {
        if (!bind.isPickerOpen(context, ref, field)) return;
        self.pointed = focus;
        self.is_picking = true;
    }

    /// A map colour's row, lighting what it draws; an empty `hint` leaves it out.
    pub fn colorRow(self: *State, window: *Window, context: *ui.Frame, ref: ColorsRef, comptime field: []const u8, label: []const u8, hint: []const u8) !void {
        if (hint.len > 0) window.widgets.describeRow(hint);
        try window.bind.rgb(context, ref, field, label);
        self.lightColorRow(window, context, ref, field, .{ .color = @field(highlight.Color, field) });
    }

    /// Ends the tab: what its rows lit shows from the next frame.
    pub fn settle(self: *State, context: *ui.Frame) void {
        defer {
            self.pointed = null;
            self.is_picking = false;
        }
        if (self.pointed) |pointed| {
            self.left_ms = null;
            if (std.meta.eql(self.focus, pointed)) return;
            self.focus = pointed;
            return context.requestRedraw();
        }
        if (self.focus == null) return;
        const now_ms = context.ui().input.now_ms;
        const left_ms = self.left_ms orelse now_ms;
        self.left_ms = left_ms;
        if (now_ms - left_ms >= HOLD_MS) {
            self.focus = null;
            self.left_ms = null;
        }
        context.requestRedraw();
    }

    /// Brings `pixels` up to date, where anything drawn from has changed.
    fn draw(self: *State, window: *Window, shown_config: *const config_mod.Config, view: preview_mod.View) !void {
        const preview = self.preview orelse blk: {
            const created: *preview_mod.Preview = try .create(window.allocator);
            self.preview = created;
            break :blk created;
        };
        const signature = signatureOf(shown_config, view);
        if (self.version > 0 and signature == self.signature and !preview.isWaiting()) return;
        const canvas = try preview.render(window.host.io, shown_config, view);
        const pixel_count = canvas.width * canvas.height;
        if (self.pixels.len != pixel_count * 4) self.pixels = try window.allocator.realloc(self.pixels, pixel_count * 4);
        const drawn = canvas.pixels[0..pixel_count];
        const backdrop = if (isSeeThrough(shown_config)) window.images.pixels(.layout_preview) else null;
        if (backdrop) |game| {
            // Blended here rather than by knots, whose linear blending would brighten the map's faint fills.
            rgba.cover(game, window.images.size(.layout_preview)[0], self.pixels, @intCast(canvas.width));
            rgba.blendPremultipliedArgb(drawn, shown_config.map_panel.opacity, self.pixels);
        } else {
            rgba.fromPremultipliedArgb(drawn, self.pixels);
        }
        self.size = view.size;
        self.signature = signature;
        self.version += 1;
    }
};

/// Whether the game shows behind the map.
fn isSeeThrough(shown_config: *const config_mod.Config) bool {
    return shown_config.map_panel.opacity < 255 or preview_mod.isMapOnly(shown_config);
}

fn signatureOf(shown_config: *const config_mod.Config, view: preview_mod.View) u64 {
    var hasher: std.hash.Wyhash = .init(0);
    panel_look.hashSettings(&hasher, shown_config.map_panel);
    panel_look.hashSettings(&hasher, shown_config.intel);
    panel_look.hashSettings(&hasher, shown_config.panel_theme);
    panel_look.hashSettings(&hasher, shown_config.accent_color);
    std.hash.autoHash(&hasher, view);
    return hasher.final();
}
