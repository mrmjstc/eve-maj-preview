//! The configuration window's Overview tab: what needs attention and what's left to set up, then which features are on, the hotkey groups and the screen, fewer of each in Simple Mode; main thread only.
const std = @import("std");
const ui = @import("ui");
const config = @import("../../../config.zig");
const hotkey = @import("../hotkey.zig");
const positions = @import("../positions.zig");
const style = @import("../style.zig");
const widgets = @import("../widgets.zig");
const glyphs = @import("../glyphs.zig");
const chatlog = @import("chatlog.zig");
const client_list = @import("client_list.zig");
const client_windows = @import("client_windows.zig");
const hotkey_groups = @import("hotkey_groups.zig");
const intel = @import("intel.zig");
const performance = @import("performance.zig");
const setup = @import("../setup.zig");
const import_dialog = @import("../import_dialog.zig");
const your_screen = @import("your_screen.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");

const Rect = ui.component.Rect;
const Text = ui.component.Text;
const Button = ui.component.Button;
const Canvas = ui.component.Canvas;
const ViewMode = @FieldType(config.Display, "view_mode");
const Window = window_mod.Window;

/// More groups are counted rather than listed, so the tab fits the window without scrolling.
const MAX_GROUPS_SHOWN = 3;
/// Keeps each face's key apart from the next group's.
const MAX_FACES_SHOWN = 32;

const Step = struct {
    title: []const u8,
    hint: []const u8,
    /// Where its Set Up opens setup.
    target: setup.Step,
    is_done: bool,
};

/// Which of the two ways of showing clients are on, which together pick a ViewMode.
const Shown = struct { shows_thumbnails: bool, shows_list: bool };

/// A feature's on/off, as What's On flips it.
const Feature = enum {
    thumbnails,
    client_list,
    map,
    intel,
    alerts,
    alert_history,
    log_monitoring,
    auto_minimize,
    cpu_priority,

    fn label(self: Feature) []const u8 {
        return switch (self) {
            .thumbnails => "Thumbnails",
            .client_list => "Client List",
            .map => "Map",
            .intel => "Intel Panel",
            .alerts => "Alerts",
            .alert_history => "Alert History",
            .log_monitoring => "Log Monitoring",
            .auto_minimize => "Auto-Minimize",
            .cpu_priority => "CPU Priority",
        };
    }

    fn hint(self: Feature) []const u8 {
        return switch (self) {
            .thumbnails => "A picture of each client, wherever you put it.",
            .client_list => "A compact panel of client names.",
            .map => "Your regions, with gates, kills and who's there.",
            .intel => "Reports from your intel channels, nearest first.",
            .alerts => "Fleet invites, damage taken, full holds and more.",
            .alert_history => "A panel of the alerts you've had.",
            .log_monitoring => "Reads EVE's logs. Systems, rates and most alerts need it.",
            .auto_minimize => "Minimizes clients left in the background.",
            .cpu_priority => "Gives the client you're in more of the PC.",
        };
    }

    /// Its tab's own where it has one.
    fn glyph(self: Feature) glyphs.Glyph {
        return switch (self) {
            .thumbnails => .thumbnail,
            .client_list => .list,
            .map => .map,
            .intel => .eye,
            .alerts => .bell,
            .alert_history => .clock,
            .log_monitoring => .speech,
            .auto_minimize => .open_window,
            .cpu_priority => .bolt,
        };
    }

    /// Offered in Simple Mode too, which turns the rest off.
    fn isSimple(self: Feature) bool {
        return switch (self) {
            .thumbnails, .client_list => true,
            .map, .intel, .alerts, .alert_history, .log_monitoring, .auto_minimize, .cpu_priority => false,
        };
    }

    fn home(self: Feature) widgets.Place {
        return switch (self) {
            .thumbnails => .{ .page = .appearance },
            .client_list => client_list.PLACE,
            .map => .{ .page = .map_panel },
            .intel => intel.PANEL_PLACE,
            .alerts => .{ .page = .notifications },
            .alert_history => .{ .page = .notification_history },
            .log_monitoring => chatlog.PLACE,
            .auto_minimize => client_windows.AUTO_MINIMIZE_PLACE,
            .cpu_priority => performance.CPU_PRIORITY_PLACE,
        };
    }
};

pub fn show(window: *Window, context: *ui.Frame) !void {
    const is_simple_mode = window.session.global().get("simple_mode");
    // Setup turns on Log Monitoring and its overlays, which Simple Mode ignores.
    const is_first_run = !is_simple_mode and !isSetUp(window.session.profile().target);
    try needsAttention(window, context, !is_simple_mode and !is_first_run);
    var columns = try window.widgets.openColumns(context, .src(@src()));
    if (is_first_run) {
        try gettingStarted(window, context);
        try comingFromAnotherTool(window, context);
        try columns.next(context);
        try whatsOn(window, context, is_simple_mode);
        // Empty, it would only repeat Get Started's second step.
        if (window.session.profile().target.hotkey_groups.items.len > 0) try yourGroups(window, context);
    } else {
        try whatsOn(window, context, is_simple_mode);
        try columns.next(context);
        try yourGroups(window, context);
        // Simple Mode has no panels, and no Placement tab to change the thumbnails' places on.
        if (!is_simple_mode) try your_screen.show(window, context);
    }
    try columns.close(context);
}

fn gettingStarted(window: *Window, context: *ui.Frame) !void {
    const profile = window.session.profile().target;
    const steps = [_]Step{
        .{ .title = "Turn On Log Monitoring", .hint = "Shows each character's system, and alerts you to fleet invites, damage and more. It only reads files on this PC.", .target = .log_monitoring, .is_done = window.session.global().target.chatlog.enabled },
        .{ .title = "Make a Hotkey Group", .hint = "List the characters you play together and give them one key, so each press brings the next one forward.", .target = .hotkey_group, .is_done = hasCyclingGroup(profile) },
        .{ .title = "Place Your Thumbnails", .hint = "Drag each one where you want it, or draw an area and have them arranged for you.", .target = .placement, .is_done = setup.isPlaced(profile) },
    };
    const card = try window.widgets.openCard(context, "Get Started", .{ .hint = "Three steps to switching with one key." });
    for (steps, 0..) |step, index| try stepRow(window, context, step, index);
    const row = try window.widgets.openRow(context, .src(@src()));
    try context.e(Rect{ .key = .src(@src()), .style = &style.spacer });
    const is_clicked = (try context.interact(Button{ .key = .src(@src()), .label = lang.text("Walk Me Through It"), .style = &style.primary_button })).clicked;
    try row.close(context);
    if (is_clicked) setup.open(window, .welcome);
    try card.close(context);
}

fn stepRow(window: *Window, context: *ui.Frame, step: Step, index: usize) !void {
    const key = ui.Key.str("knots.overview.step").indexed(index);
    const row = try window.widgets.openRow(context, key);
    const mark = Rect{ .key = key.indexed(1), .style = if (step.is_done) &style.overview_step_done else &style.overview_step };
    _ = try mark.open(context);
    if (step.is_done) {
        try context.e(Canvas{ .key = key.indexed(2), .commands = try glyphs.commands(context.arena(), .check, glyphs.TAB_SIZE, style.SUCCESS.value), .style = &style.tab_glyph });
    } else {
        try context.e(Text{ .selectable = false, .key = key.indexed(2), .content = try context.arena().print("{d}", .{index + 1}), .style = &style.overview_step_number });
    }
    try mark.close(context);
    const text = Rect{ .key = key.indexed(3), .style = &style.overview_step_text };
    _ = try text.open(context);
    const title = lang.text(step.title);
    try context.e(Text{ .selectable = false, .key = key.indexed(4), .content = title, .style = &style.overview_step_title });
    try context.e(Text{ .selectable = false, .key = key.indexed(5), .content = lang.text(step.hint), .style = &style.row_hint });
    try text.close(context);
    var is_clicked = false;
    if (!step.is_done) {
        const label = lang.text("Set Up");
        const button = key.indexed(6);
        is_clicked = (try context.interact(Button{ .key = button, .label = label, .style = &style.plain_button })).clicked;
        const previous = window.widgets.useControlName(title);
        try context.ui().setAccessibilityName(button.hash(), try window.widgets.rowAction(context, label));
        _ = window.widgets.useControlName(previous);
    }
    try row.close(context);
    if (is_clicked) setup.open(window, step.target);
}

fn comingFromAnotherTool(window: *Window, context: *ui.Frame) !void {
    const card = try window.widgets.openCard(context, "Coming From Another Tool?", .{});
    window.widgets.describeRow("From EVE-O Preview, EVE-X Preview, EVE-APM or an EVE-Maj profile. You choose what to bring.");
    const row = try window.widgets.openBinding(context, .src(@src()), "Import Your Settings");
    const is_clicked = try widgets.glyphButton(context, .src(@src()), .import, "Import Settings", &style.add_button, false);
    try row.close(context);
    if (is_clicked) import_dialog.open(window);
    try card.close(context);
}

/// Log Monitoring doesn't count: once Get Started's other steps are done, a notice is what asks for it.
fn isSetUp(profile: *const config.Config) bool {
    return hasCyclingGroup(profile) and (setup.isPlaced(profile) or !profile.display.view_mode.showsThumbnails());
}

/// Notices for what won't work as it's set up, alerts without logs only when `checks_logs`.
fn needsAttention(window: *Window, context: *ui.Frame, checks_logs: bool) !void {
    const arena = context.arena();
    const conflicts = try hotkey.findConflicts(window.session, arena);
    if (conflicts.len > 0) {
        var key_name: std.Io.Writer.Allocating = .init(arena);
        try hotkey.writeCombos(&key_name.writer, conflicts[0..1]);
        var holders: std.Io.Writer.Allocating = .init(arena);
        try hotkey.writeHolders(window.session, arena, &holders.writer, conflicts[0]);
        const content = try lang.format(arena, "{key} is used by {holders}, so changes can't be saved until one is changed.", .{ .key = key_name.written(), .holders = holders.written() });
        try window.widgets.noticeWithButton(context, .src(@src()), content, "Go to Hotkeys", .{ .page = .hotkeys });
    }
    if (checks_logs and window.session.profile().target.notifications.enabled and !window.session.global().target.chatlog.enabled) {
        try window.widgets.noticeWithButton(context, .src(@src()), "Alerts are on, but Log Monitoring is off, so game events can't alert you.", "Go to Log Monitoring", chatlog.PLACE);
    }
}

fn yourGroups(window: *Window, context: *ui.Frame) !void {
    const groups = window.session.profile().target.hotkey_groups.items;
    const card = try window.widgets.openCard(context, "Your Groups", .{ .link = .{ .page = .hotkey_groups } });
    if (groups.len == 0) {
        const row = try window.widgets.openRow(context, .src(@src()));
        try context.e(Text{ .selectable = false, .key = .src(@src()), .content = lang.text("No hotkey groups yet. A group and a Cycle Forward key is how most players switch clients."), .style = &style.overview_empty_text });
        const is_clicked = (try context.interact(Button{ .key = .src(@src()), .label = lang.text("Make a Group"), .style = &style.plain_button })).clicked;
        try row.close(context);
        if (is_clicked) window.widgets.requestPlace(context, .{ .page = .hotkey_groups });
        return card.close(context);
    }
    const logged_in_names = try positions.openClients(window.session, context.arena());
    for (groups[0..@min(groups.len, MAX_GROUPS_SHOWN)], 0..) |*group, index| {
        if (try groupRow(window, context, group, index, logged_in_names)) {
            window.kept.hotkey_groups.selected.index = index;
            window.widgets.requestPlace(context, .{ .page = .hotkey_groups });
        }
    }
    if (groups.len > MAX_GROUPS_SHOWN) {
        const row = try window.widgets.openRow(context, .src(@src()));
        const more = try lang.format(context.arena(), "{n} more on Hotkey Groups", .{ .n = groups.len - MAX_GROUPS_SHOWN });
        if (try widgets.link(context, .src(@src()), more)) window.widgets.requestPlace(context, .{ .page = .hotkey_groups });
        try row.close(context);
    }
    try card.close(context);
}

/// Returns whether the row was clicked; `logged_in_names` borrows from positions.openClients.
fn groupRow(window: *Window, context: *ui.Frame, group: *const config.HotkeyGroup, index: usize, logged_in_names: []const []const u8) !bool {
    const arena = context.arena();
    const key = ui.Key.str("knots.overview.group").indexed(index);
    const row = try window.widgets.openRow(context, key);
    if (window.widgets.isRowLit()) context.ui().requestCursor(.pointer);
    const name = if (group.name.len > 0) group.name else try lang.format(arena, hotkey_groups.UNNAMED_GROUP_FORMAT, .{ .n = index + 1 });
    const names = Rect{ .key = key.indexed(1), .style = &style.overview_group_names };
    _ = try names.open(context);
    const shown_name = try widgets.fittedText(context, name, &style.overview_group_name, style.OVERVIEW_GROUP_NAMES_WIDTH);
    try context.e(Text{ .selectable = false, .key = key.indexed(2), .content = shown_name, .style = &style.overview_group_name });
    const members = group.characters.items;
    var logged_in_count: usize = 0;
    for (members) |member| logged_in_count += @intFromBool(positions.isListed(logged_in_names, member));
    const count_text = try lang.format(arena, "{online} of {total} logged in", .{ .online = logged_in_count, .total = members.len });
    try context.e(Text{ .selectable = false, .key = key.indexed(3), .content = count_text, .style = &style.overview_group_count });
    try names.close(context);
    try groupFaces(window, context, key.indexed(4), members, logged_in_names);

    if (group.backward_key.isEmpty() and group.forward_key.isEmpty()) {
        try context.e(Text{ .selectable = false, .key = key.indexed(5), .content = lang.text("No keys yet"), .style = &style.muted_text });
    } else {
        // Half each, past their names and the faces' least.
        const room = (widgets.measuredBox(context.ui(), key).w() - style.OVERVIEW_GROUP_KEYS_MARGIN) / 2;
        try groupKey(context, key.indexed(5), "Back", group.backward_key, room);
        try groupKey(context, key.indexed(6), "Forward", group.forward_key, room);
    }
    try row.close(context);
    return row.is_clicked;
}

/// As many of `members` as fit between the group's name and its keys, then how many more there are.
fn groupFaces(window: *Window, context: *ui.Frame, key: ui.Key, members: []const []const u8, logged_in_names: []const []const u8) !void {
    const arena = context.arena();
    const ui_state = context.ui();
    const faces = Rect{ .key = key, .style = &style.overview_faces };
    // Unmeasured, it shows none for a frame.
    if (ui_state.state.get(.measured, key.hash()) == null) context.requestRedraw();
    _ = try ui_state.state.getOrCreate(.measured, ui_state.allocator, key.hash());
    _ = try faces.open(context);
    const gap = comptime style.overview_faces.gap.?;
    const slot_count: usize = @trunc((widgets.measuredBox(ui_state, key).w() + gap) / (style.OVERVIEW_FACE_SIZE + gap));
    // The last slot counts the members there's no room for.
    const shown_count = @min(MAX_FACES_SHOWN, if (members.len <= slot_count) members.len else slot_count -| 1);
    for (members[0..shown_count], 0..) |member, member_index| {
        const face_key = key.indexed(member_index + 1);
        const box = Rect{ .key = face_key, .style = &style.overview_face_box };
        _ = try box.open(context);
        const face = window.host.portraits.image(arena, face_key.indexed(1), member, &style.overview_face) orelse
            window.images.image(.default_portrait, face_key.indexed(2), &style.overview_face);
        if (face) |image| try context.e(image);
        if (positions.isListed(logged_in_names, member)) try context.e(Rect{ .key = face_key.indexed(3), .style = &style.overview_face_ring });
        try box.close(context);
    }
    if (slot_count > 0 and shown_count < members.len) {
        try context.e(Text{ .selectable = false, .key = key.indexed(0), .content = try arena.print("+{d}", .{members.len - shown_count}), .style = &style.overview_group_count });
    }
    try faces.close(context);
}

/// A cycle key after its name, or nothing while it isn't set.
fn groupKey(context: *ui.Frame, key: ui.Key, label: []const u8, keys: config.KeyList, room: f32) !void {
    if (keys.isEmpty()) return;
    const labelled = Rect{ .key = key, .style = &style.overview_group_key };
    _ = try labelled.open(context);
    try context.e(Text{ .selectable = false, .key = key.indexed(1), .content = lang.text(label), .style = &style.muted_text });
    try hotkey.showCombo(context, key.indexed(2), keys.slice()[0], room);
    try labelled.close(context);
}

fn whatsOn(window: *Window, context: *ui.Frame, is_simple_mode: bool) !void {
    const card = try window.widgets.openCard(context, "What's On", .{});
    for (std.enums.values(Feature)) |feature| {
        if (feature == .cpu_priority and !performance.HAS_CPU_PRIORITY) continue;
        if (is_simple_mode and !feature.isSimple()) continue;
        var is_on = isOn(window, feature);
        const key = ui.Key.str("knots.overview.feature").indexed(@backingInt(feature));
        window.widgets.markRow(feature.glyph());
        window.widgets.describeRow(feature.hint());
        const flipped = try window.widgets.switchRowWithLink(context, key, feature.label(), "Settings \u{203A}", &is_on);
        if (flipped.is_flipped) setOn(window, feature, is_on);
        if (flipped.is_action_clicked) window.widgets.requestPlace(context, feature.home());
    }
    try card.close(context);
}

fn isOn(window: *Window, feature: Feature) bool {
    const global = window.session.global().target;
    const profile = window.session.profile().target;
    const view_mode = profile.display.view_mode;
    return switch (feature) {
        .thumbnails => view_mode.showsThumbnails(),
        .client_list => view_mode.showsClientList(),
        .map => profile.map_panel.show,
        .intel => profile.intel_panel.show,
        .alerts => profile.notifications.enabled,
        .alert_history => profile.history_panel.show,
        .log_monitoring => global.chatlog.enabled,
        .auto_minimize => profile.auto_minimize.enabled,
        .cpu_priority => global.cpu_priority.raise_focused_client or global.cpu_priority.lower_background_clients,
    };
}

fn setOn(window: *Window, feature: Feature, is_on: bool) void {
    const global = window.session.global();
    const profile = window.session.profile();
    switch (feature) {
        .thumbnails => profile.child("display").set("view_mode", viewMode(.{ .shows_thumbnails = is_on, .shows_list = isOn(window, .client_list) })),
        .client_list => profile.child("display").set("view_mode", viewMode(.{ .shows_thumbnails = isOn(window, .thumbnails), .shows_list = is_on })),
        .map => profile.child("map_panel").set("show", is_on),
        .intel => profile.child("intel_panel").set("show", is_on),
        .alerts => profile.child("notifications").set("enabled", is_on),
        .alert_history => profile.child("history_panel").set("show", is_on),
        .log_monitoring => global.child("chatlog").set("enabled", is_on),
        .auto_minimize => profile.child("auto_minimize").set("enabled", is_on),
        // On turns on both halves, as most players want; Efficiency Mode is left to the Performance tab.
        .cpu_priority => {
            const priority = global.child("cpu_priority");
            priority.set("raise_focused_client", is_on);
            priority.set("lower_background_clients", is_on);
            if (!is_on) priority.set("background_efficiency_mode", false);
        },
    }
}

fn viewMode(shown: Shown) ViewMode {
    if (shown.shows_thumbnails and shown.shows_list) return .thumbnails_and_list;
    if (shown.shows_thumbnails) return .thumbnails;
    if (shown.shows_list) return .client_list;
    return .nothing;
}

fn hasCyclingGroup(profile: *const config.Config) bool {
    for (profile.hotkey_groups.items) |group| {
        if (!group.forward_key.isEmpty()) return true;
    }
    return false;
}
