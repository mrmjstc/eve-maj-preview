//! The General tab's App page: the settings for the app itself, and the links that control it, fewer of them in Simple Mode; main thread only.
const ui = @import("ui");
const build_options = @import("build_options");
const run_on_startup = @import("../../../platform/run_on_startup.zig");
const screen_capture = @import("../../../platform/screen_capture.zig");
const shell = @import("../../../platform/shell.zig");
const url = @import("../../../protocol/url.zig");
const style = @import("../style.zig");
const update_notice = @import("../update_notice.zig");
const whats_new = @import("../whats_new.zig");
const widgets = @import("../widgets.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");
const log = @import("../../../log.zig");

const Button = ui.component.Button;
const Text = ui.component.Text;
const Window = window_mod.Window;
const slog = log.Scoped("dialog_knots");

const PROTOCOL_DOCS_URL = "https://github.com/mrmjstc/eve-maj-preview/blob/main/docs/CONFIGURATION.md#command-line-and-protocol";

pub fn show(window: *Window, context: *ui.Frame) !void {
    const global = window.session.global();
    const is_simple_mode = global.get("simple_mode");
    var columns = try window.widgets.openColumns(context, .src(@src()));
    try preferences(window, context);
    try updates(window, context);
    if (global.get("advanced_mode")) try appLog(window, context);
    try columns.next(context);
    try streaming(window, context);
    if (!is_simple_mode) {
        try links(window, context);
        try exampleLinks(window, context);
    }
    try columns.close(context);
}

fn preferences(window: *Window, context: *ui.Frame) !void {
    const card = try window.widgets.openCard(context, "Preferences", .{});
    const global = window.session.global();
    window.widgets.describeRow("Also used for the app's on-screen messages.");
    try window.bind.choice(context, global, "language", "Language");
    const was_on_top = global.get("always_on_top");
    window.widgets.describeRow("Keeps this window above other windows.");
    try window.bind.toggle(context, global, "always_on_top", "Always on Top");
    if (global.get("always_on_top") != was_on_top) window.host.setAlwaysOnTop(!was_on_top);
    window.widgets.describeRow("Loads your characters' pictures from EVE's image server.");
    try window.bind.toggle(context, global, "show_portraits", "Show Character Portraits");
    window.widgets.describeRow(if (run_on_startup.STARTS_WITH_WINDOWS) "Starts EVE-Maj Preview when you sign in to Windows." else "Starts EVE-Maj Preview when you log in.");
    try window.bind.toggle(context, global, "run_on_startup", "Run on Startup");
    try card.close(context);
}

fn updates(window: *Window, context: *ui.Frame) !void {
    const card = try window.widgets.openCard(context, "Updates", .{});
    const global = window.session.global();
    try versionRow(window, context);
    window.widgets.describeRow("Looks online for a new version at startup.");
    try window.bind.invertedToggle(context, global, "disable_update_checks", "Check for Updates");
    const update_options = try widgets.openGroup(context, .src(@src()), !global.get("disable_update_checks"));
    window.widgets.describeRow("Installs a new version at startup, then restarts.");
    try window.bind.toggle(context, global, "auto_update", "Auto-Update");
    window.widgets.describeRow("Dev adds test builds, which may have bugs.");
    try window.bind.segmented(context, global, "update_channel", "Update Channel", &.{ "Stable", "Dev" });
    try update_options.close(context);
    try card.close(context);
}

/// The version running, and the newer one if a check has found it.
fn versionRow(window: *Window, context: *ui.Frame) !void {
    const arena = context.arena();
    const checker = window.session.appContext().update_checker;
    const newer = checker.found();
    if (newer) |found| {
        window.widgets.describeRow(try lang.format(arena, "{version} available", .{ .version = found.version }));
    } else if (checker.latest != null) {
        window.widgets.describeRow("You have the newest version.");
    }
    const row = try window.widgets.openBinding(context, .src(@src()), try lang.format(arena, "Version {version}", .{ .version = build_options.version }));
    if ((try context.interact(Button{ .key = .src(@src()), .label = lang.text("What's New"), .style = &style.plain_button })).clicked) {
        whats_new.open(window);
        context.requestRedraw();
    }
    if (newer != null and (try context.interact(Button{ .key = .src(@src()), .label = lang.text("View Update"), .style = &style.primary_button })).clicked) {
        update_notice.openIfAvailable(window);
        context.requestRedraw();
    }
    try row.close(context);
}

fn appLog(window: *Window, context: *ui.Frame) !void {
    const card = try window.widgets.openCard(context, "App Log", .{ .hint = "What's written to the log file." });
    const global = window.session.global();
    window.widgets.describeRow("Use Debug when reporting a problem.");
    try window.bind.choice(context, global, "log_level", "Log Level");
    window.widgets.describeRow("Writes names as codes like Pilot-3FA9C1 and leaves out folders, so it's safe to share.");
    try window.bind.toggle(context, global, "hide_names_in_logs", "Hide Names in Logs");
    try card.close(context);
}

fn streaming(window: *Window, context: *ui.Frame) !void {
    const card = try window.widgets.openCard(context, "Streaming", .{ .hint = "Keeps your characters off a stream or recording." });
    const global = window.session.global();
    window.widgets.describeRow("Shows Pilot 1, Pilot 2 and so on everywhere but this window, even in spoken alerts.");
    try window.bind.toggle(context, global, "hide_character_names", "Hide Character Names");
    if (screen_capture.IS_SUPPORTED) {
        window.widgets.describeRow("Screenshots, recordings and streams leave out the app's windows, this one included.");
        try window.bind.toggle(context, global, "hide_from_screen_capture", "Hide From Screen Capture");
    }
    try card.close(context);
}

fn links(window: *Window, context: *ui.Frame) !void {
    const card = try window.widgets.openCard(context, "Links", .{ .hint = "Any web page can open one of these links." });
    const global = window.session.global();
    window.widgets.describeRow("Registers evemajpreview:// links, for Stream Deck buttons and the like.");
    if (try window.bind.toggleWithLink(context, global, "auto_register_protocol", "Accept Links From Other Apps", "Learn more")) {
        shell.openUrl(PROTOCOL_DOCS_URL) catch |err| slog.warn("Failed to open '{s}' in the browser: {}", .{ PROTOCOL_DOCS_URL, err });
    }
    // Not greyed while links aren't registered, since the command line can run them too.
    const allowed = global.child("protocol_links");
    window.widgets.describeRow("Closes the same clients as the Close All key.");
    try window.bind.toggle(context, allowed, "allow_close_all", "Links Can Close All Clients");
    window.widgets.describeRow("Closes the EVE client you're in.");
    try window.bind.toggle(context, allowed, "allow_close_active", "Links Can Close the Focused Client");
    window.widgets.describeRow("Closes every open client in the group the link names.");
    try window.bind.toggle(context, allowed, "allow_close_group", "Links Can Close a Group");
    window.widgets.describeRow("Your EVE clients stay open.");
    try window.bind.toggle(context, allowed, "allow_exit_app", "Links Can Exit the App");
    try card.close(context);
}

/// One link of each kind, made from the open profile so it works as copied.
fn exampleLinks(window: *Window, context: *ui.Frame) !void {
    const card = try window.widgets.openCard(context, "Links You Can Use", .{});
    const profile = window.session.profile().target;
    const character = if (profile.characters.items.len > 0) profile.characters.items[0].name else "Your Character";
    const group = if (profile.hotkey_groups.items.len > 0) profile.hotkey_groups.items[0].name else "Your Group";
    try exampleLink(window, context, .str("knots.link.switch"), "Switch to a character", .{ .switch_character = character });
    try exampleLink(window, context, .str("knots.link.profile"), "Load a profile", .{ .profile = window.session.appContext().store.live.profile_name });
    try exampleLink(window, context, .str("knots.link.hotkey"), "Run a hotkey", .{ .hotkey = .toggle_visibility });
    try exampleLink(window, context, .str("knots.link.group"), "Close a group", .{ .group = .{ .action = .close, .name = group } });
    try card.close(context);
}

fn exampleLink(window: *Window, context: *ui.Frame, key: ui.Key, label: []const u8, command: url.Command) !void {
    const link = try command.url(context.arena());
    const row = try window.widgets.openRow(context, key);
    const shown = lang.text(label);
    window.widgets.search.captureText(shown);
    try context.e(Text{ .selectable = false, .key = key.indexed(1), .content = shown, .style = &style.example_link_label });
    const room = widgets.measuredBox(context.ui(), key).w() - style.EXAMPLE_LINK_MARGIN;
    try context.e(Text{ .selectable = false, .key = key.indexed(2), .content = try widgets.fittedText(context, link, &style.muted_text, room), .style = &style.example_link });
    const previous_name = window.widgets.useControlName(shown);
    defer _ = window.widgets.useControlName(previous_name);
    if (try widgets.quietIconButton(context, key.indexed(3), .copy, try window.widgets.rowAction(context, lang.text("Copy Link")), window.widgets.isRowLit())) {
        try context.writeClipboard(link);
        window.status.show(.info, "Link copied", .{});
    }
    try row.close(context);
}
