//! A thumbnail drawn in miniature for the previews: the game or blank fill behind it, its border and its texts' look; main thread only.
const std = @import("std");
const ui = @import("ui");
const config = @import("../../../../config.zig");
const types = @import("../../../../config/types.zig");
const draw = @import("../../../../thumbnail/draw.zig");
const color_mod = @import("../../../../util/color.zig");
const pixel_buffer = @import("../../../../util/pixel_buffer.zig");
const style_mod = @import("../../style.zig");
const widgets = @import("../../widgets.zig");
const color_convert = @import("../../color_convert.zig");
const chips = @import("chips.zig");
const window_mod = @import("../../window.zig");

const Rect = ui.component.Rect;
const Text = ui.component.Text;
const Image = ui.component.Image;
const Window = window_mod.Window;
const Corners = pixel_buffer.Corners;

const CLIENT_BACKGROUND = 0xFF2A3240;
/// A text in a small picture is drawn at least this tall, to stay readable.
const MIN_TEXT_SIZE: f32 = 10;

/// What the thumbnail shows of its client.
pub const Fill = union(enum) {
    live,
    /// Drawn opaque, since the real fill ignores alpha.
    blank: u32,
};

/// What's drawn over a thumbnail whose character is excluded or checked.
pub const Mark = union(enum) {
    exclusion: types.ExclusionOverlayStyle,
    check: types.CheckMarkOverlayStyle,
};

/// The start of a text drawn in its own colour, e.g. the system an intel alert names.
pub const Lead = struct {
    /// In bytes; 0 for none.
    length: usize = 0,
    color: u32,
};

pub const Border = struct {
    width: u8,
    style: types.BorderStyle,
    color: u32,
    opacity: f32 = 1,
};

/// A thumbnail of the profile's own size and fill, shrunk to fit a picture.
pub const Sample = struct {
    /// The caller draws in it and closes it.
    box: Rect,
    size: [2]f32,
    scale: f32,
};

/// At least a pixel each way, as the previews divide by it.
pub fn sizeOf(width: i32, height: i32) [2]f32 {
    return .{ @floatFromInt(@max(1, width)), @floatFromInt(@max(1, height)) };
}

/// In whole pixels.
pub fn scaledSize(size: [2]f32, scale: f32) [2]f32 {
    return .{ @round(size[0] * scale), @round(size[1] * scale) };
}

/// How much a thumbnail of `size` is shrunk to fit `room`; one that fits isn't enlarged.
pub fn scaleToFit(size: [2]f32, room: [2]f32) f32 {
    return @min(1, @min(room[0] / size[0], room[1] / size[1]));
}

/// What the profile's thumbnails show of their clients; `border_color` is what a blank one may take its fill from.
pub fn fillOf(thumbnail: *const config.Thumbnail, border_color: u32) Fill {
    return if (thumbnail.show_live_preview) .live else .{ .blank = thumbnail.blankFill(border_color) };
}

/// The border and marks fade with the texts, as one layer over the picture.
pub fn overlayOpacity(thumbnail: *const config.Thumbnail) f32 {
    return if (thumbnail.apply_opacity_to_overlay_texts) @as(f32, @floatFromInt(thumbnail.thumbnail_opacity)) / 255.0 else 1;
}

/// Around a thumbnail that isn't the focused client's; null for none.
pub fn inactiveBorder(thumbnail: *const config.Thumbnail) ?Border {
    if (!thumbnail.show_border_when_inactive) return null;
    return .{
        .width = thumbnail.inactive_border_width,
        .style = thumbnail.inactive_border_style,
        .color = thumbnail.inactive_border_color,
        .opacity = overlayOpacity(thumbnail),
    };
}

/// Around a thumbnail with an alert that shows a border; `own_color` is the alert's, null for what it inherits.
pub fn alertBorder(profile: *const config.Config, own_color: ?u32) Border {
    const thumbnail = &profile.thumbnail;
    const overrides = thumbnail.stateVisual(.alert);
    return .{
        .width = overrides.border_width orelse thumbnail.border_width,
        .style = overrides.border_style orelse thumbnail.border_style,
        .color = own_color orelse inheritedAlertColor(profile),
        .opacity = overlayOpacity(thumbnail),
    };
}

/// The border colour of an alert without one of its own.
pub fn inheritedAlertColor(profile: *const config.Config) u32 {
    return profile.thumbnail.stateVisual(.alert).border_color orelse profile.focusedBorderColor();
}

/// Around the thumbnail under the mouse; null for none.
pub fn hoveredBorder(thumbnail: *const config.Thumbnail) ?Border {
    if (!thumbnail.show_border_when_hovered) return inactiveBorder(thumbnail);
    return .{
        .width = thumbnail.hover_border_width,
        .style = thumbnail.hover_border_style,
        .color = thumbnail.hover_border_color,
        .opacity = overlayOpacity(thumbnail),
    };
}

/// System Colors first, as on the thumbnails; keeps `color`'s alpha.
/// `unique_colors`: picks a colour for a system without one, where the profile has each get its own.
pub fn systemColor(arena: std.mem.Allocator, profile: *const config.Config, color: u32, name: []const u8, unique_colors: *color_mod.AutoColors) u32 {
    const own = profile.findSystemColor(name) orelse if (profile.thumbnail.system_name_text.uses_unique_colors) unique_colors.colorFor(arena, name, &.{}) else return color;
    return color_mod.withRgb(color, own);
}

/// A text's scale in a picture at `scale`, kept large enough to read.
pub fn readableScale(look: chips.Look, scale: f32) f32 {
    return @max(scale, MIN_TEXT_SIZE / @as(f32, @floatFromInt(@max(look.font_size, 1))));
}

pub fn openSample(window: *Window, context: *ui.Frame, key: ui.Key, room: [2]f32) !Sample {
    const profile = window.session.profile().target;
    const thumbnail = &profile.thumbnail;
    const real_size = sizeOf(thumbnail.width, thumbnail.height);
    const scale = scaleToFit(real_size, room);
    const size = scaledSize(real_size, scale);
    const box = try open(window, context, key, size, fillOf(thumbnail, profile.focusedBorderColor()), thumbnail.thumbnail_opacity);
    return .{ .box = box, .size = size, .scale = scale };
}

/// The character's name, if the profile's thumbnails show it.
pub fn nameText(window: *Window, context: *ui.Frame, key: ui.Key, name: []const u8, stage_size: [2]f32, scale: f32) !void {
    const look = chips.look(window, .character_name, window.session.profile().target.thumbnail.thumbnail_opacity);
    if (look.is_shown) try text(context, key, look, name, stage_size, scale, readableScale(look, scale));
}

/// The thumbnail's own box at `stage_size`, filled; the caller draws the texts and border over it and closes it.
pub fn open(window: *Window, context: *ui.Frame, key: ui.Key, stage_size: [2]f32, fill: Fill, opacity: u8) !Rect {
    const opacity_fraction = @as(f32, @floatFromInt(opacity)) / 255.0;
    const background = switch (fill) {
        .live => CLIENT_BACKGROUND,
        .blank => |argb| argb | 0xFF000000,
    };
    const stage_style = try context.arena().create(ui.Style);
    stage_style.* = .{
        .width = .fixed(stage_size[0]),
        .height = .fixed(stage_size[1]),
        .background = .{ .color = scaleAlpha(background, opacity_fraction) },
        .overflow = .hidden,
    };
    const stage = Rect{ .key = key, .style = stage_style };
    _ = try stage.open(context);
    if (fill == .live) try backdrop(window, context, key.indexed(1), stage_size, opacity_fraction);
    return stage;
}

/// The game, covering a stage of `stage_size`, centred and cropped by it.
pub fn backdrop(window: *Window, context: *ui.Frame, key: ui.Key, stage_size: [2]f32, opacity: f32) !void {
    const image_style = try context.arena().create(ui.Style);
    const image_size = [2]f32{ @floatFromInt(window.images.size(.layout_preview)[0]), @floatFromInt(window.images.size(.layout_preview)[1]) };
    const cover = @max(stage_size[0] / image_size[0], stage_size[1] / image_size[1]);
    const size = [2]f32{ image_size[0] * cover, image_size[1] * cover };
    image_style.* = .{
        .position = .absolute,
        .offset = .{ (stage_size[0] - size[0]) / 2, (stage_size[1] - size[1]) / 2 },
        .width = .fixed(size[0]),
        .height = .fixed(size[1]),
        .opacity = opacity,
    };
    if (window.images.image(.layout_preview, key, image_style)) |image| try context.e(image);
}

/// Drawn by the thumbnails' own border code over the whole stage, its width scaled with it.
pub fn border(context: *ui.Frame, key: ui.Key, look: Border, stage_size: [2]f32, scale: f32) !void {
    const canvas = try clearCanvas(context, stage_size, 1);
    const border_width: usize = @intFromFloat(@max(1, @round(@as(f32, @floatFromInt(look.width)) * scale)));
    draw.drawBorder(canvas, border_width, look.color, look.style);
    const source = [_]u32{ @intCast(canvas.width), @intCast(canvas.height), @intCast(border_width), look.color, @backingInt(look.style) };
    try showCanvas(context, key, canvas, &source, stage_size, .{ .position = .absolute, .opacity = look.opacity });
}

/// Drawn by the thumbnails' own mark code at `size`.
/// `argb`: its alpha is how solid the mark is.
/// `place`: where the mark goes; its size is filled in.
pub fn mark(context: *ui.Frame, key: ui.Key, look: Mark, argb: u32, size: [2]f32, place: ui.Style) !void {
    const canvas = try clearCanvas(context, size, context.ui().content_scale);
    // Drawn solid and faded as a picture, since knots takes an image's colours unmultiplied.
    const solid = argb | 0xFF000000;
    const style_index: u32 = switch (look) {
        .exclusion => |mark_style| blk: {
            draw.drawExclusionOverlay(canvas, solid, mark_style);
            break :blk @backingInt(mark_style);
        },
        .check => |mark_style| blk: {
            draw.drawCheckMarkOverlay(canvas, solid, mark_style);
            break :blk @backingInt(mark_style);
        },
    };
    const source = [_]u32{ @intCast(canvas.width), @intCast(canvas.height), @backingInt(std.meta.activeTag(look)), solid, style_index };
    const opacity = (place.opacity orelse 1) * @as(f32, @floatFromInt(argb >> 24)) / 255.0;
    try showCanvas(context, key, canvas, &source, size, place.with(.{ .opacity = opacity }));
}

/// One of the thumbnail's texts, where and as `look` has it; `text_scale` can be more than `scale`, to stay readable in a small picture.
pub fn text(context: *ui.Frame, key: ui.Key, look: chips.Look, content: []const u8, stage_size: [2]f32, scale: f32, text_scale: f32) !void {
    return ledText(context, key, look, .{ .color = look.color }, content, stage_size, scale, text_scale);
}

/// `text`, with its first `lead.length` bytes in a colour of their own.
pub fn ledText(context: *ui.Frame, key: ui.Key, look: chips.Look, lead: Lead, content: []const u8, stage_size: [2]f32, scale: f32, text_scale: f32) !void {
    const arena = context.arena();
    const text_style = try textStyle(arena, look, text_scale, color_convert.fromArgb(look.color));
    const padding = textPadding(text_scale);
    var widest: f32 = 0;
    var line_count: f32 = 0;
    var lines = std.mem.splitScalar(u8, content, '\n');
    while (lines.next()) |line| : (line_count += 1) widest = @max(widest, try widgets.textWidth(context, line, text_style));
    const size = [2]f32{
        widest + 2 * padding[0],
        line_count * try widgets.lineHeight(context, text_style) + 2 * padding[1],
    };
    const position = textPosition(look, size, stage_size, scale);
    const box_style = try arena.create(ui.Style);
    box_style.* = .{
        .position = .absolute,
        .offset = position,
        .direction = .row,
        .padding = .xy(padding[0], padding[1]),
        .radius = textRadius(look, position, size, stage_size, scale),
        .background = .{ .color = color_convert.fromArgb(look.background_color) },
    };
    const box = Rect{ .key = key, .style = box_style };
    _ = try box.open(context);
    if (lead.length > 0) try context.e(Text{ .selectable = false, .key = key.indexed(2), .content = content[0..lead.length], .style = try textStyle(arena, look, text_scale, color_convert.fromArgb(lead.color)) });
    try context.e(Text{ .selectable = false, .key = key.indexed(1), .content = content[lead.length..], .style = text_style });
    try box.close(context);
}

pub fn textStyle(arena: std.mem.Allocator, look: chips.Look, scale: f32, color: ui.Color) !*const ui.Style {
    const text_style = try arena.create(ui.Style);
    text_style.* = .{
        .font = switch (look.font_weight) {
            .regular, .italic => style_mod.FONT_REGULAR,
            .bold, .bold_italic => style_mod.FONT_SEMIBOLD,
        },
        .font_size = .{ .px = @as(f32, @floatFromInt(look.font_size)) * scale },
        .foreground = .{ .color = color },
    };
    return text_style;
}

/// Between a text and its background's edges, x then y.
pub fn textPadding(scale: f32) [2]f32 {
    return .{ draw.TEXT_PADDING_X * scale, draw.TEXT_PADDING_Y * scale };
}

/// Where the settings put a text's background, by the thumbnails' own rule with the offsets scaled.
pub fn textPosition(look: chips.Look, size: [2]f32, stage_size: [2]f32, scale: f32) [2]f32 {
    const offset = [2]f32{ @as(f32, @floatFromInt(look.offset_x)) * scale, @as(f32, @floatFromInt(look.offset_y)) * scale };
    return draw.placedOrigin(f32, look.position, size, stage_size, offset);
}

/// A background's corners, square where they meet the thumbnail's edge, as draw.fillTextBackground rounds them.
pub fn textRadius(look: chips.Look, position: [2]f32, size: [2]f32, stage_size: [2]f32, scale: f32) ui.Radius.Input {
    const radius = @min(@as(f32, @floatFromInt(look.background_corner_radius)) * scale, @min(size[0], size[1]) / 2);
    const free: Corners = draw.freeCorners(f32, position, size, stage_size);
    var values: [4]f32 = @splat(0);
    // In knots' order, clockwise from the top left.
    for ([_]pixel_buffer.Corner{ .top_left, .top_right, .bottom_right, .bottom_left }, &values) |corner, *value| {
        if (free.contains(corner)) value.* = radius;
    }
    return .{ .radius = .{ .value = values } };
}

fn scaleAlpha(argb: u32, alpha: f32) ui.Color {
    const base = @as(f32, @floatFromInt(argb >> 24)) / 255.0;
    return color_convert.fromArgb(color_mod.withAlpha(argb, @intFromFloat(@round(base * alpha * 255.0))));
}

/// See-through, with `scale` of its pixels to one of `size`; lives in the frame's arena.
fn clearCanvas(context: *ui.Frame, size: [2]f32, scale: f32) !pixel_buffer.Canvas {
    const width: usize = @intFromFloat(@max(1, @round(size[0] * scale)));
    const height: usize = @intFromFloat(@max(1, @round(size[1] * scale)));
    const pixels = try context.arena().alloc(u32, width * height);
    @memset(pixels, 0);
    return .{ .pixels = pixels, .width = width, .height = height };
}

/// `source`: everything `canvas` was drawn from, so an unchanged picture isn't uploaded again.
fn showCanvas(context: *ui.Frame, key: ui.Key, canvas: pixel_buffer.Canvas, source: []const u32, size: [2]f32, place: ui.Style) !void {
    const image_style = try context.arena().create(ui.Style);
    image_style.* = place.with(.{ .width = .fixed(size[0]), .height = .fixed(size[1]) });
    try context.e(Image{
        .key = key,
        .source = .{
            .pixels = .{
                .data = std.mem.sliceAsBytes(canvas.pixels),
                .width = @intCast(canvas.width),
                .height = @intCast(canvas.height),
                // 0xAARRGGBB words sit in memory as B, G, R, A.
                .format = .bgra8_srgb,
                .upload_policy = .versioned,
                .version = std.hash.Wyhash.hash(0, std.mem.sliceAsBytes(source)),
            },
        },
        .style = image_style,
    });
}
