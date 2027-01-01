//! A thumbnail drawn in miniature for the previews: the game or blank fill behind it, its border and its texts' look; main thread only.
const std = @import("std");
const ui = @import("ui");
const types = @import("../../../../config/types.zig");
const draw = @import("../../../../thumbnail/draw.zig");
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

/// What the thumbnail shows of its client.
pub const Fill = union(enum) {
    live,
    /// Drawn opaque, since the real fill ignores alpha.
    blank: u32,
};

pub const Border = struct {
    width: u8,
    style: types.BorderStyle,
    color: u32,
    opacity: f32 = 1,
};

/// How much a thumbnail of `size` is shrunk to fit `room`; one that fits isn't enlarged.
pub fn scaleToFit(size: [2]f32, room: [2]f32) f32 {
    return @min(1, @min(room[0] / size[0], room[1] / size[1]));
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
    const width: usize = @intFromFloat(@max(1, @round(stage_size[0])));
    const height: usize = @intFromFloat(@max(1, @round(stage_size[1])));
    const pixels = try context.arena().alloc(u32, width * height);
    @memset(pixels, 0);
    const border_width: usize = @intFromFloat(@max(1, @round(@as(f32, @floatFromInt(look.width)) * scale)));
    draw.drawBorder(.{ .pixels = pixels, .width = width, .height = height }, border_width, look.color, look.style);

    const source = extern struct { width: u32, height: u32, border_width: u32, color: u32, style: u32 }{
        .width = @intCast(width),
        .height = @intCast(height),
        .border_width = @intCast(border_width),
        .color = look.color,
        .style = @backingInt(look.style),
    };
    const image_style = try context.arena().create(ui.Style);
    image_style.* = .{
        .position = .absolute,
        .width = .fixed(stage_size[0]),
        .height = .fixed(stage_size[1]),
        .opacity = look.opacity,
    };
    try context.e(Image{
        .key = key,
        .source = .{
            .pixels = .{
                .data = std.mem.sliceAsBytes(pixels),
                .width = source.width,
                .height = source.height,
                // 0xAARRGGBB words sit in memory as B, G, R, A.
                .format = .bgra8_srgb,
                .upload_policy = .versioned,
                .version = std.hash.Wyhash.hash(0, std.mem.asBytes(&source)),
            },
        },
        .style = image_style,
    });
}

/// One of the thumbnail's texts, where and as `look` has it; `text_scale` can be more than `scale`, to stay readable in a small picture.
pub fn text(context: *ui.Frame, key: ui.Key, look: chips.Look, content: []const u8, stage_size: [2]f32, scale: f32, text_scale: f32) !void {
    const arena = context.arena();
    const text_style = try textStyle(arena, look, text_scale, color_convert.fromArgb(look.color));
    const padding = textPadding(text_scale);
    const size = [2]f32{
        try widgets.textWidth(context, content, text_style) + 2 * padding[0],
        try widgets.lineHeight(context, text_style) + 2 * padding[1],
    };
    const position = textPosition(look, size, stage_size, scale);
    const box_style = try arena.create(ui.Style);
    box_style.* = .{
        .position = .absolute,
        .offset = position,
        .padding = .xy(padding[0], padding[1]),
        .radius = textRadius(look, position, size, stage_size, scale),
        .background = .{ .color = color_convert.fromArgb(look.background_color) },
    };
    const box = Rect{ .key = key, .style = box_style };
    _ = try box.open(context);
    try context.e(Text{ .selectable = false, .key = key.indexed(1), .content = content, .style = text_style });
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
    const combined: u32 = @intFromFloat(@round(base * alpha * 255.0));
    return color_convert.fromArgb((argb & 0x00FFFFFF) | (combined << 24));
}
