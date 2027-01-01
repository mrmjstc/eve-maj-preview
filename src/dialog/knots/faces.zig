//! A character's portrait, or the stand-in for one, ringed while they're logged in; main thread only.
const ui = @import("ui");
const portraits = @import("portraits.zig");
const style = @import("style.zig");
const window_mod = @import("window.zig");

const Rect = ui.component.Rect;
const Window = window_mod.Window;

pub fn show(window: *Window, context: *ui.Frame, key: ui.Key, name: []const u8, size: portraits.Size, is_online: bool) !void {
    const look = switch (size) {
        .small => &style.face_small,
        .large => &style.face_large,
    };
    const box = Rect{ .key = key, .style = &look.box };
    _ = try box.open(context);
    const portrait = window.host.portraits.image(context.arena(), key.indexed(1), name, size, &look.portrait) orelse
        window.images.image(switch (size) {
            .small => .default_portrait,
            .large => .default_portrait_large,
        }, key.indexed(2), &look.portrait);
    if (portrait) |image| try context.e(image);
    if (is_online) try context.e(Rect{ .key = key.indexed(3), .style = &look.ring });
    try box.close(context);
}
