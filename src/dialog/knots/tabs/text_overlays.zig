//! The Appearance tab's Text Overlays section: whether texts show, then each text's settings beside the list of texts; main thread only.
const ui = @import("ui");
const session = @import("../session.zig");
const bind = @import("../bind.zig");
const style = @import("../style.zig");
const widgets = @import("../widgets.zig");
const stage = @import("thumbnails/stage.zig");
const window_mod = @import("../window.zig");

const Rect = ui.component.Rect;
const Window = window_mod.Window;

/// Thumbnails mode only.
pub fn show(window: *Window, context: *ui.Frame) !void {
    const thumbnail = window.session.profile().child("thumbnail");
    const section = try window.widgets.openSection(context, "Text Overlays", "Drag a text to move it, or click it to edit it.", &style.bench_section);
    const intro = Rect{ .key = .src(@src()), .style = &style.bench_intro };
    _ = try intro.open(context);
    try window.bind.toggle(context, thumbnail, "show_text", "Enable Text Overlays");
    try intro.close(context);
    try stage.showDesk(window, context);
    try section.close(context);
}

/// The thumbnail preview, which form pins above the tab's scrolling sections in Thumbnails mode.
pub fn showPreview(window: *Window, context: *ui.Frame) !void {
    if (!window.session.profile().ptr.display.view_mode.showsThumbnails()) return;
    const strip = Rect{ .key = .src(@src()), .style = &style.pinned_preview };
    _ = try strip.open(context);
    // Shown even while texts are off, since it also previews size, border and opacity.
    try stage.showPinned(window, context);
    try strip.close(context);
}
