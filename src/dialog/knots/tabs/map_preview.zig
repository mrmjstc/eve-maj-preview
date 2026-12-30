//! The map preview pinned above the Map Options and Map Colors tabs, lighting up what the row under the mouse changes; main thread only.
const std = @import("std");
const ui = @import("ui");
const config = @import("../../../config.zig");
const highlight = @import("../../../panels/map/highlight.zig");
const panel_look = @import("../../../panels/panel_look.zig");
const preview_mod = @import("../../../panels/map/preview.zig");
const geometry = @import("../../../util/geometry.zig");
const rgba = @import("../../../util/rgba.zig");
const style = @import("../style.zig");
const bind = @import("../bind.zig");
const panel_preview = @import("panel_preview.zig");
const window_mod = @import("../window.zig");
const log = @import("../../../log.zig");

const Focus = highlight.Focus;
const Image = ui.component.Image;
const Preview = preview_mod.Preview;
const Rect = ui.component.Rect;
const Size = geometry.Size;
const Window = window_mod.Window;
const slog = log.Scoped("dialog_knots");

const PINNED_KEY: ui.Key = .str("knots.map_preview.pinned");
/// Apart from PINNED_KEY, whose parts are the bench's.
const STAGE_KEY: ui.Key = .str("knots.map_preview.stage");
/// The map's default width, past which there'd be more room around the systems but nothing more to see.
const MAX_WIDTH: f32 = 760;
/// Its share of the window's height, so a short window keeps room for the settings under it.
const HEIGHT_SHARE: f32 = 0.3;
const MIN_HEIGHT: f32 = 210;
const MAX_HEIGHT: f32 = 300;
/// What a row lights stays lit this long after the mouse leaves it, so crossing the gap to the next row doesn't flash.
const HOLD_MS = 150;

/// Reset each time the window opens.
pub const State = struct {
    /// Owned; created when a map tab first shows.
    preview: ?*Preview = null,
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

/// The sample map at real size, above the tab's scrolling settings.
pub fn showPinned(window: *Window, context: *ui.Frame) !void {
    if (window.map_preview.has_failed) return;
    const strip = Rect{ .key = .src(@src()), .style = &style.pinned_previews };
    _ = try strip.open(context);
    const card = Rect{ .key = PINNED_KEY.indexed(1), .style = &style.bench_section };
    _ = try card.open(context);
    var bench: panel_preview.Bench = try .open(context, PINNED_KEY);
    try bench.openStage(context, 1, null);
    try stage(window, context, bench.available_width);
    try bench.endStage(context);
    try bench.close(context);
    try card.close(context);
    try strip.close(context);
}

/// Goes after a row's hint: lights `focus` while that row is under the mouse.
pub fn lightRow(window: *Window, focus: Focus) void {
    const state = &window.map_preview;
    if (window.widgets.wasRowLit() and !state.is_picking) state.pointed = focus;
}

/// lightRow for the row of colour `field`, which stays lit while its picker is open.
pub fn lightColorRow(window: *Window, context: *ui.Frame, ref: anytype, comptime field: []const u8, focus: Focus) void {
    if (!bind.isPickerOpen(context, ref, field)) return lightRow(window, focus);
    window.map_preview.pointed = focus;
    window.map_preview.is_picking = true;
}

/// Ends a map tab: what its rows lit shows from the next frame.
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

/// `available_width` is 0 until laid out, when only the stage's height is held.
fn stage(window: *Window, context: *ui.Frame, available_width: f32) !void {
    const scale = context.ui().content_scale;
    const window_height: f32 = @floatFromInt(context.input().logical_extent.height);
    const size: Size = .{
        .width = @intFromFloat(@round(@min(available_width, MAX_WIDTH) * scale)),
        .height = @intFromFloat(@round(std.math.clamp(window_height * HEIGHT_SHARE, MIN_HEIGHT, MAX_HEIGHT) * scale)),
    };
    // From whole real pixels, so each of the map's lands on one of the screen's.
    const stage_size = [2]f32{ @as(f32, @floatFromInt(size.width)) / scale, @as(f32, @floatFromInt(size.height)) / scale };
    const stage_style = try context.arena().create(ui.Style);
    stage_style.* = .{ .width = .fixed(stage_size[0]), .height = .fixed(stage_size[1]), .overflow = .hidden };
    const box = Rect{ .key = STAGE_KEY, .style = stage_style };
    _ = try box.open(context);
    if (size.width > 0) try map(window, context, size, stage_size);
    try box.close(context);
}

fn map(window: *Window, context: *ui.Frame, size: Size, stage_size: [2]f32) !void {
    const state = &window.map_preview;
    draw(window, size) catch |err| {
        slog.err("Failed to draw the map preview: {}", .{err});
        state.has_failed = true;
        context.requestRedraw();
        return;
    };
    if (state.preview) |preview| if (preview.isWaiting()) context.requestRedraw();

    const image_style = try context.arena().create(ui.Style);
    image_style.* = .{ .width = .fixed(stage_size[0]), .height = .fixed(stage_size[1]) };
    try context.e(Image{
        .key = STAGE_KEY.indexed(1),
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

/// Brings `pixels` up to date, where anything drawn from has changed.
fn draw(window: *Window, size: Size) !void {
    const state = &window.map_preview;
    // Shallow: only one of its switches changes, as the map hides Ansiblex gates while Eve Stars is off.
    var profile = window.session.profile().target.*;
    if (!window.session.global().get("evestars_enabled")) profile.map_panel.show_ansiblex = false;
    const preview = state.preview orelse blk: {
        const created: *Preview = try .create(window.allocator);
        state.preview = created;
        break :blk created;
    };
    const signature = signatureOf(&profile, state.focus, size);
    if (state.version > 0 and signature == state.signature and !preview.isWaiting()) return;
    const canvas = try preview.render(window.host.io, &profile, state.focus, size);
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

fn signatureOf(profile: *const config.Config, focus: ?Focus, size: Size) u64 {
    var hasher: std.hash.Wyhash = .init(0);
    panel_look.hashSettings(&hasher, profile.map_panel);
    panel_look.hashSettings(&hasher, profile.intel);
    panel_look.hashSettings(&hasher, profile.panel_theme);
    panel_look.hashSettings(&hasher, profile.accent_color);
    panel_look.hashSettings(&hasher, size);
    std.hash.autoHash(&hasher, focus);
    return hasher.final();
}
