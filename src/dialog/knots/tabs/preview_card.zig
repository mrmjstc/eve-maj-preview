//! The Preview card at the top of a tab's page: what the settings change, drawn live; main thread only.
const ui = @import("ui");
const style = @import("../style.zig");
const widgets = @import("../widgets.zig");
const panel_settings = @import("panel_settings.zig");
const preview_scene = @import("preview_scene.zig");
const window_mod = @import("../window.zig");

const Rect = ui.component.Rect;
const Scene = preview_scene.Scene;
const Window = window_mod.Window;

/// Less than a whole tab's preview has, to leave a small one its size.
pub const SCENE_MARGIN: f32 = 8;
/// Keys what's under a notice, past what widgets.noticeWithButton keys under the notice's own key.
const UNDER_NOTICE_INDEX = 1000;

pub const Options = struct {
    /// Keys it apart from every other page's, as the search draws them all in one frame.
    key_name: []const u8,
    /// The scene's.
    height: f32 = style.PREVIEW_CARD_HEIGHT,
    /// What can be done with the preview, in English.
    hint: []const u8 = "",
    /// The panels' theme, at the heading's end.
    has_theme: bool = false,
    /// Across the page, rather than in one of widgets.openColumns' columns.
    spans_page: bool = false,
};

pub const PreviewCard = struct {
    section: widgets.Section,
    frame: Rect,
    /// The caller draws the preview in it.
    scene: Scene,

    pub fn open(window: *Window, context: *ui.Frame, comptime options: Options) !PreviewCard {
        const section = try window.widgets.openNamedCard(context, "Preview:" ++ options.key_name, "Preview", .{ .hint = options.hint, .picker = if (options.has_theme) panel_settings.themeHeading(window) else null });
        if (section.picked) |index| panel_settings.pickTheme(window, index);
        const row_room = if (options.spans_page) window.widgets.pageWidth() - 2 * style.SECTION_EDGE else window.widgets.columnRowRoom();
        return openIn(context, section, options.key_name, .{ row_room + 2 * style.ROW_INSET, options.height });
    }

    /// open in the caller's own card, `key_name` as in Options, with a scene of `room`, a width and a height.
    pub fn openIn(context: *ui.Frame, section: widgets.Section, comptime key_name: []const u8, room: [2]f32) !PreviewCard {
        const key: ui.Key = .str("knots.preview_card:" ++ key_name);
        const frame = Rect{ .key = key, .style = &style.preview_card_frame };
        _ = try frame.open(context);
        const scene_style = try context.arena().create(ui.Style);
        scene_style.* = style.preview_card_scene.with(.{ .height = .fixed(room[1]) });
        const scene: Scene = .{
            .box = .{ .key = key.indexed(1), .style = scene_style },
            .room = room,
            .margin = SCENE_MARGIN,
        };
        _ = try scene.box.open(context);
        return .{ .section = section, .frame = frame, .scene = scene };
    }

    /// `is_on`: false dims the preview, while what it shows is switched off.
    pub fn close(self: *const PreviewCard, context: *ui.Frame, is_on: bool) !void {
        try self.scene.close(context, is_on);
        try self.frame.close(context);
        try self.section.close(context);
    }
};

/// widgets.noticeWithButton for a page whose columns start with the card, clear of the picker that hangs over its heading.
pub fn noticeWithButton(window: *Window, context: *ui.Frame, key: ui.Key, content: []const u8, button_label: []const u8, target: widgets.Place) !void {
    try window.widgets.noticeWithButton(context, key, content, button_label, target);
    try context.e(Rect{ .key = key.indexed(UNDER_NOTICE_INDEX), .style = &style.under_notice });
}
