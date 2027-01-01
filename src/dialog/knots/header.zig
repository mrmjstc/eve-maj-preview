//! The configuration window's title bar: the brand it's dragged by, the settings search and the window's own buttons; main thread only.
const ui = @import("ui");
const style = @import("style.zig");
const widgets = @import("widgets.zig");
const glyphs = @import("glyphs.zig");
const find_box = @import("find_box.zig");
const tab = @import("tab.zig");
const lang = @import("../../lang/lang.zig");
const window_mod = @import("window.zig");

const Rect = ui.component.Rect;
const Text = ui.component.Text;
const Button = ui.component.Button;
const Canvas = ui.component.Canvas;
const Page = tab.Page;
const Window = window_mod.Window;

const BAR_KEY: ui.Key = .str("knots.header");
const CAPTION_KEY: ui.Key = .str("knots.header.caption");

const CaptionButton = enum { minimize, maximize, close };

/// Returns the page to open when the search's next match is on another.
pub fn show(window: *Window, context: *ui.Frame) !?Page {
    const ui_state = context.ui();
    ui_state.popup_top_inset = style.HEADER_HEIGHT;
    const bar = Rect{ .key = BAR_KEY, .interactive = true, .style = &style.header };
    const bar_id = try bar.open(context);
    // Windows drags the window by any part of the bar that isn't a control, and the chrome scope keeps the bar usable while a prompt is open.
    try ui_state.beginInputScope(bar_id, .chrome);
    try ui_state.markHitRegion(bar_id, .caption);
    try brand(window, context);
    try context.e(Rect{ .key = .src(@src()), .style = &style.spacer });
    try captionButtons(window, context);
    const found = try find_box.show(window, context);
    ui_state.endInputScope(bar_id);
    try bar.close(context);
    return found;
}

fn brand(window: *Window, context: *ui.Frame) !void {
    const lockup = Rect{ .key = .src(@src()), .style = &style.brand };
    _ = try lockup.open(context);
    if (window.images.image(.app_mark, .src(@src()), &style.app_mark)) |mark| try context.e(mark);
    try context.e(Text{ .selectable = false, .key = .src(@src()), .content = "EVE-Maj Preview", .style = &style.brand_name });
    try lockup.close(context);
}

fn captionButtons(window: *Window, context: *ui.Frame) !void {
    if (try captionButton(context, .minimize, .window_minimize, "Minimize")) context.minimizeWindow();
    if (context.displayMode() == .maximized) {
        if (try captionButton(context, .maximize, .window_restore, "Restore")) context.setDisplayMode(.windowed);
    } else if (try captionButton(context, .maximize, .window_maximize, "Maximize")) {
        context.setDisplayMode(.maximized);
    }
    // Goes through the OS like any other close, so unsaved changes are asked about.
    if (try captionButton(context, .close, .window_close, "Close")) window.host.requestClose();
}

/// Returns whether it was clicked.
fn captionButton(context: *ui.Frame, which: CaptionButton, glyph: glyphs.Glyph, label: []const u8) !bool {
    const key = CAPTION_KEY.indexed(@backingInt(which));
    const button = Button{ .key = key, .style = if (which == .close) &style.caption_close_button else &style.caption_button };
    const response = try button.openResponse(context);
    try context.ui().setAccessibilityName(response.id, lang.text(label));
    // Windows opens Snap Layouts over it, as over its own maximize button.
    if (which == .maximize) try context.ui().markHitRegion(response.id, .maximize);
    const tint = if (response.hovered) style.TEXT else style.MUTED;
    const glyph_key = widgets.partKey(key, .glyph);
    try context.e(Canvas{
        .key = glyph_key,
        .commands = try glyphs.commands(context.arena(), glyph, glyphs.ICON_SIZE, tint.value),
        .style = &style.caption_glyph,
    });
    try button.close(context);
    return response.clicked;
}
