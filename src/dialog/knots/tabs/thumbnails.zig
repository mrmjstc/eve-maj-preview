//! The configuration window's Thumbnails tab, its Look page: sample thumbnails beside their borders, size, picture and when they hide; main thread only.
const ui = @import("ui");
const preview_card = @import("preview_card.zig");
const chips = @import("thumbnails/chips.zig");
const samples = @import("thumbnails/samples.zig");
const settings = @import("thumbnails/settings.zig");
const size = @import("thumbnails/size.zig");
const window_mod = @import("../window.zig");

const Window = window_mod.Window;

pub fn show(window: *Window, context: *ui.Frame) !void {
    const thumbnail = window.session.profile().child("thumbnail");
    var columns = try window.widgets.openColumns(context, .src(@src()));
    const preview: preview_card.PreviewCard = try .open(window, context, .{ .key_name = "thumbnails" });
    try samples.show(window, context, &preview.scene);
    try preview.close(context, window.session.showsThumbnails());
    try settings.borders(window, context, thumbnail);
    try columns.next(context);
    try size.show(window, context, thumbnail);
    try settings.picture(window, context, thumbnail);
    try settings.visibility(window, context, thumbnail);
    // Simple Mode has no Texts page, nor a Placement tab to lock thumbnails on.
    if (window.session.global().get("simple_mode")) {
        try chips.showSimpleCard(window, context);
        try settings.placement(window, context);
    }
    try columns.close(context);
}
