//! The Look page's preview: the thumbnail of the client you're in beside small ones in the other states; main thread only.
const std = @import("std");
const ui = @import("ui");
const config = @import("../../../../config.zig");
const color = @import("../../../../util/color.zig");
const style = @import("../../style.zig");
const widgets = @import("../../widgets.zig");
const chips = @import("chips.zig");
const picture = @import("picture.zig");
const sample_text = @import("sample_text.zig");
const preview_scene = @import("../preview_scene.zig");
const lang = @import("../../../../lang/lang.zig");
const window_mod = @import("../../window.zig");

const Rect = ui.component.Rect;
const Text = ui.component.Text;
const Window = window_mod.Window;

const SCENE_KEY: ui.Key = .str("knots.samples");
const EXAMPLE_KEY: ui.Key = .str("knots.samples.example");
const EXAMPLE_WIDTH: f32 = 120;
/// Narrower examples show too little, so they're left out.
const MIN_EXAMPLE_WIDTH: f32 = 80;
/// What the examples leave the main picture at the least.
const MIN_MAIN_WIDTH: f32 = 200;

/// A small thumbnail, in a state the main one isn't in.
const Example = enum {
    other,
    hovered,
    alert,

    /// English.
    fn caption(self: Example) []const u8 {
        return switch (self) {
            .other => "Another client",
            .hovered => "Under the mouse",
            .alert => "With an alert",
        };
    }

    fn characterName(self: Example) []const u8 {
        return switch (self) {
            .other => "Pilot Bravo",
            .hovered => "Pilot Delta",
            .alert => "Pilot Charlie",
        };
    }

    fn systemName(self: Example) []const u8 {
        return switch (self) {
            .other => chips.SAMPLE_SYSTEM,
            .hovered, .alert => "Tama",
        };
    }
};

/// The pictures' sizes in the room there is.
const Layout = struct {
    main: sample_text.Picture,
    /// Null where there's no room for them.
    example: ?sample_text.Picture,
};

pub fn show(window: *Window, context: *ui.Frame, scene: *const preview_scene.Scene) !void {
    const thumbnail = &window.session.profile().target.thumbnail;
    // Simple Mode has no game alerts.
    const examples: []const Example = if (window.session.global().get("simple_mode")) &.{ .other, .hovered } else std.enums.values(Example);
    const caption_height = try widgets.lineHeight(context, &style.preview_caption) + style.preview_captioned.gap.?;
    const layout = fit(picture.sizeOf(thumbnail.width, thumbnail.height), .{ scene.room[0] - 2 * scene.margin, scene.room[1] - 2 * scene.margin }, caption_height, examples.len);
    if (layout.main.size[0] < 1 or layout.main.size[1] < 1) return;

    var colors: sample_text.Colors = .{};
    const row = Rect{ .key = SCENE_KEY, .style = &style.preview_pictures };
    _ = try row.open(context);
    try mainPicture(window, context, layout.main, &colors);
    if (layout.example) |example_picture| {
        const column = Rect{ .key = SCENE_KEY.indexed(1), .style = &style.preview_examples };
        _ = try column.open(context);
        for (examples) |example| try examplePicture(window, context, example, example_picture, &colors);
        try column.close(context);
    }
    try row.close(context);
}

/// The examples in a column beside the main picture, which takes the rest; `caption_height` is under each.
fn fit(size: [2]f32, room: [2]f32, caption_height: f32, example_count: usize) Layout {
    const count: f32 = @floatFromInt(example_count);
    const example_room = (room[1] - style.preview_examples.gap.? * (count - 1)) / count - caption_height;
    const example_scale = @min(EXAMPLE_WIDTH / size[0], example_room / size[1]);
    const example_size = picture.scaledSize(size, example_scale);
    const beside = room[0] - example_size[0] - style.preview_pictures.gap.?;
    const has_examples = example_size[0] >= MIN_EXAMPLE_WIDTH and beside >= MIN_MAIN_WIDTH;
    const main_room = [2]f32{ if (has_examples) beside else room[0], room[1] - caption_height };
    const scale = @min(preview_scene.MAX_ENLARGEMENT, @min(main_room[0] / size[0], main_room[1] / size[1]));
    return .{
        .main = .{ .size = picture.scaledSize(size, scale), .scale = scale },
        .example = if (has_examples) .{ .size = example_size, .scale = example_scale } else null,
    };
}

fn mainPicture(window: *Window, context: *ui.Frame, main: sample_text.Picture, colors: *sample_text.Colors) !void {
    const arena = context.arena();
    const profile = window.session.profile().target;
    const thumbnail = &profile.thumbnail;
    const reads_logs = !window.session.global().get("simple_mode");
    const block = Rect{ .key = SCENE_KEY.indexed(2), .style = &style.preview_captioned };
    _ = try block.open(context);
    const border_color = colors.ofBorder(arena, profile, chips.SAMPLE_NAME);
    const stage = try picture.open(window, context, SCENE_KEY.indexed(3), main.size, picture.fillOf(thumbnail, border_color), thumbnail.thumbnail_opacity);
    inline for (comptime std.enums.values(chips.Part)) |part| {
        const look = sample_text.mainLook(window, arena, part, colors);
        const is_written = reads_logs or comptime chips.CHIPS.get(part).chatlog_notice == null;
        if (look.is_shown and is_written) try sample_text.show(window, context, SCENE_KEY.indexed(4).indexed(@backingInt(part)), part, look, main);
    }
    if (thumbnail.show_border_when_focused) try picture.border(context, SCENE_KEY.indexed(5), .{ .width = thumbnail.border_width, .style = thumbnail.border_style, .color = border_color, .opacity = picture.overlayOpacity(thumbnail) }, main.size, main.scale);
    try stage.close(context);

    const percent: u32 = @intFromFloat(@round(main.scale * 100));
    const caption = lang.text("The client you're in");
    try context.e(Text{
        .selectable = false,
        .key = SCENE_KEY.indexed(6),
        .content = if (percent == 100) caption else try arena.print("{s} \u{00B7} {d}%", .{ caption, percent }),
        .style = &style.preview_caption,
    });
    try block.close(context);
}

fn examplePicture(window: *Window, context: *ui.Frame, example: Example, small: sample_text.Picture, colors: *sample_text.Colors) !void {
    const arena = context.arena();
    const profile = window.session.profile().target;
    const thumbnail = &profile.thumbnail;
    const key = EXAMPLE_KEY.indexed(@backingInt(example));
    const block = Rect{ .key = key, .style = &style.preview_captioned };
    _ = try block.open(context);
    const stage = try picture.open(window, context, key.indexed(1), small.size, picture.fillOf(thumbnail, colors.ofBorder(arena, profile, example.characterName())), thumbnail.thumbnail_opacity);
    var name_look = chips.look(window, .character_name, thumbnail.thumbnail_opacity);
    if (name_look.is_shown) {
        name_look.color = colors.ofName(arena, thumbnail, name_look.color, example.characterName());
        try picture.text(context, key.indexed(2), name_look, example.characterName(), small.size, small.scale, picture.readableScale(name_look, small.scale));
    }
    var system_look = chips.look(window, .system_name, thumbnail.thumbnail_opacity);
    if (system_look.is_shown and !window.session.global().get("simple_mode")) {
        system_look.color = picture.systemColor(arena, profile, system_look.color, example.systemName(), &colors.systems);
        try picture.text(context, key.indexed(3), system_look, example.systemName(), small.size, small.scale, picture.readableScale(system_look, small.scale));
    }
    if (example == .alert) {
        var alert_look = chips.look(window, .alert, thumbnail.thumbnail_opacity);
        if (profile.notifications.alertFor(.warp_scrambled).text_color) |own_color| alert_look.color = color.withRgb(alert_look.color, own_color);
        // English, as the thumbnails write alerts in every language.
        if (alert_look.is_shown) try picture.text(context, key.indexed(4), alert_look, "Warp Scrambled", small.size, small.scale, picture.readableScale(alert_look, small.scale));
    }
    if (exampleBorder(profile, example)) |look| try picture.border(context, key.indexed(5), look, small.size, small.scale);
    try stage.close(context);
    try context.e(Text{ .selectable = false, .key = key.indexed(6), .content = lang.text(example.caption()), .style = &style.preview_caption });
    try block.close(context);
}

/// Null for none.
fn exampleBorder(profile: *const config.Config, example: Example) ?picture.Border {
    const thumbnail = &profile.thumbnail;
    return switch (example) {
        .other => picture.inactiveBorder(thumbnail),
        .hovered => picture.hoveredBorder(thumbnail),
        .alert => if (profile.notifications.enabled) picture.alertBorder(profile, profile.notifications.alertFor(.warp_scrambled).border_color) else picture.inactiveBorder(thumbnail),
    };
}
