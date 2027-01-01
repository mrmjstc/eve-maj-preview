//! The Thumbnails tab's Size part: the thumbnails' shape and size, and the characters' and spaces' say in it; main thread only.
const ui = @import("ui");
const config = @import("../../../../config.zig");
const session = @import("../../session.zig");
const style = @import("../../style.zig");
const widgets = @import("../../widgets.zig");
const lang = @import("../../../../lang/lang.zig");
const window_mod = @import("../../window.zig");
const log = @import("../../../../log.zig");

const ThumbnailRef = session.Ref(config.Thumbnail);
const Window = window_mod.Window;
const slog = log.Scoped("dialog_knots");

/// The boxes can go up to the setting's own maximum.
const MAX_SIZE_SLIDER = 1280;
/// The first matches a running client; the last is whatever the size boxes say.
const RATIOS = [_]Ratio{
    .{ .label = "Match EVE", .ratio = null },
    .{ .label = "16:9", .ratio = 16.0 / 9.0 },
    .{ .label = "16:10", .ratio = 16.0 / 10.0 },
    .{ .label = "21:9", .ratio = 43.0 / 18.0 },
    .{ .label = "4:3", .ratio = 4.0 / 3.0 },
    .{ .label = "Custom", .ratio = null },
};
const MATCH_CLIENT_INDEX = 0;
const CUSTOM_INDEX = RATIOS.len - 1;

const Ratio = struct { label: []const u8, ratio: ?f32 };

const SliderShape = struct { width: i32, height: i32, ratio: f32 };

/// Kept from one opening of the window to the next.
pub const Kept = struct {
    /// The exact ratio the size slider last applied, reused while the size is still what it set, so rounding can't drift the shape.
    slider_shape: ?SliderShape = null,
};

pub fn show(window: *Window, context: *ui.Frame, thumbnail: ThumbnailRef) !void {
    try aspectRatio(window, context, thumbnail);

    window.widgets.describeRow("The slider keeps the shape; type in the boxes for any size.");
    const row = try window.widgets.openStackedBinding(context, .str("knots.thumbnails.size"), "Thumbnail Size");
    var width: f32 = @floatFromInt(thumbnail.get("width"));
    const ratio = sliderRatio(window, thumbnail);
    // Stops where either side hits its bound, or saving clamps that side alone and breaks the ratio.
    const min_width = @max(@as(f32, config.Thumbnail.width_range[0]), @as(f32, config.Thumbnail.height_range[0]) * ratio);
    const max_width = @max(min_width, @min(@as(f32, MAX_SIZE_SLIDER), @as(f32, config.Thumbnail.height_range[1]) * ratio));
    if (try window.widgets.sizedSlider(context, .str("knots.thumbnails.size.slider"), &width, .{ .min = min_width, .max = max_width }, &style.slider_box_filling)) {
        const new_width: i32 = @intFromFloat(@round(width));
        const new_height: i32 = @intFromFloat(@round(width / ratio));
        thumbnail.setFields(.{ .width = new_width, .height = new_height });
        // Read back, since validation may have clamped either side.
        window.kept.thumbnail_size.slider_shape = .{ .width = thumbnail.get("width"), .height = thumbnail.get("height"), .ratio = ratio };
    }
    try window.bind.sizeBoxes(context, thumbnail, "width", "height");
    try row.close(context);
    if (!window.session.global().get("simple_mode")) try window.widgets.cardNote(context, .str("knots.thumbnails.size.note"), "Characters can have their own size, and Thumbnail Spaces can shrink or grow thumbnails to fit.", .toPage(.placement));
}

/// Picking a ratio keeps the width and fits the height to it; Custom leaves the size as typed.
fn aspectRatio(window: *Window, context: *ui.Frame, thumbnail: ThumbnailRef) !void {
    const labels = try context.arena().alloc([]const u8, RATIOS.len);
    for (RATIOS, labels) |ratio, *label| label.* = lang.text(ratio.label);
    window.widgets.describeRow("Match EVE copies the shape of an open client.");
    const row = try window.widgets.openBinding(context, .str("knots.thumbnails.ratio"), "Aspect Ratio");
    const picked = try window.bind.optionBox(context, .str("knots.thumbnails.ratio.options"), labels, currentRatio(thumbnail.get("width"), thumbnail.get("height")), try widgets.rowSelect(context, labels));
    try row.close(context);

    const index = picked orelse return;
    const width: f32 = @floatFromInt(thumbnail.get("width"));
    const ratio: f32 = if (index == MATCH_CLIENT_INDEX) clientRatio(window) orelse {
        window.status.show(.info, "No EVE client is open to match; open one and pick this again", .{});
        return;
    } else RATIOS[index].ratio orelse return;
    thumbnail.set("height", @intFromFloat(@round(width / ratio)));
}

/// The ratio last picked on the slider while the size still matches it, else the size's own ratio.
fn sliderRatio(window: *Window, thumbnail: ThumbnailRef) f32 {
    const width = thumbnail.get("width");
    const height = thumbnail.get("height");
    if (window.kept.thumbnail_size.slider_shape) |shape| {
        if (shape.width == width and shape.height == height) return shape.ratio;
    }
    return @as(f32, @floatFromInt(width)) / @as(f32, @floatFromInt(@max(height, 1)));
}

/// The preset the size already has, give or take rounding; Custom when none fits.
fn currentRatio(width: i32, height: i32) usize {
    for (RATIOS, 0..) |preset, index| {
        const ratio = preset.ratio orelse continue;
        const fitted: i32 = @intFromFloat(@round(@as(f32, @floatFromInt(width)) / ratio));
        if (@abs(fitted - height) <= 1) return index;
    }
    return CUSTOM_INDEX;
}

/// The first open, non-minimized client's game-area ratio.
fn clientRatio(window: *Window) ?f32 {
    const scout = window.session.appContext().scout;
    for (scout.eveWindows()) |client| {
        // A minimized window's client area reads as 0x0.
        if (!client.is_eve_client or client.window.isMinimized()) continue;
        const size = client.window.clientSize() orelse {
            slog.debug("Failed to read a client's size to match its shape", .{});
            continue;
        };
        if (size.width > 0 and size.height > 0) return @as(f32, @floatFromInt(size.width)) / @as(f32, @floatFromInt(size.height));
    }
    return null;
}
