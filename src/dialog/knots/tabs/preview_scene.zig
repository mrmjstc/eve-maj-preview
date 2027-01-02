//! The room a tab's live preview is drawn in, with the game behind it and a veil over it while it's off; main thread only.
const ui = @import("ui");
const style = @import("../style.zig");
const picture = @import("thumbnails/picture.zig");
const window_mod = @import("../window.zig");

const Rect = ui.component.Rect;
const Window = window_mod.Window;

/// Between a scene's edges and what it previews; kept small so the picture stays large.
pub const MARGIN: f32 = 8;
/// A small thumbnail or panel is enlarged no more than this.
pub const MAX_ENLARGEMENT: f32 = 1.6;
/// Keys what's drawn in every scene, past what a tab keys under the scene's own key.
const PART_INDEX = 1000;

pub const Scene = struct {
    /// Centres what's drawn in it.
    box: Rect,
    /// Its size, zero until laid out.
    room: [2]f32,
    /// Between the edges and what it previews.
    margin: f32,

    /// How much a panel of `size` is scaled to fill the scene; 1 until that's laid out.
    pub fn scaleFor(self: *const Scene, size: [2]f32) f32 {
        if (self.room[1] == 0) return 1;
        return @min(MAX_ENLARGEMENT, (self.room[0] - 2 * self.margin) / size[0], (self.room[1] - 2 * self.margin) / size[1]);
    }

    /// A dimmed client behind a panel's preview, as the panel sits over the game.
    pub fn backdrop(self: *const Scene, window: *Window, context: *ui.Frame) !void {
        if (self.room[1] > 0) try picture.backdrop(window, context, self.box.key.indexed(PART_INDEX), self.room, style.PREVIEW_BACKDROP_OPACITY);
    }

    /// `is_on`: false dims the scene, while what it previews is switched off.
    pub fn close(self: *const Scene, context: *ui.Frame, is_on: bool) !void {
        if (!is_on) {
            const veil = try context.arena().create(ui.Style);
            veil.* = style.preview_veil.with(.{ .width = .fixed(self.room[0]), .height = .fixed(self.room[1]) });
            try context.e(Rect{ .key = self.box.key.indexed(PART_INDEX + 1), .style = veil });
        }
        try self.box.close(context);
    }
};
