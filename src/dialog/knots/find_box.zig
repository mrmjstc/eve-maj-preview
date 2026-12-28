//! The settings search's box, which Ctrl+F floats over the open tab; main thread only.
const ui = @import("ui");
const style = @import("style.zig");
const widgets = @import("widgets.zig");
const glyphs = @import("glyphs.zig");
const search = @import("search.zig");
const tab = @import("tab.zig");
const lang = @import("../../lang/lang.zig");
const window_mod = @import("window.zig");

const Rect = ui.component.Rect;
const Text = ui.component.Text;
const TextInput = ui.component.TextInput;
const Canvas = ui.component.Canvas;
const Tab = tab.Tab;
const Window = window_mod.Window;

const BOX_KEY: ui.Key = .str("knots.find");
const INPUT_KEY: ui.Key = .str("knots.find.input");
const CLOSE_KEY: ui.Key = .str("knots.find.close");

/// Reset each time the window opens.
pub const State = struct {
    is_open: bool = false,
    /// The section Enter went to last.
    current: ?u64 = null,
    arrival: ?Arrival = null,
};

/// A section to scroll to once a frame has measured it, since its tab or the sections above it may have just appeared.
const Arrival = struct {
    section: u64,
    is_laid_out: bool = false,
};

/// Call before the tab is drawn, since a focused text box there takes every key.
pub fn beginFrame(window: *Window, context: *ui.Frame) !void {
    const find = &window.find_box;
    if (find.arrival) |*arrival| {
        if (arrival.is_laid_out) {
            try window.widgets.scrollTabToSection(context, arrival.section);
            find.arrival = null;
        } else {
            arrival.is_laid_out = true;
            context.requestRedraw();
        }
    }
    // Not over a prompt, which takes all input.
    if (!isShortcutPressed(context) or !context.ui().acceptsInput(BOX_KEY.hash())) return;
    find.is_open = true;
    try widgets.focusTextInput(context, INPUT_KEY, window.search.query_text.items.len);
}

/// Call after the tab is drawn, so a dropdown open there takes Escape first; returns the tab to open when Enter's match is on another.
pub fn show(window: *Window, context: *ui.Frame) !?Tab {
    const find = &window.find_box;
    if (!find.is_open) return null;
    const ui_state = context.ui();
    const accepts_input = ui_state.acceptsInput(BOX_KEY.hash());
    if (accepts_input and ui_state.input.keyPressed(.escape)) {
        closeInPlace(window, context);
        return null;
    }
    const is_focused = ui_state.focused(INPUT_KEY.hash());
    // Read before the text box, which takes every key while focused.
    const is_stepping = is_focused and (ui_state.input.containsKey(.enter) or ui_state.input.containsKey(.kp_enter));
    const target = if (is_stepping) stepTo(window, context, if (ui_state.input.shift_held) .backward else .forward) else null;

    const box_style = try context.arena().create(ui.Style);
    const window_width: f32 = @floatFromInt(context.input().logical_extent.width);
    const look = if (is_focused) &style.find_box_focused else &style.find_box;
    box_style.* = look.with(.{ .offset = .{ window_width - style.FIND_BOX_WIDTH - style.FIND_BOX_MARGIN, style.HEADER_HEIGHT + style.FIND_BOX_MARGIN } });
    const box = Rect{ .key = BOX_KEY, .interactive = true, .style = box_style };
    _ = try box.open(context);
    try context.e(Canvas{
        .key = .src(@src()),
        .commands = try glyphs.commands(context.arena(), .search, glyphs.TAB_SIZE, style.MUTED.value),
        .style = &style.tab_glyph,
    });
    try context.e(TextInput{
        .key = INPUT_KEY,
        .buf = &window.search.query_text,
        .allocator = window.allocator,
        .style = &style.find_input,
        .placeholder = lang.text("Search settings..."),
    });
    try showCount(window, context);
    const is_closed = try widgets.quietIconButton(context, CLOSE_KEY, .window_close, ui_state.isHoveredWithin(CLOSE_KEY.hash()));
    try ui_state.setAccessibilityName(CLOSE_KEY.hash(), lang.text("Close"));
    try box.close(context);
    if (is_closed) closeInPlace(window, context);
    return target;
}

/// Ends the search, showing every section again.
pub fn close(window: *Window) void {
    window.find_box = .{};
    window.search.query_text.clearRetainingCapacity();
}

/// Like close, but keeps the section the search found in view once the hidden ones are back.
fn closeInPlace(window: *Window, context: *ui.Frame) void {
    const found = window.search.matchOn(window.kept.form.tab, window.find_box.current);
    close(window);
    if (found) |match| window.find_box.arrival = .{ .section = match.id };
    context.requestRedraw();
}

/// Returns the match's tab unless it's the open one.
fn stepTo(window: *Window, context: *ui.Frame, direction: search.Direction) ?Tab {
    const match = window.search.step(window.kept.form.tab, window.find_box.current, direction) orelse return null;
    window.find_box.current = match.id;
    window.find_box.arrival = .{ .section = match.id };
    context.requestRedraw();
    return if (match.tab == window.kept.form.tab) null else match.tab;
}

fn showCount(window: *const Window, context: *ui.Frame) !void {
    if (!window.search.isActive() or window.search.needsIndex()) return;
    const count = window.search.matchCount();
    const text = if (count == 0) lang.text("No matches") else try lang.format(context.arena(), if (count == 1) "{n} section" else "{n} sections", .{ .n = count });
    try context.e(Text{ .selectable = false, .key = .src(@src()), .content = text, .style = if (count == 0) &style.find_count_none else &style.find_count });
}

fn isShortcutPressed(context: *ui.Frame) bool {
    for (context.ui().input.events) |event| switch (event) {
        .key => |key| if (key.key == .f and key.action == .press and key.mods.ctrl and !key.mods.alt and !key.mods.shift) return true,
        .text => {},
    };
    return false;
}
