//! The Hotkeys tab's keyboard, with every key that's already set lit, one modifier at a time; main thread only.
const std = @import("std");
const ui = @import("ui");
const keyboard_layout = @import("../../../../platform/keyboard_layout.zig");
const vk = @import("../../../../platform/virtual_keys.zig");
const key_names = @import("../../../../hotkeys/key_names.zig");
const hotkey = @import("../../hotkey.zig");
const style = @import("../../style.zig");
const widgets = @import("../../widgets.zig");
const keyboard = @import("keyboard.zig");
const lang = @import("../../../../lang/lang.zig");
const window_mod = @import("../../window.zig");

const Rect = ui.component.Rect;
const Text = ui.component.Text;
const Tooltip = ui.component.Tooltip;
const Window = window_mod.Window;

/// The least the keyboard and its margin take beside the rules.
pub const WIDTH = keyboard.WIDTH + style.SECTION_EDGE + style.ROW_INSET;

const KEYBOARD_KEY: ui.Key = .str("knots.hotkeys.keyboard");
/// Between a key's edges and its name.
const NAME_INSET = 1;
const SMALL_NAME_SIZE = 8;
/// In Layer's order.
const LAYER_LABELS = [_][]const u8{ "No Modifier", "Ctrl", "Shift", "Alt", "Win" };

/// Which hotkeys the keyboard shows: those without a modifier, or those with this one.
pub const Layer = enum {
    plain,
    ctrl,
    shift,
    alt,
    win,

    comptime {
        std.debug.assert(std.enums.values(Layer).len == LAYER_LABELS.len);
    }

    fn holds(self: Layer, combo: u32) bool {
        const modifiers = vk.extractModifiers(combo);
        return switch (self) {
            .plain => modifiers == 0,
            .ctrl => modifiers & vk.MOD_CONTROL != 0,
            .shift => modifiers & vk.MOD_SHIFT != 0,
            .alt => modifiers & vk.MOD_ALT != 0,
            .win => modifiers & vk.MOD_WIN != 0,
        };
    }
};

/// What a key's hotkeys do, and whether two of them are on one combo.
const Use = struct {
    /// A line for each combo, already translated; made in the frame's arena.
    shown: []const u8,
    is_conflict: bool,
};

/// For the heading of the card the keyboard is in; what it picks goes to pickLayer.
pub fn layerPicker(window: *const Window) widgets.HeadingPicker {
    return .{ .options = &LAYER_LABELS, .selected = @backingInt(window.hotkeys.layer) };
}

/// `picked`: which of layerPicker's options.
pub fn pickLayer(window: *Window, context: *ui.Frame, picked: usize) void {
    window.hotkeys.layer = std.enums.values(Layer)[picked];
    context.requestRedraw();
}

/// `beside_width`: how wide the keyboard's part of the card is, at least WIDTH, or null for under the rules.
pub fn show(window: *Window, context: *ui.Frame, beside_width: ?f32) !void {
    const holders = try hotkey.holders(window.session, context.arena());
    const board_style = try context.arena().create(ui.Style);
    board_style.* = style.keyboard.with(.{ .width = .fixed(keyboard.WIDTH), .height = .fixed(keyboard.HEIGHT) });
    const margin = Rect{ .key = KEYBOARD_KEY.indexed(0), .style = if (beside_width) |width| try widgets.withWidth(context, &style.keyboard_margin_beside, width) else &style.keyboard_margin };
    _ = try margin.open(context);
    const board = Rect{ .key = KEYBOARD_KEY, .style = board_style };
    _ = try board.open(context);
    var shown_codes: [keyboard.KEYS.len]u32 = undefined;
    for (&keyboard.KEYS, &shown_codes, 1..) |*key, *vk_code, index| {
        vk_code.* = if (key.scan_code) |scan_code| keyboard_layout.keyWithScanCode(scan_code) orelse key.vk_code else key.vk_code;
        try showKey(window, context, KEYBOARD_KEY.indexed(index), key, vk_code.*, &holders);
    }
    try board.close(context);
    try otherKeys(window, context, &shown_codes, &holders);
    try margin.close(context);
}

/// `vk_code`: what the user's layout has where `key` is.
fn showKey(window: *Window, context: *ui.Frame, key_id: ui.Key, key: *const keyboard.Key, vk_code: u32, holders: *const hotkey.Holders) !void {
    const arena = context.arena();
    const use = try useOf(window, context, vk_code, holders);
    const width: f32 = @floatFromInt(key.box.width());
    const size: ui.Style = .{ .width = .fixed(width), .height = .fixed(@floatFromInt(key.box.height())) };
    const place = try arena.create(ui.Style);
    place.* = size.with(.{ .position = .absolute, .offset = .{ @floatFromInt(key.box.left), @floatFromInt(key.box.top) } });
    const look = if (use) |taken| if (taken.is_conflict) &style.keyboard_key_conflict else &style.keyboard_key_taken else &style.keyboard_key;
    const room = width - 2 * NAME_INSET;
    const full_name = key.label orelse try keyName(context, vk_code);
    const text_style = try nameStyle(context, full_name, room, if (use) |taken| if (taken.is_conflict) &style.keyboard_text_conflict else &style.keyboard_text_taken else &style.keyboard_text);
    const name = try widgets.fittedText(context, full_name, text_style, room);
    const taken = use orelse {
        place.* = place.with(look.*);
        return widgets.boxedShownText(context, key_id, name, place, text_style);
    };
    const tip = Tooltip{ .key = key_id, .content = taken.shown, .style = place, .parts = .{ .popup = &style.keyboard_tooltip } };
    _ = try tip.open(context);
    const box_style = try arena.create(ui.Style);
    box_style.* = size.with(look.*);
    try widgets.boxedShownText(context, widgets.partKey(key_id, .keycap), name, box_style, text_style);
    try tip.close(context);
}

/// `base`, smaller for a name too long for `room`, as some languages' are.
fn nameStyle(context: *ui.Frame, name: []const u8, room: f32, base: *const ui.Style) !*const ui.Style {
    if (try widgets.textWidth(context, name, base) <= room) return base;
    const small = try context.arena().create(ui.Style);
    small.* = base.with(.{ .font_size = .{ .px = SMALL_NAME_SIZE } });
    return small;
}

/// What `vk_code` does in the layer shown; null while it's free.
fn useOf(window: *Window, context: *ui.Frame, vk_code: u32, holders: *const hotkey.Holders) !?Use {
    var shown: std.Io.Writer.Allocating = .init(context.arena());
    var is_conflict = false;
    for (holders.keys(), holders.values()) |combo, names| {
        if (vk.extractVk(combo) != vk_code or !window.hotkeys.layer.holds(combo)) continue;
        if (shown.written().len > 0) try shown.writer.writeByte('\n');
        try key_names.current().write(&shown.writer, combo);
        try shown.writer.writeAll(": ");
        for (names.items, 0..) |name, index| {
            if (index > 0) try shown.writer.writeAll(", ");
            try shown.writer.writeAll(name);
        }
        if (std.mem.findScalar(u32, window.hotkey.conflicts, combo) != null) is_conflict = true;
    }
    return if (shown.written().len == 0) null else .{ .shown = shown.written(), .is_conflict = is_conflict };
}

/// Under the keyboard: the taken keys it doesn't have, e.g. a mouse button.
fn otherKeys(window: *Window, context: *ui.Frame, shown_codes: []const u32, holders: *const hotkey.Holders) !void {
    const arena = context.arena();
    var others: std.ArrayList(u32) = .empty;
    for (holders.keys()) |combo| {
        if (window.hotkeys.layer.holds(combo) and std.mem.findScalar(u32, shown_codes, vk.extractVk(combo)) == null) try others.append(arena, combo);
    }
    if (others.items.len == 0) return;
    var names: std.Io.Writer.Allocating = .init(arena);
    try hotkey.writeCombos(&names.writer, others.items);
    try context.e(Text{ .selectable = false, .key = .str("knots.hotkeys.keyboard.others"), .content = try lang.format(arena, "Also taken: {keys}", .{ .keys = names.written() }), .style = &style.row_hint });
}

/// Made in the frame's arena.
fn keyName(context: *ui.Frame, vk_code: u32) ![]const u8 {
    var buffer: [vk.DISPLAY_CHARACTER_SIZE]u8 = undefined;
    return context.arena().dupe(u8, key_names.current().key(vk_code, &buffer) orelse "");
}
