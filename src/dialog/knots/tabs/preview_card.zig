//! The Preview card at the top of a panel's tab: the panel drawn live, and the panels' theme at its heading's end; main thread only.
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
const SCENE_MARGIN: f32 = 8;
/// Keys what's under a notice, past what widgets.noticeWithButton keys under the notice's own key.
const UNDER_NOTICE_INDEX = 1000;

pub const PreviewCard = struct {
    section: widgets.Section,
    frame: Rect,
    /// The caller draws the panel in it.
    scene: Scene,

    /// Goes in one of widgets.openColumns' columns; `panel` is whose tab it's on.
    pub fn open(window: *Window, context: *ui.Frame, comptime panel: panel_settings.Panel) !PreviewCard {
        const name = "Preview:" ++ @tagName(panel);
        const section = try window.widgets.openNamedCard(context, name, "Preview", .{ .picker = panel_settings.themeHeading(window) });
        if (section.picked) |index| panel_settings.pickTheme(window, index);
        const key = ui.Key.str("knots.preview_card").indexed(@backingInt(panel));
        const frame = Rect{ .key = key, .style = &style.preview_card_frame };
        _ = try frame.open(context);
        const scene: Scene = .{
            .box = .{ .key = key.indexed(1), .style = &style.preview_card_scene },
            .room = .{ window.widgets.columnRowRoom() + 2 * style.ROW_INSET, style.PREVIEW_CARD_HEIGHT },
            .margin = SCENE_MARGIN,
        };
        _ = try scene.box.open(context);
        return .{ .section = section, .frame = frame, .scene = scene };
    }

    /// `is_on`: false dims the preview, while the panel is switched off.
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
