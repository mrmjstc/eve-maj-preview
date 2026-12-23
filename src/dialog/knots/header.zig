//! The configuration window's title bar: the brand it's dragged by, the window's own buttons, and the settings search, hidden for now; main thread only.
const ui = @import("ui");
const style = @import("style.zig");
const widgets = @import("widgets.zig");
const glyphs = @import("glyphs.zig");
const lang = @import("../../lang/lang.zig");
const window_mod = @import("window.zig");

const Rect = ui.component.Rect;
const Text = ui.component.Text;
const Button = ui.component.Button;
const Canvas = ui.component.Canvas;
const Window = window_mod.Window;

const BAR_KEY: ui.Key = .str("knots.header");
const CAPTION_KEY: ui.Key = .str("knots.header.caption");
const NATIVE_CONTROLS_KEY: ui.Key = .str("knots.header.native");
const SEARCH_KEY: ui.Key = .str("knots.search");

const CaptionButton = enum { minimize, maximize, close };

pub fn show(window: *Window, context: *ui.Frame) !void {
    const ui_state = context.ui();
    ui_state.popup_top_inset = style.HEADER_HEIGHT;
    const bar = Rect{ .key = BAR_KEY, .interactive = true, .style = &style.header };
    const bar_id = try bar.open(context);
    // Windows drags by any of it that isn't a control, and chrome keeps it usable while a prompt is open.
    try ui_state.beginInputScope(bar_id, .chrome);
    try ui_state.markHitRegion(bar_id, .caption);
    // macOS draws the window's own buttons over the bar's left end.
    const native_controls_width = context.nativeControlsWidth();
    if (native_controls_width > 0) {
        _ = try ui_state.open(NATIVE_CONTROLS_KEY, .{ .width = .fixed(native_controls_width) }, .none);
        ui_state.close();
    }
    try brand(window, context);
    try context.e(Rect{ .key = .src(@src()), .style = &style.spacer });
    // The settings search is hidden for now; searchBox draws it here.
    if (native_controls_width == 0) try captionButtons(window, context);
    ui_state.endInputScope(bar_id);
    try bar.close(context);
}

fn brand(window: *Window, context: *ui.Frame) !void {
    const lockup = Rect{ .key = .src(@src()), .style = &style.brand };
    _ = try lockup.open(context);
    if (window.images.image(.app_mark, .src(@src()), &style.app_mark)) |mark| try context.e(mark);
    try context.e(Text{ .selectable = false, .key = .src(@src()), .content = "EVE-Maj Preview", .style = &style.brand_name });
    try lockup.close(context);
}

fn searchBox(window: *Window, context: *ui.Frame) !void {
    if (window.search.isActive() and !window.search.needsIndex()) {
        const match_count = window.search.matchCount();
        const text = if (match_count == 0) lang.text("No matches") else try lang.format(context.arena(), if (match_count == 1) "{n} section" else "{n} sections", .{ .n = match_count });
        try context.e(Text{ .selectable = false, .key = .src(@src()), .content = text, .style = if (match_count == 0) &style.search_count_none else &style.search_count_some });
    }
    const box = Rect{ .key = .src(@src()), .style = &style.search_container };
    _ = try box.open(context);
    try widgets.searchBox(context, SEARCH_KEY, &window.search.query_text, "Search settings...");
    try box.close(context);
}

fn captionButtons(window: *Window, context: *ui.Frame) !void {
    if (try captionButton(context, .minimize, .window_minimize, "Minimize")) context.minimizeWindow();
    if (context.displayMode() == .maximized) {
        if (try captionButton(context, .maximize, .window_restore, "Restore")) context.setDisplayMode(.windowed);
    } else if (try captionButton(context, .maximize, .window_maximize, "Maximize")) {
        context.setDisplayMode(.maximized);
    }
    // Through WM_CLOSE, so unsaved changes are asked about.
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
