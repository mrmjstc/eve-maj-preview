//! The configuration window's Client Windows tab: how EVE windows switch, minimize and return to their saved positions, then, in Advanced Mode, how often they're looked for; main thread only.
const std = @import("std");
const ui = @import("ui");
const taskbar_list = @import("../../../platform/taskbar_list.zig");
const positions = @import("../positions.zig");
const style = @import("../style.zig");
const widgets = @import("../widgets.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");
const log = @import("../../../log.zig");

const Button = ui.component.Button;
const Text = ui.component.Text;
const SelectInput = ui.component.SelectInput;
const Window = window_mod.Window;
const slog = log.Scoped("dialog_knots");

const AUTO_MINIMIZE_TITLE = "Auto-Minimize";
pub const AUTO_MINIMIZE_PLACE: widgets.Place = .{ .page = .client_windows, .section = widgets.sectionKey(AUTO_MINIMIZE_TITLE) };

/// A list of names scanned from outside the settings, kept until the next scan.
const Scan = struct {
    arena: std.heap.ArenaAllocator,
    /// Owned by `arena`.
    names: []const []const u8,
    selected_index: u32 = 0,

    /// Null with no client open.
    fn selectedName(self: *const Scan) ?[]const u8 {
        if (self.names.len == 0) return null;
        return self.names[@min(self.selected_index, self.names.len - 1)];
    }
};

/// Reset each time the window opens.
pub const State = struct {
    /// Open clients for Copy to All, scanned when the tab first shows and on ↻.
    sources: ?Scan = null,
    /// Done before the next frame's dropdown, since a rescan frees the names this frame drew.
    is_sources_rescan_due: bool = false,

    pub fn deinit(self: *State) void {
        if (self.sources) |*sources| sources.arena.deinit();
    }
};

pub fn show(window: *Window, context: *ui.Frame) !void {
    var columns = try window.widgets.openColumns(context, .str("knots.client_windows.columns"));
    try switching(window, context);
    try autoMinimize(window, context);
    if (window.session.global().get("advanced_mode")) try scanning(window, context);
    try columns.next(context);
    try restoring(window, context);
    try savedPositions(window, context);
    try columns.close(context);
}

fn switching(window: *Window, context: *ui.Frame) !void {
    const card = try window.widgets.openCard(context, "Switching", .{});
    const ref = window.session.profile().child("interaction");
    window.widgets.describeRow("Original plays Windows' own minimize and restore animation.");
    try window.bind.segmented(context, ref, "animation_style", "Animation Style", &.{ "None", "Original" });
    window.widgets.describeRow("Keeps the client you switch to in front until you click elsewhere or press Alt.");
    try window.bind.toggle(context, ref, "block_focus_stealing", "Block Focus Stealing");
    if (taskbar_list.IS_SUPPORTED) {
        window.widgets.describeRow("Puts the taskbar behind the active client.");
        try window.bind.toggle(context, ref, "hide_taskbar_over_clients", "Hide Taskbar Over Clients");
        window.widgets.describeRow("Thumbnails stay put while the mouse is over a client's taskbar preview.");
        try window.bind.toggle(context, ref, "block_taskbar_peek", "Block Taskbar Peek");
    }
    try card.close(context);
}

fn autoMinimize(window: *Window, context: *ui.Frame) !void {
    const ref = window.session.profile().child("auto_minimize");
    const card = try window.widgets.openCard(context, AUTO_MINIMIZE_TITLE, .{});
    window.widgets.describeRow("Minimizes clients that have been in the background for a while.");
    try window.bind.toggle(context, ref, "enabled", "Enable Auto-Minimize");
    const options = try window.widgets.openGroup(context, .src(@src()), ref.get("enabled"));
    window.widgets.describeRow("How long a client waits in the background first.");
    try window.bind.number(context, ref, "delay_ms", "Delay", .{ .shows_seconds = true, .unit = "s" });
    window.widgets.describeRow("Never minimizes the client you were just in.");
    try window.bind.toggle(context, ref, "exempt_last_active_on_focus_loss", "Keep Last-Active Client Visible");
    try options.close(context);
    window.widgets.describeRow("Minimizes each client as it opens, even with Auto-Minimize off.");
    try window.bind.toggle(context, ref, "start_minimized", "Start Clients Minimized");
    try card.close(context);
}

fn scanning(window: *Window, context: *ui.Frame) !void {
    const card = try window.widgets.openCard(context, "Finding Clients", .{});
    window.widgets.describeRow("How often to look for opened or closed clients.");
    try window.bind.number(context, window.session.profile().child("timer"), "scan_interval_ms", "Scan Interval", .{ .shows_seconds = true, .unit = "s" });
    try card.close(context);
}

fn restoring(window: *Window, context: *ui.Frame) !void {
    const card = try window.widgets.openCard(context, "Restore Saved Position", .{ .hint = "Puts each EVE window back where you saved it." });
    const ref = window.session.profile().child("auto_move_position");
    window.widgets.describeRow("Uses each character's position from the Characters tab.");
    try window.bind.toggle(context, ref, "enabled", "On Login");
    window.widgets.describeRow("Also moves clients already logged in when the app starts.");
    try window.bind.toggle(context, ref, "move_on_startup", "On App Startup");
    window.widgets.describeRow("When you switch profile. Applies to every profile.");
    try window.bind.toggle(context, window.session.global(), "move_on_profile_switch", "On Profile Reload");
    window.widgets.describeRow("Also gives the window the size it had when it was saved.");
    try window.bind.toggle(context, ref, "restores_size", "Restore Window Size");
    window.widgets.describeRow("EVE can shift its window while loading. 0 turns this off.");
    const row = try window.widgets.openWrappingBinding(context, .str("knots.client_windows.recheck"), "Check Again");
    window.widgets.useRowPart(lang.text("Recheck Count"));
    try window.bind.unitNumberBox(context, ref, "verify_count", "times", .{ .singular_unit = "time" });
    const interval = try widgets.openInlineGroup(context, .str("knots.client_windows.recheck.interval"), ref.get("verify_count") > 0);
    try context.e(Text{ .selectable = false, .key = .src(@src()), .content = lang.text("every"), .style = &style.muted_text });
    window.widgets.useRowPart(lang.text("Recheck Interval"));
    try window.bind.unitNumberBox(context, ref, "verify_interval_ms", "s", .{ .shows_seconds = true });
    try interval.close(context);
    try row.close(context);
    try card.close(context);
}

fn savedPositions(window: *Window, context: *ui.Frame) !void {
    if (window.client_windows.sources == null or window.client_windows.is_sources_rescan_due) scanSources(window);
    const card = try window.widgets.openCard(context, "Positions", .{});
    const saved_count = savedPositionCount(window);
    window.widgets.describeRowAs(try savedCount(window, context.arena(), saved_count));
    const saved = try window.widgets.openWrappingBinding(context, .str("knots.client_windows.saved"), "Saved Positions");
    try window.widgets.pageLink(context, .src(@src()), .characters);
    if (saved_count == 0) {
        _ = try context.interact(Button{ .key = .src(@src()), .label = lang.text("Clear All"), .disabled = true, .style = &style.disabled_button });
    } else if (try window.widgets.confirmButton(context, .src(@src()), "Clear All", "Confirm", &style.danger_button, &style.confirm_button)) {
        clearAll(window);
    }
    try saved.close(context);

    window.widgets.describeRow("Takes the window's place on screen from an open client, for every character.");
    const copy = try window.widgets.openStackedBinding(context, .str("knots.client_windows.copy"), "Copy a Position to Everyone");
    const source = try sourceSelect(window, context);
    if (try widgets.namedIconButton(context, .src(@src()), .refresh, "Refresh Clients", &style.icon_button)) {
        window.client_windows.is_sources_rescan_due = true;
        context.requestRedraw();
    }
    if (try widgets.glyphButton(context, .src(@src()), .copy, "Copy to All", &style.add_button, source == null)) {
        if (source) |name| setAll(window, name);
    }
    try copy.close(context);
    try card.close(context);
}

/// `saved_count` out of the profile's characters, e.g. "4 of 30 characters", in `arena`.
fn savedCount(window: *Window, arena: std.mem.Allocator, saved_count: usize) ![]const u8 {
    const total = window.session.profile().target.characters.items.len;
    const format = if (total == 1) "{saved} of {total} character" else "{saved} of {total} characters";
    return lang.format(arena, format, .{ .saved = saved_count, .total = total });
}

fn savedPositionCount(window: *Window) usize {
    var count: usize = 0;
    for (window.session.profile().target.characters.items) |character| count += @intFromBool(character.window_position != null);
    return count;
}

fn clearAll(window: *Window) void {
    positions.clearAll(window.session) catch |err| {
        slog.err("Failed to clear all character window positions: {}", .{err});
        window.status.show(.failure, "Failed to save: {err}", .{ .err = err });
        return;
    };
    window.status.show(.success, "Window positions cleared", .{});
}

/// The open client whose position Copy to All copies, or null when none is open.
fn sourceSelect(window: *Window, context: *ui.Frame) !?[]const u8 {
    const sources = if (window.client_windows.sources) |*scan| scan else return null;
    const key: ui.Key = .str("knots.positions.source");
    if (sources.names.len == 0) {
        try context.e(Text{ .selectable = false, .key = key, .content = lang.text("No open EVE clients"), .style = &style.empty_list_text });
        return null;
    }
    const values = try context.arena().alloc(u32, sources.names.len);
    for (values, 0..) |*value, index| value.* = @intCast(index);
    widgets.syncSelect(context, key, sources.selected_index);
    const response = try context.interact(SelectInput(u32){
        .key = key,
        .labels = sources.names,
        .values = values,
        .initial_selected = sources.selected_index,
        .style = &style.select_fill,
        .parts = .{ .popup = &style.select_popup },
    });
    if (response.selected) |selected| sources.selected_index = selected.value;
    const source = sources.selectedName() orelse return null;
    try window.widgets.nameSelect(context, key, source);
    return source;
}

/// Keeps the picked client selected when it's still open.
fn scanSources(window: *Window) void {
    window.client_windows.is_sources_rescan_due = false;
    const scanned = scanOpenClients(window) catch |err| {
        slog.err("Failed to refresh window position source options: {}", .{err});
        return;
    };
    if (window.client_windows.sources) |*sources| sources.arena.deinit();
    window.client_windows.sources = scanned;
}

fn scanOpenClients(window: *Window) !Scan {
    const previous = if (window.client_windows.sources) |*sources| sources.selectedName() else null;
    var arena: std.heap.ArenaAllocator = .init(window.allocator);
    errdefer arena.deinit();
    const names = try positions.openClients(window.session, arena.allocator());
    var selected_index: u32 = 0;
    for (names, 0..) |name, index| {
        if (previous) |was| {
            if (std.mem.eql(u8, was, name)) selected_index = @intCast(index);
        }
    }
    return .{ .arena = arena, .names = names, .selected_index = selected_index };
}

fn setAll(window: *Window, source: []const u8) void {
    positions.setAll(window.session, source) catch |err| {
        slog.err("Failed to set all character window positions: {}", .{err});
        window.status.show(.failure, "Failed to save: {err}", .{ .err = err });
        return;
    };
    window.status.show(.success, "Window position saved", .{});
}
