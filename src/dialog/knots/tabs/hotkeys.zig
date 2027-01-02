//! The configuration window's Hotkeys tab: how hotkeys behave, which keys are taken and the hotkeys for clients, of which Simple Mode shows a few; main thread only.
const std = @import("std");
const ui = @import("ui");
const bindings = @import("../../../hotkeys/bindings.zig");
const style = @import("../style.zig");
const tab = @import("../tab.zig");
const widgets = @import("../widgets.zig");
const app_hotkeys = @import("app_hotkeys.zig");
const keys_in_use = @import("hotkeys/keys_in_use.zig");
const rows = @import("hotkeys/rows.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");

const Rect = ui.component.Rect;
const Row = rows.Row;
const Window = window_mod.Window;

const SIMPLE_CYCLING_ROWS = [_]Row{
    .{ .pair = .{ .previous = "hotkey_cycle_all_clients_backward", .next = "hotkey_cycle_all_clients_forward", .hint = "In the order on Characters." } },
};
const CYCLING_ROWS = SIMPLE_CYCLING_ROWS ++ [_]Row{
    .{ .pair = .{ .previous = "hotkey_cycle_not_logged_in_backward", .next = "hotkey_cycle_not_logged_in_forward", .hint = "Oldest logout first." } },
    .{ .binding = .{ .field = "hotkey_previous_client", .hint = "Back to the client you were in before this one." } },
};
const SPECIAL_CYCLING_ROWS = [_]Row{
    .{ .pair = .{ .previous = "hotkey_previous_notified", .next = "hotkey_cycle_notified", .hint = "Those with a recent alert." } },
    .{ .pair = .{ .previous = "hotkey_previous_excluded", .next = "hotkey_next_excluded", .hint = "Only the characters you've excluded." } },
};
/// Apart from the other actions, as what Close All leaves open is drawn after them.
const CLOSE_ROWS = [_]Row{
    .{ .binding = .{ .field = "hotkey_toggle_exclusion", .hint = "Skips the client you're in when cycling, or stops skipping it." } },
    .{ .binding = .{ .field = "hotkey_close_active", .hint = "Closes the EVE client you're in." } },
    .{ .binding = .{ .field = "hotkey_close_all", .hint = "Closes every EVE client, except those set below." } },
};
const SIMPLE_ACTION_ROWS = [_]Row{
    .{ .binding = .{ .field = "hotkey_minimize_all", .hint = "Every EVE client at once." } },
    .{ .binding = .{ .field = "hotkey_toggle_visibility", .hint = "Hides or shows thumbnails and the Client List." } },
};
const ACTION_ROWS = SIMPLE_ACTION_ROWS ++ [_]Row{
    .{ .binding = .{ .field = "hotkey_toggle_auto_minimize", .hint = "Until restart; it isn't saved." } },
    .{ .binding = .{ .field = "hotkey_move_to_saved_positions", .hint = "The positions saved on Characters." } },
};

// Simple Mode's page offers exactly the hotkeys that stay registered in it.
comptime {
    var shown_count = 0;
    for (SIMPLE_CYCLING_ROWS ++ SIMPLE_ACTION_ROWS ++ app_hotkeys.SIMPLE_APP_ROWS) |row| switch (row) {
        .binding => |entry| {
            assertSimple(entry.field);
            shown_count += 1;
        },
        .pair => |entry| {
            assertSimple(entry.previous);
            assertSimple(entry.next);
            shown_count += 2;
        },
    };
    var simple_count = 0;
    for (bindings.GLOBAL_BINDINGS) |global_binding| simple_count += @intFromBool(global_binding.is_simple);
    std.debug.assert(shown_count == simple_count);
}

/// Reset each time the window opens.
pub const State = struct {
    /// Only hotkeys with a key show, and cards without any are left out.
    is_set_only: bool = false,
    layer: keys_in_use.Layer = .plain,
};

pub fn show(window: *Window, context: *ui.Frame) !void {
    if (window.session.global().get("simple_mode")) return showSimple(window, context);
    try howKeysWork(window, context);
    if (window.hotkeys.is_set_only and setCount(window, .hotkeys) == 0) return noneSet(window, context);

    const global = window.session.global();
    const profile_hotkeys = window.session.profile().child("hotkeys");
    var columns = try window.widgets.openColumns(context, .str("knots.hotkeys.columns"));
    if (isCardShown(window, rows.setCount(global, &CYCLING_ROWS))) {
        const card = try window.widgets.openCard(context, "Client Cycling", .{ .scope = .all_profiles });
        try rows.show(window, context, global, &CYCLING_ROWS);
        if (!window.hotkeys.is_set_only) {
            window.widgets.describeRow("Leaves out characters you've excluded.");
            try window.bind.toggle(context, global, "cycle_all_clients_respect_exclusions", "Skip Excluded Characters");
        }
        try card.close(context);
    }
    if (isCardShown(window, rows.setCount(profile_hotkeys, &SPECIAL_CYCLING_ROWS))) {
        const card = try window.widgets.openCard(context, "Special Cycling", .{});
        try rows.show(window, context, profile_hotkeys, &SPECIAL_CYCLING_ROWS);
        try card.close(context);
    }
    try columns.next(context);
    if (isCardShown(window, rows.setCount(profile_hotkeys, &CLOSE_ROWS) + rows.setCount(profile_hotkeys, &ACTION_ROWS))) {
        const card = try window.widgets.openCard(context, "Client Actions", .{});
        try rows.show(window, context, profile_hotkeys, &CLOSE_ROWS);
        if (!window.hotkeys.is_set_only or rows.isSet(profile_hotkeys, "hotkey_close_all")) {
            window.widgets.describeRow("Clients it doesn't close.");
            try window.bind.toggleSegments(context, window.session.profile().child("close_all"), &.{ "exclude_cycle_excluded_clients", "exclude_login_screen_clients" }, "Close All Leaves Open", &.{ "Excluded", "Logged-Out" });
        }
        try rows.show(window, context, profile_hotkeys, &ACTION_ROWS);
        try card.close(context);
    }
    try columns.close(context);
}

/// Beside the tab's pages: every hotkey on `page`, or only those with a key.
pub fn filter(window: *Window, context: *ui.Frame, page: tab.Page) !void {
    const options = [_][]const u8{ "All", try lang.format(context.arena(), "Set ({n})", .{ .n = setCount(window, page) }) };
    if (try window.widgets.segmented(context, .str("knots.hotkeys.filter"), &options, @intFromBool(window.hotkeys.is_set_only))) |picked| {
        window.hotkeys.is_set_only = picked == 1;
        context.requestRedraw();
    }
}

/// Whether a card with `count` keys set isn't filtered out.
pub fn isCardShown(window: *const Window, count: usize) bool {
    return !window.hotkeys.is_set_only or count > 0;
}

/// In place of a page's cards when the filter leaves none.
pub fn noneSet(window: *Window, context: *ui.Frame) !void {
    try window.widgets.note(context, .str("knots.hotkeys.none"), "No hotkeys are set here yet. Choose All to set one.");
}

fn setCount(window: *Window, page: tab.Page) usize {
    if (page == .app_hotkeys) return app_hotkeys.setCount(window);
    const profile_hotkeys = window.session.profile().child("hotkeys");
    return rows.setCount(window.session.global(), &CYCLING_ROWS) + rows.setCount(profile_hotkeys, &SPECIAL_CYCLING_ROWS) +
        rows.setCount(profile_hotkeys, &CLOSE_ROWS) + rows.setCount(profile_hotkeys, &ACTION_ROWS);
}

fn assertSimple(comptime field: []const u8) void {
    for (bindings.GLOBAL_BINDINGS) |global_binding| {
        if (!std.mem.eql(u8, global_binding.field, field)) continue;
        if (!global_binding.is_simple) @compileError(field ++ " is on Simple Mode's page but isn't registered there");
        return;
    }
    @compileError(field ++ " isn't a global binding");
}

/// Simple Mode's few hotkeys, from both of Standard's pages.
fn showSimple(window: *Window, context: *ui.Frame) !void {
    const profile_hotkeys = window.session.profile().child("hotkeys");
    var columns = try window.widgets.openColumns(context, .str("knots.hotkeys.simple"));
    const cycling = try window.widgets.openCard(context, "Client Cycling", .{ .scope = .all_profiles });
    try rows.show(window, context, window.session.global(), &SIMPLE_CYCLING_ROWS);
    try cycling.close(context);
    const suspending = try window.widgets.openCard(context, "Suspend Hotkeys", .{});
    try rows.show(window, context, profile_hotkeys, &app_hotkeys.SIMPLE_APP_ROWS);
    try suspending.close(context);
    try columns.next(context);
    const actions = try window.widgets.openCard(context, "Client Actions", .{});
    try rows.show(window, context, profile_hotkeys, &SIMPLE_ACTION_ROWS);
    try actions.close(context);
    try columns.close(context);
}

/// Across the page, so its edges line up with those of the columns under it.
fn howKeysWork(window: *Window, context: *ui.Frame) !void {
    const card = try window.widgets.openCard(context, "How Keys Work", .{
        .hint = "Lit keys are taken, red ones twice.",
        .picker = keys_in_use.layerPicker(window),
    });
    const page_width = window.widgets.pageWidth();
    const is_beside = page_width - 2 * style.SECTION_EDGE - keys_in_use.WIDTH >= style.MIN_KEY_RULES_WIDTH;
    // In a wide window the keyboard starts where the right column under it does.
    const right_column_width = (page_width - style.COLUMN_GAP) / 2 - style.ROW_INSET;
    const halves = Rect{ .key = .str("knots.hotkeys.halves"), .style = if (is_beside) &style.key_rules_and_keyboard else &style.key_rules_over_keyboard };
    _ = try halves.open(context);
    try keyRules(window, context);
    try keys_in_use.show(window, context, if (is_beside) @max(keys_in_use.WIDTH, right_column_width) else null);
    try halves.close(context);
    try card.close(context);
    if (card.picked) |picked| keys_in_use.pickLayer(window, context, picked);
}

fn keyRules(window: *Window, context: *ui.Frame) !void {
    const profile_hotkeys = window.session.profile().child("hotkeys");
    const column = Rect{ .key = .str("knots.hotkeys.rules"), .style = &style.key_rules };
    _ = try column.open(context);
    window.widgets.describeRow("Stops hotkeys clashing with other apps.");
    try window.bind.toggle(context, profile_hotkeys, "require_eve_focus", "Require EVE Focus");
    window.widgets.describeRow("When off, holding a key fires it once.");
    try window.bind.toggle(context, profile_hotkeys, "allow_hotkey_auto_repeat", "Repeat Hotkey While Held");
    window.widgets.describeRow("A hotkey on 1 won't fire when you press Alt+1.");
    try window.bind.toggle(context, profile_hotkeys, "exact_hotkey_modifiers", "Match Modifiers Exactly");
    const own_keys = [_]widgets.NoteLink{ .toPage(.characters), .toPage(.hotkey_groups) };
    try window.widgets.cardNoteWithLinks(context, .str("knots.hotkeys.elsewhere"), "Characters and groups have keys of their own.", &own_keys);
    try column.close(context);
}
