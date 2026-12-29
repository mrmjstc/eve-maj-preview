//! The configuration window's Overview tab: what's left to set up, what needs attention, the hotkey groups and which features are on, fewer of each in Simple Mode; main thread only.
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
const tab = @import("../tab.zig");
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
/// Faces after these are left out, so a big group's row doesn't wrap.
const MAX_FACES_SHOWN = 6;

const Step = struct {
    label: []const u8,
    /// Says what's missing while the step isn't done.
    missing: []const u8,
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
    log_monitoring,
    map,
    intel,
    alerts,
    auto_minimize,
    cpu_priority,

    fn label(self: Feature) []const u8 {
        return switch (self) {
            .thumbnails => "Thumbnails",
            .client_list => "Client List",
            .log_monitoring => "Log Monitoring",
            .map => "Map",
            .intel => "Intel Panel",
            .alerts => "Alerts",
            .auto_minimize => "Auto-Minimize",
            .cpu_priority => "CPU Priority",
        };
    }

    /// Offered in Simple Mode too, which turns the rest off.
    fn isSimple(self: Feature) bool {
        return switch (self) {
            .thumbnails, .client_list => true,
            .log_monitoring, .map, .intel, .alerts, .auto_minimize, .cpu_priority => false,
        };
    }

    fn home(self: Feature) widgets.Place {
        return switch (self) {
            .thumbnails => .{ .tab = .appearance },
            .client_list => client_list.PLACE,
            .log_monitoring => chatlog.PLACE,
            .map => .{ .tab = .map_panel },
            .intel => intel.PANEL_PLACE,
            .alerts => .{ .tab = .notifications },
            .auto_minimize => client_windows.AUTO_MINIMIZE_PLACE,
            .cpu_priority => performance.CPU_PRIORITY_PLACE,
        };
    }
};

pub fn show(window: *Window, context: *ui.Frame) !void {
    const is_simple_mode = window.session.global().get("simple_mode");
    // Setup turns on Log Monitoring and its overlays, which Simple Mode ignores.
    if (!is_simple_mode) try gettingStarted(window, context);
    try needsAttention(window, context, is_simple_mode);
    try yourGroups(window, context);
    try whatsOn(window, context, is_simple_mode);
}

/// Left out once the profile is set up.
fn gettingStarted(window: *Window, context: *ui.Frame) !void {
    const profile = window.session.profile().target;
    if (isSetUp(profile)) return;
    const steps = [_]Step{
        .{ .label = "Turn On Log Monitoring", .missing = "No system names or game alerts yet", .target = .log_monitoring, .is_done = window.session.global().target.chatlog.enabled },
        .{ .label = "Make a Hotkey Group", .missing = "No group with a Cycle Forward key yet", .target = .hotkey_group, .is_done = hasCyclingGroup(profile) },
        .{ .label = "Place Your Thumbnails", .missing = "Drag one where you want it, or use Thumbnail Spaces", .target = .placement, .is_done = setup.isPlaced(profile) },
    };

    const section = try window.widgets.openSection(context, "Get Started", "Each step ticks itself off once it's set up.", &style.section);
    const intro = try window.widgets.openRow(context, .src(@src()));
    try context.e(Text{ .selectable = false, .key = .src(@src()), .content = lang.text("New here? Setup walks you through the basics in four steps."), .style = &style.overview_empty_text });
    const is_setup_clicked = (try context.interact(Button{ .key = .src(@src()), .label = lang.text("Start Setup"), .style = &style.primary_button })).clicked;
    try intro.close(context);
    if (is_setup_clicked) setup.open(window, .welcome);
    for (steps, 0..) |step, index| {
        const key = ui.Key.str("knots.overview.step").indexed(index);
        const row = try window.widgets.openRow(context, key);
        const glyph_box = Rect{ .key = key.indexed(1), .style = &style.overview_step_box };
        _ = try glyph_box.open(context);
        if (step.is_done) {
            try context.e(Canvas{ .key = key.indexed(2), .commands = try glyphs.commands(context.arena(), .check, style.OVERVIEW_STEP_SIZE, style.SUCCESS.value), .style = &style.overview_step_box });
        } else {
            try context.e(Rect{ .key = key.indexed(2), .style = &style.overview_step_ring });
        }
        try glyph_box.close(context);
        try context.e(Text{ .selectable = false, .key = key.indexed(3), .content = lang.text(step.label), .style = &style.overview_step_label });
        try context.e(Text{ .selectable = false, .key = key.indexed(4), .content = lang.text(if (step.is_done) "Done" else step.missing), .style = &style.overview_step_detail });
        const is_clicked = !step.is_done and (try context.interact(Button{ .key = key.indexed(5), .label = lang.text("Set Up"), .style = &style.plain_button })).clicked;
        try row.close(context);
        if (is_clicked) setup.open(window, step.target);
    }
    try section.close(context);
}

/// Log Monitoring doesn't count: once Get Started's other steps are done, Needs Attention is what asks for it.
fn isSetUp(profile: *const config.Config) bool {
    return hasCyclingGroup(profile) and setup.isPlaced(profile);
}

/// Left out while nothing does.
fn needsAttention(window: *Window, context: *ui.Frame, is_simple_mode: bool) !void {
    const arena = context.arena();
    const profile = window.session.profile().target;
    const conflicts = try hotkey.findConflicts(window.session, arena);
    const has_alerts_without_logs = !is_simple_mode and isSetUp(profile) and profile.notifications.enabled and !window.session.global().target.chatlog.enabled;
    if (conflicts.len == 0 and !has_alerts_without_logs) return;

    const section = try window.widgets.openSection(context, "Needs Attention", "", &style.section);
    if (conflicts.len > 0) {
        var key_name: std.Io.Writer.Allocating = .init(arena);
        try hotkey.writeCombos(&key_name.writer, conflicts[0..1]);
        var holders: std.Io.Writer.Allocating = .init(arena);
        try hotkey.writeHolders(window.session, arena, &holders.writer, conflicts[0]);
        const content = try lang.format(arena, "{key} is used by {holders}, so changes can't be saved until one is changed.", .{ .key = key_name.written(), .holders = holders.written() });
        try window.widgets.noticeWithButton(context, .src(@src()), content, "Go to Hotkeys", .{ .tab = .hotkeys });
    }
    if (has_alerts_without_logs) {
        try window.widgets.noticeWithButton(context, .src(@src()), "Alerts are on, but Log Monitoring is off, so game events can't alert you.", "Go to Log Monitoring", chatlog.PLACE);
    }
    try section.close(context);
}

fn yourGroups(window: *Window, context: *ui.Frame) !void {
    const groups = window.session.profile().target.hotkey_groups.items;
    const section = try window.widgets.openSection(context, "Your Groups", "Characters you cycle through with a key. Click one to edit it.", &style.section);
    if (groups.len == 0) {
        const row = try window.widgets.openRow(context, .src(@src()));
        try context.e(Text{ .selectable = false, .key = .src(@src()), .content = lang.text("No hotkey groups yet. A group and a Cycle Forward key is how most players switch clients."), .style = &style.overview_empty_text });
        const is_clicked = (try context.interact(Button{ .key = .src(@src()), .label = lang.text("Make a Group"), .style = &style.plain_button })).clicked;
        try row.close(context);
        if (is_clicked) window.widgets.requestPlace(context, .{ .tab = .hotkey_groups });
        return section.close(context);
    }
    const logged_in_names = try positions.openClients(window.session, context.arena());
    for (groups[0..@min(groups.len, MAX_GROUPS_SHOWN)], 0..) |group, index| {
        if (try groupRow(window, context, &group, index, logged_in_names)) {
            window.kept.hotkey_groups.selected.index = index;
            window.widgets.requestPlace(context, .{ .tab = .hotkey_groups });
        }
    }
    if (groups.len > MAX_GROUPS_SHOWN) {
        const more = try lang.format(context.arena(), "{n} more on Hotkey Groups", .{ .n = groups.len - MAX_GROUPS_SHOWN });
        const inset = Rect{ .key = .src(@src()), .style = &style.inset_column };
        _ = try inset.open(context);
        if (try widgets.link(context, .src(@src()), more)) window.widgets.requestPlace(context, .{ .tab = .hotkey_groups });
        try inset.close(context);
    }
    try section.close(context);
}

/// Returns whether the row was clicked; `logged_in_names` borrows from positions.openClients.
fn groupRow(window: *Window, context: *ui.Frame, group: *const config.HotkeyGroup, index: usize, logged_in_names: []const []const u8) !bool {
    const arena = context.arena();
    const key = ui.Key.str("knots.overview.group").indexed(index);
    const row = try window.widgets.openRow(context, key);
    const name = if (group.name.len > 0) group.name else try lang.format(arena, hotkey_groups.UNNAMED_GROUP_FORMAT, .{ .n = index + 1 });
    const names = Rect{ .key = key.indexed(1), .style = &style.overview_group_names };
    _ = try names.open(context);
    try context.e(Text{ .selectable = false, .key = key.indexed(2), .content = name, .style = &style.overview_group_name });
    var logged_in_count: usize = 0;
    for (group.characters.items) |member| logged_in_count += @intFromBool(positions.isListed(logged_in_names, member));
    const count_text = try lang.format(arena, "{online} of {total} logged in", .{ .online = logged_in_count, .total = group.characters.items.len });
    try context.e(Text{ .selectable = false, .key = key.indexed(3), .content = count_text, .style = &style.overview_step_detail });
    try names.close(context);

    const faces = Rect{ .key = key.indexed(4), .style = &style.overview_faces };
    _ = try faces.open(context);
    const members = group.characters.items;
    for (members[0..@min(members.len, MAX_FACES_SHOWN)], 0..) |member, member_index| {
        const face_key = ui.Key.str("knots.overview.face").indexed(index * MAX_FACES_SHOWN + member_index);
        const face = window.host.portraits.image(arena, face_key, member, &style.overview_face) orelse
            window.images.image(.default_portrait, face_key.indexed(1), &style.overview_face);
        if (face) |image| try context.e(image);
    }
    try faces.close(context);

    if (!group.forward_key.isEmpty()) {
        try hotkey.showCombo(context, key.indexed(5), group.forward_key.slice()[0]);
    } else {
        try context.e(Text{ .selectable = false, .key = key.indexed(5), .content = lang.text("Not set"), .style = &style.overview_step_detail });
    }
    try row.close(context);
    return row.is_clicked;
}

fn whatsOn(window: *Window, context: *ui.Frame, is_simple_mode: bool) !void {
    const section = try window.widgets.openSection(context, "What's On", "Turn a feature on or off here; its settings are on its own tab.", &style.section);
    const mode_key: ui.Key = .str("knots.overview.mode");
    const mode = try window.widgets.openBinding(context, mode_key, "Settings Mode");
    if (try window.widgets.segmented(context, mode_key.indexed(2), &tab.MODE_LABELS, @intFromBool(!is_simple_mode))) |picked| {
        window.session.global().set("simple_mode", picked == 0);
    }
    try mode.close(context);
    for (std.enums.values(Feature)) |feature| {
        if (feature == .cpu_priority and !performance.HAS_CPU_PRIORITY) continue;
        if (is_simple_mode and !feature.isSimple()) continue;
        var is_on = isOn(window, feature);
        const key = ui.Key.str("knots.overview.feature").indexed(@backingInt(feature));
        const tab_name = try context.arena().print("{s} \u{203A}", .{lang.text(feature.home().tab.label())});
        const flipped = try window.widgets.switchRowWithLink(context, key, feature.label(), tab_name, &is_on);
        if (flipped.is_flipped) setOn(window, feature, is_on);
        if (flipped.is_action_clicked) window.widgets.requestPlace(context, feature.home());
    }
    try section.close(context);
}

fn isOn(window: *Window, feature: Feature) bool {
    const global = window.session.global().target;
    const profile = window.session.profile().target;
    const view_mode = profile.display.view_mode;
    return switch (feature) {
        .thumbnails => view_mode.showsThumbnails(),
        .client_list => view_mode.showsClientList(),
        .log_monitoring => global.chatlog.enabled,
        .map => profile.map_panel.show,
        .intel => profile.intel_panel.show,
        .alerts => profile.notifications.enabled,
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
        .log_monitoring => global.child("chatlog").set("enabled", is_on),
        .map => profile.child("map_panel").set("show", is_on),
        .intel => profile.child("intel_panel").set("show", is_on),
        .alerts => profile.child("notifications").set("enabled", is_on),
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
