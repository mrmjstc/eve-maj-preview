//! The settings search's box, in the middle of the title bar; main thread only.
const ui = @import("ui");
const vk = @import("../../platform/virtual_keys.zig");
const hotkey = @import("hotkey.zig");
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
const Page = tab.Page;
const Window = window_mod.Window;

const BOX_KEY: ui.Key = .str("knots.find");
const INPUT_KEY: ui.Key = .str("knots.find.input");
const CLEAR_KEY: ui.Key = .str("knots.find.clear");
const SHORTCUT = vk.combineKey('F', vk.MOD_CONTROL);

/// Reset each time the window opens.
pub const State = struct {
    /// The section Enter went to last.
    current: ?u64 = null,
};

/// Call before the page is drawn, since a focused text box there takes every key.
pub fn beginFrame(window: *Window, context: *ui.Frame) !void {
    if (!isShortcutPressed(context) or isUnderPrompt(context)) return;
    try focus(window, context);
}

/// Draws the box in the title bar, which is open; returns the page to open when Enter's match is on another.
pub fn show(window: *Window, context: *ui.Frame) !?Page {
    const ui_state = context.ui();
    // The title bar takes input even while a prompt is open, but a search would change the page behind it.
    const is_inert = isUnderPrompt(context);
    if (is_inert) ui_state.inert_depth += 1;
    defer if (is_inert) {
        ui_state.inert_depth -= 1;
    };
    var target: ?Page = null;
    if (!is_inert and ui_state.focused(INPUT_KEY.hash())) {
        // Read before the text box, which takes every key while focused.
        if (ui_state.input.containsKey(.enter) or ui_state.input.containsKey(.kp_enter)) target = stepTo(window, context, if (ui_state.input.shift_held) .backward else .forward);
        if (ui_state.input.keyPressed(.escape)) {
            closeInPlace(window, context);
            blur(ui_state);
        }
    }

    const is_focused = !is_inert and ui_state.focused(INPUT_KEY.hash());
    const box_style = try context.arena().create(ui.Style);
    const window_width: f32 = @floatFromInt(context.input().logical_extent.width);
    const look = if (is_focused) &style.find_box_focused else &style.find_box;
    // Absolute children start inside the title bar's padding.
    const left = @round((window_width - style.FIND_BOX_WIDTH) / 2) - comptime style.header.padding.?.left();
    box_style.* = look.with(.{ .offset = .{ left, style.FIND_BOX_TOP } });
    const box = Rect{ .key = BOX_KEY, .interactive = true, .style = box_style };
    _ = try box.open(context);
    if (ui_state.leftClicked(BOX_KEY.hash(), .exact)) try focus(window, context);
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
        .placeholder = lang.text("Search settings"),
    });
    var is_cleared = false;
    if (window.search.query_text.items.len > 0) {
        try showCount(window, context);
        is_cleared = try widgets.iconButton(context, CLEAR_KEY, .window_close, lang.text("Clear"), &style.find_clear);
    } else if (!is_focused) {
        try hotkey.showCombo(context, .src(@src()), SHORTCUT, &style.keycaps_compact);
    }
    try box.close(context);
    if (is_cleared) closeInPlace(window, context);
    return target;
}

/// Call after the page is drawn, so a dropdown open there takes Escape first.
pub fn endFrame(window: *Window, context: *ui.Frame) void {
    if (window.search.query_text.items.len == 0 or isUnderPrompt(context)) return;
    if (context.ui().input.keyPressed(.escape)) closeInPlace(window, context);
}

/// Ends the search, showing every section again.
pub fn close(window: *Window) void {
    window.find_box = .{};
    window.search.query_text.clearRetainingCapacity();
}

/// Like close, but keeps the section the search found in view once the hidden ones are back.
fn closeInPlace(window: *Window, context: *ui.Frame) void {
    const found = window.search.matchOn(window.kept.form.page, window.find_box.current);
    close(window);
    if (found) |match| window.form.arrival = .{ .section = match.id };
    context.requestRedraw();
}

/// Selects what's typed, so typing replaces it.
fn focus(window: *const Window, context: *ui.Frame) !void {
    try widgets.focusTextInput(context, INPUT_KEY, window.search.query_text.items.len);
    context.requestRedraw();
}

fn blur(ui_state: *ui.UI) void {
    ui_state.state.focused = ui.layout.Element.INVALID_ID;
}

/// A prompt is open, which takes all input but the title bar's.
fn isUnderPrompt(context: *ui.Frame) bool {
    return context.ui().input_scopes.hasActive();
}

/// Returns the match's page unless it's the open one.
fn stepTo(window: *Window, context: *ui.Frame, direction: search.Direction) ?Page {
    const match = window.search.step(window.kept.form.page, window.find_box.current, direction) orelse return null;
    window.find_box.current = match.id;
    window.form.arrival = .{ .section = match.id };
    context.requestRedraw();
    return if (match.page == window.kept.form.page) null else match.page;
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
