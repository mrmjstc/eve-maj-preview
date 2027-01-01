//! The Map tab's scene: a made-up map with the profile's settings, lighting up what the row under the mouse changes; main thread only.
const std = @import("std");
const ui = @import("ui");
const config = @import("../../../../config.zig");
const highlight = @import("../../../../panels/map/highlight.zig");
const panel_look = @import("../../../../panels/panel_look.zig");
const preview_mod = @import("../../../../panels/map/preview.zig");
const geometry = @import("../../../../util/geometry.zig");
const rgba = @import("../../../../util/rgba.zig");
const bind = @import("../../bind.zig");
const preview_bench = @import("../preview_bench.zig");
const window_mod = @import("../../window.zig");
const log = @import("../../../../log.zig");

const Focus = highlight.Focus;
const Image = ui.component.Image;
const Size = geometry.Size;
const Window = window_mod.Window;
const slog = log.Scoped("dialog_knots");

/// What a row lights stays lit this long after the mouse leaves it, so crossing the gap to the next row doesn't flash.
const HOLD_MS = 150;

/// Reset each time the window opens.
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
};

/// Fills the scene; `staged` is what the picked part needs to have something to show, e.g. a route.
pub fn show(window: *Window, context: *ui.Frame, bench: *const preview_bench.Bench, staged: ?Focus) !void {
    const state = &window.map_preview;
    const scale = context.ui().content_scale;
    const size: Size = .{ .width = @intFromFloat(@round(bench.room[0] * scale)), .height = @intFromFloat(@round(bench.room[1] * scale)) };
    if (state.has_failed or size.width <= 0 or size.height <= 0) return;
    draw(window, staged, size) catch |err| {
        slog.err("Failed to draw the map preview: {}", .{err});
        state.has_failed = true;
        context.requestRedraw();
        return;
    };
    if (state.preview) |preview| if (preview.isWaiting()) context.requestRedraw();

    const image_style = try context.arena().create(ui.Style);
    // From whole real pixels, so each of the map's lands on one of the screen's.
    image_style.* = .{ .width = .fixed(@as(f32, @floatFromInt(size.width)) / scale), .height = .fixed(@as(f32, @floatFromInt(size.height)) / scale) };
    try context.e(Image{
        .key = .src(@src()),
        .source = .{
            .pixels = .{
                .data = state.pixels,
                .width = @intCast(state.size.width),
                .height = @intCast(state.size.height),
                // As for the bundled images, plain rgba8 would be read as linear and wash out.
                .format = .rgba8_srgb,
                .upload_policy = .versioned,
                .version = state.version,
            },
        },
        .style = image_style,
    });
}

/// Lights `focus` from the next frame, unless an open colour picker holds the light.
pub fn point(window: *Window, focus: Focus) void {
    const state = &window.map_preview;
    if (!state.is_picking) state.pointed = focus;
}

/// Goes after a row: lights `focus` while that row is under the mouse.
pub fn lightRow(window: *Window, focus: Focus) void {
    if (window.widgets.wasRowLit()) point(window, focus);
}

/// lightRow for the row of colour `field`, which stays lit while its picker is open.
pub fn lightColorRow(window: *Window, context: *ui.Frame, ref: anytype, comptime field: []const u8, focus: Focus) void {
    lightRow(window, focus);
    lightPicker(window, context, ref, field, focus);
}

/// Lights `focus` while the picker of colour `field` is open, wherever the mouse is.
pub fn lightPicker(window: *Window, context: *ui.Frame, ref: anytype, comptime field: []const u8, focus: Focus) void {
    if (!bind.isPickerOpen(context, ref, field)) return;
    window.map_preview.pointed = focus;
    window.map_preview.is_picking = true;
}

/// Ends the tab: what its rows lit shows from the next frame.
pub fn settle(window: *Window, context: *ui.Frame) void {
    const state = &window.map_preview;
    defer {
        state.pointed = null;
        state.is_picking = false;
    }
    if (state.pointed) |pointed| {
        state.left_ms = null;
        if (std.meta.eql(state.focus, pointed)) return;
        state.focus = pointed;
        return context.requestRedraw();
    }
    if (state.focus == null) return;
    const now_ms = context.ui().input.now_ms;
    const left_ms = state.left_ms orelse now_ms;
    state.left_ms = left_ms;
    if (now_ms - left_ms >= HOLD_MS) {
        state.focus = null;
        state.left_ms = null;
    }
    context.requestRedraw();
}

/// Brings `pixels` up to date, where anything drawn from has changed.
fn draw(window: *Window, staged: ?Focus, size: Size) !void {
    const state = &window.map_preview;
    // Shallow: only one of its switches changes, as the map hides Ansiblex gates while Eve Stars is off.
    var profile = window.session.profile().target.*;
    if (!window.session.global().get("evestars_enabled")) profile.map_panel.show_ansiblex = false;
    const preview = state.preview orelse blk: {
        const created: *preview_mod.Preview = try .create(window.allocator);
        state.preview = created;
        break :blk created;
    };
    const signature = signatureOf(&profile, staged, state.focus, size);
    if (state.version > 0 and signature == state.signature and !preview.isWaiting()) return;
    const canvas = try preview.render(window.host.io, &profile, staged, state.focus, size);
    const pixel_count = canvas.width * canvas.height;
    if (state.pixels.len != pixel_count * 4) state.pixels = try window.allocator.realloc(state.pixels, pixel_count * 4);
    const drawn = canvas.pixels[0..pixel_count];
    const backdrop = if (isSeeThrough(&profile)) window.images.pixels(.layout_preview) else null;
    if (backdrop) |game| {
        // Blended here rather than by knots, whose linear blending would brighten the map's faint fills.
        rgba.cover(game, window.images.size(.layout_preview)[0], state.pixels, @intCast(canvas.width));
        rgba.blendPremultipliedArgb(drawn, profile.map_panel.opacity, state.pixels);
    } else {
        rgba.fromPremultipliedArgb(drawn, state.pixels);
    }
    state.size = size;
    state.signature = signature;
    state.version += 1;
}

/// Whether the game shows behind the map.
fn isSeeThrough(profile: *const config.Config) bool {
    return profile.map_panel.opacity < 255 or preview_mod.isMapOnly(profile);
}

fn signatureOf(profile: *const config.Config, staged: ?Focus, focus: ?Focus, size: Size) u64 {
    var hasher: std.hash.Wyhash = .init(0);
    panel_look.hashSettings(&hasher, profile.map_panel);
    panel_look.hashSettings(&hasher, profile.intel);
    panel_look.hashSettings(&hasher, profile.panel_theme);
    panel_look.hashSettings(&hasher, profile.accent_color);
    panel_look.hashSettings(&hasher, size);
    std.hash.autoHash(&hasher, staged);
    std.hash.autoHash(&hasher, focus);
    return hasher.final();
}
