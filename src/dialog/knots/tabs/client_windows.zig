//! The configuration window's Client Windows tab: how EVE windows animate, minimize, return to their saved positions, sit with the Windows taskbar and keep focus, then, in Advanced Mode, how often and which windows are tracked; main thread only.
const std = @import("std");
const ui = @import("ui");
const taskbar_list = @import("../../../platform/taskbar_list.zig");
const positions = @import("../positions.zig");
const style = @import("../style.zig");
const widgets = @import("../widgets.zig");
const window_filters = @import("window_filters.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");
const log = @import("../../../log.zig");

const Button = ui.component.Button;
const Text = ui.component.Text;
const SelectInput = ui.component.SelectInput;
const Window = window_mod.Window;
const slog = log.Scoped("dialog_knots");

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
    try animation(window, context);
    try autoMinimize(window, context);
    try windowPosition(window, context);
    if (taskbar_list.IS_SUPPORTED) try taskbar(window, context);
    try focusProtection(window, context);
    if (!window.session.global().get("advanced_mode")) return;
    try scanning(window, context);
    try window_filters.show(window, context);
}

fn animation(window: *Window, context: *ui.Frame) !void {
    const section = try window.widgets.openSection(context, "Animation", "How clients minimize and restore as you switch between them.", &style.section);
    try window.bind.segmented(context, window.session.profile().child("interaction"), "animation_style", "Animation Style", &.{ "None", "Original" });
    try window.widgets.hintText(context, .src(@src()), "Original plays Windows' own minimize and restore animation.");
    try section.close(context);
}

fn autoMinimize(window: *Window, context: *ui.Frame) !void {
    const ref = window.session.profile().child("auto_minimize");
    const section = try window.widgets.openSection(context, "Auto-Minimize", "Minimizes EVE clients that have been in the background for a while.", &style.section);
    try window.bind.toggle(context, ref, "enabled", "Enable Auto-Minimize");
    const options = try window.widgets.openGroup(context, .src(@src()), ref.get("enabled"));
    try window.bind.toggle(context, ref, "exempt_last_active_on_focus_loss", "Keep Last-Active Client Visible");
    try window.widgets.hintText(context, .src(@src()), "Never minimizes the client you were just in, even after the delay.");
    try window.bind.number(context, ref, "delay_ms", "Delay", .{ .shows_seconds = true, .unit = "s" });
    try window.widgets.hintText(context, .src(@src()), "How long a client waits in the background before it's minimized.");
    try options.close(context);
    try window.bind.toggle(context, ref, "start_minimized", "Start Clients Minimized");
    try window.widgets.hintText(context, .src(@src()), "Minimizes each client as it opens, even with Auto-Minimize off.");
    try section.close(context);
}

fn taskbar(window: *Window, context: *ui.Frame) !void {
    const section = try window.widgets.openSection(context, "Taskbar", "How the Windows taskbar behaves around clients.", &style.section);
    const ref = window.session.profile().child("interaction");
    try window.bind.toggle(context, ref, "hide_taskbar_over_clients", "Hide Taskbar Over Clients");
    try window.widgets.hintText(context, .src(@src()), "Puts the taskbar behind the active client, even one smaller than the screen.");
    try window.bind.toggle(context, ref, "block_taskbar_peek", "Block Taskbar Peek");
    try window.widgets.hintText(context, .src(@src()), "Stops thumbnails from disappearing behind a client while the mouse is over its taskbar preview. The small previews still work.");
    try section.close(context);
}

fn focusProtection(window: *Window, context: *ui.Frame) !void {
    const section = try window.widgets.openSection(context, "Focus", "Whether other programs can take focus from a client you switch to.", &style.section);
    try window.bind.toggle(context, window.session.profile().child("interaction"), "block_focus_stealing", "Block Focus Stealing");
    try window.widgets.hintText(context, .src(@src()), "Keeps a client you switch to in front until you click elsewhere or press Alt.");
    try section.close(context);
}

fn scanning(window: *Window, context: *ui.Frame) !void {
    const section = try window.widgets.openSection(context, "Scanning", "How often to check for new EVE windows.", &style.section);
    try window.bind.number(context, window.session.profile().child("timer"), "scan_interval_ms", "Scan Interval", .{ .shows_seconds = true, .unit = "s" });
    try window.widgets.hintText(context, .src(@src()), "How often to look for opened or closed clients.");
    try section.close(context);
}

fn windowPosition(window: *Window, context: *ui.Frame) !void {
    const section = try window.widgets.openSection(context, "Window Position", "Saves each character's EVE window position and puts the window back there.", &style.section);
    const ref = window.session.profile().child("auto_move_position");
    try window.bind.toggle(context, ref, "enabled", "Restore Saved Position on Login");
    try window.widgets.hintText(context, .src(@src()), "Uses each character's window position from the Characters tab.");
    try window.bind.toggle(context, ref, "move_on_startup", "Restore Saved Position on App Startup");
    try window.widgets.hintText(context, .src(@src()), "Also moves clients already logged in when the app starts.");
    try window.bind.toggle(context, window.session.global(), "move_on_profile_switch", "Restore Saved Position on Profile Reload");
    try window.widgets.hintText(context, .src(@src()), "Moves clients to the new profile's saved positions when you switch profile; applies to every profile.");
    try window.bind.toggle(context, ref, "restores_size", "Restore Window Size");
    try window.widgets.hintText(context, .src(@src()), "Each move also gives the window the size it had when its position was saved.");
    try window.bind.number(context, ref, "verify_count", "Recheck Count", .{ .unit = "times", .singular_unit = "time" });
    try window.widgets.hintText(context, .src(@src()), "How many times to check again; 0 turns this off.");
    const rechecks = try window.widgets.openGroup(context, .src(@src()), ref.get("verify_count") > 0);
    try window.bind.number(context, ref, "verify_interval_ms", "Recheck Interval", .{ .shows_seconds = true, .unit = "s" });
    try window.widgets.hintText(context, .src(@src()), "EVE can shift its window while loading, so it's checked again this often.");
    try rechecks.close(context);

    if (window.client_windows.sources == null or window.client_windows.is_sources_rescan_due) scanSources(window);
    const set_all = try window.widgets.openBinding(context, .src(@src()), "Copy Position From");
    const source = try sourceSelect(window, context);
    if (try widgets.glyphButton(context, .src(@src()), .refresh, "", &style.icon_button, false)) {
        window.client_windows.is_sources_rescan_due = true;
        context.requestRedraw();
    }
    const paired_width = try pairedButtonWidth(context);
    const set_all_style = try widgets.withWidth(context, if (source == null) &style.paired_disabled_button else &style.paired_button, paired_width);
    if ((try context.interact(Button{ .key = .src(@src()), .label = lang.text("Copy to All"), .disabled = source == null, .style = set_all_style })).clicked) {
        if (source) |name| setAll(window, name);
    }
    try set_all.close(context);
    try window.widgets.hintText(context, .src(@src()), "Copies that window's position to every character.");
    const clear_all = try window.widgets.openBinding(context, .src(@src()), "Saved Positions");
    const saved_count = savedPositionCount(window);
    try savedCount(window, context, saved_count);
    if (try widgets.link(context, .src(@src()), lang.text("Go to Characters"))) window.widgets.requestTab(context, .characters);
    if (saved_count == 0) {
        _ = try context.interact(Button{ .key = .src(@src()), .label = lang.text("Clear All"), .disabled = true, .style = try widgets.withWidth(context, &style.paired_disabled_button, paired_width) });
    } else {
        const clear_style = try widgets.withWidth(context, &style.paired_danger_button, paired_width);
        const confirm_style = try widgets.withWidth(context, &style.paired_confirm_button, paired_width);
        if (try window.widgets.confirmButton(context, .src(@src()), "Clear All", "Confirm", clear_style, confirm_style)) clearAll(window);
    }
    try clear_all.close(context);
    try window.widgets.hintText(context, .src(@src()), "Each character's position is saved on the Characters tab. Clear All removes them all.");
    try section.close(context);
}

/// `saved_count` out of the profile's characters, e.g. "4 of 30 characters".
fn savedCount(window: *Window, context: *ui.Frame, saved_count: usize) !void {
    const total = window.session.profile().target.characters.items.len;
    const format = if (total == 1) "{saved} of {total} character" else "{saved} of {total} characters";
    const shown = try lang.format(context.arena(), format, .{ .saved = saved_count, .total = total });
    try context.e(Text{ .selectable = false, .key = .src(@src()), .content = shown, .style = &style.muted_text });
}

fn savedPositionCount(window: *Window) usize {
    var count: usize = 0;
    for (window.session.profile().target.characters.items) |character| count += @intFromBool(character.window_position != null);
    return count;
}

/// Copy to All, Clear All and Confirm share the widest label's width, at least style.PAIRED_BUTTON_WIDTH.
fn pairedButtonWidth(context: *ui.Frame) !f32 {
    const padding = comptime style.plain_button.padding.?;
    const border_width = comptime style.plain_button.border_width.?.max();
    var widest: f32 = 0;
    for ([_][]const u8{ "Copy to All", "Clear All", "Confirm" }) |label| {
        widest = @max(widest, try widgets.textWidth(context, lang.text(label), &style.button_text));
    }
    return @max(style.PAIRED_BUTTON_WIDTH, @ceil(padding.left() + widest + padding.right() + 2 * border_width));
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
        try context.e(Text{ .selectable = false, .key = key, .content = lang.text("No open EVE clients"), .style = &style.muted_text });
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
        .style = try widgets.fittedSelect(context, sources.names),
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
