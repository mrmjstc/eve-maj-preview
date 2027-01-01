//! The Hotkeys tab's fixed hotkeys, drawn from a table: a row for each, a pair's two keys side by side; main thread only.
const std = @import("std");
const ui = @import("ui");
const labels = @import("../../labels.zig");
const style = @import("../../style.zig");
const widgets = @import("../../widgets.zig");
const lang = @import("../../../../lang/lang.zig");
const window_mod = @import("../../window.zig");

const Rect = ui.component.Rect;
const Window = window_mod.Window;

/// A fixed hotkey setting, or a backward and forward pair, and the hint its row shows.
pub const Row = union(enum) {
    binding: struct { field: []const u8, hint: []const u8 },
    pair: struct { previous: []const u8, next: []const u8, hint: []const u8 },
};

/// Leaves out what has no key while only set hotkeys show.
/// `ref`: session.Ref's get and set for every field in `table`.
pub fn show(window: *Window, context: *ui.Frame, ref: anytype, comptime table: []const Row) !void {
    var has_head = false;
    inline for (table) |row| switch (row) {
        .binding => |entry| if (isShown(window, ref, &.{entry.field})) try binding(window, context, ref, entry.field, entry.hint),
        .pair => |entry| if (isShown(window, ref, &.{ entry.previous, entry.next })) {
            if (!has_head) try pairHead(context, .str("knots.hotkeys.pair.head:" ++ entry.previous));
            has_head = true;
            try pair(window, context, ref, entry.previous, entry.next, entry.hint);
        },
    };
}

/// How many of `table`'s keys are set, each half of a pair counting once; `ref` has session.Ref's get for every field in it.
pub fn setCount(ref: anytype, comptime table: []const Row) usize {
    var count: usize = 0;
    inline for (table) |row| switch (row) {
        .binding => |entry| count += @intFromBool(isSet(ref, entry.field)),
        .pair => |entry| count += @as(usize, @intFromBool(isSet(ref, entry.previous))) + @intFromBool(isSet(ref, entry.next)),
    };
    return count;
}

/// `ref` has session.Ref's get for `field`, a KeyList.
pub fn isSet(ref: anytype, comptime field: []const u8) bool {
    return !ref.get(field).isEmpty();
}

/// `ref`: as in isSet, for each of `fields`.
fn isShown(window: *const Window, ref: anytype, comptime fields: []const []const u8) bool {
    if (!window.hotkeys.is_set_only) return true;
    inline for (fields) |field| {
        if (isSet(ref, field)) return true;
    }
    return false;
}

/// `ref`: a session.Ref, whose `field` is a KeyList.
fn binding(window: *Window, context: *ui.Frame, ref: anytype, comptime field: []const u8, comptime hint: []const u8) !void {
    const label = comptime labels.hotkeyLabel(field);
    comptime std.debug.assert(label.half == .none);
    try window.hotkey.describeRow(context, &.{ref.get(field)}, hint);
    const row = try window.widgets.openWrappingBinding(context, .str("knots.hotkeys.binding:" ++ field), label.text);
    try window.hotkey.field(context, ref, field);
    try row.close(context);
}

/// The names of the two columns under which every pair in the card has its keys.
fn pairHead(context: *ui.Frame, key: ui.Key) !void {
    const head = Rect{ .key = key, .style = &style.hotkey_pair_head };
    _ = try head.open(context);
    try widgets.boxedText(context, key.indexed(1), "Backward", &style.hotkey_pair_cell, &style.hotkey_pair_head_text);
    try widgets.boxedText(context, key.indexed(2), "Forward", &style.hotkey_pair_cell, &style.hotkey_pair_head_text);
    try head.close(context);
}

/// `ref`: a session.Ref, whose `previous` and `next` are `config.KeyList`s.
fn pair(window: *Window, context: *ui.Frame, ref: anytype, comptime previous: []const u8, comptime next: []const u8, comptime hint: []const u8) !void {
    const label = comptime labels.hotkeyLabel(previous);
    comptime std.debug.assert(label.half == .back and labels.hotkeyLabel(next).half == .forward and std.mem.eql(u8, label.text, labels.hotkeyLabel(next).text));
    try window.hotkey.describeRow(context, &.{ ref.get(previous), ref.get(next) }, hint);
    const row = try window.widgets.openWrappingBinding(context, .str("knots.hotkeys.pair:" ++ previous), label.text);
    window.widgets.splitRowRoom(2);
    inline for (.{ .{ previous, "Backward" }, .{ next, "Forward" } }) |half| {
        const cell = Rect{ .key = .str("knots.hotkeys.half:" ++ half[0]), .style = &style.hotkey_pair_cell };
        _ = try cell.open(context);
        window.widgets.useRowPart(lang.text(half[1]));
        try window.hotkey.field(context, ref, half[0]);
        try cell.close(context);
    }
    try row.close(context);
}
