//! The configuration window's General tab: log monitoring, app-wide preferences, streaming, startup, updates and protocol links, then, in Advanced Mode, logging; Simple Mode keeps preferences, streaming, startup and updates; main thread only.
const ui = @import("ui");
const run_on_startup = @import("../../../platform/run_on_startup.zig");
const screen_capture = @import("../../../platform/screen_capture.zig");
const shell = @import("../../../platform/shell.zig");
const style = @import("../style.zig");
const chatlog = @import("chatlog.zig");
const window_mod = @import("../window.zig");
const log = @import("../../../log.zig");

const Window = window_mod.Window;
const slog = log.Scoped("dialog_knots");

const PROTOCOL_DOCS_URL = "https://github.com/mrmjstc/eve-maj-preview/blob/main/docs/CONFIGURATION.md#command-line-and-protocol";

pub fn show(window: *Window, context: *ui.Frame) !void {
    const is_simple_mode = window.session.global().get("simple_mode");
    // First, so the "Go to Log Monitoring" notices land on it.
    if (!is_simple_mode) try chatlog.show(window, context);
    try preferences(window, context, is_simple_mode);
    try streaming(window, context);
    try startup(window, context);
    try updates(window, context);
    if (is_simple_mode) return;
    try protocolLinks(window, context);
    if (window.session.global().get("advanced_mode")) try logging(window, context);
}

fn preferences(window: *Window, context: *ui.Frame, is_simple_mode: bool) !void {
    const section = try window.widgets.openSharedSection(context, "Preferences", "Settings for the app itself.", &style.section);
    const global = window.session.global();
    try window.bind.choice(context, global, "language", "Language");
    try window.widgets.hintText(context, .src(@src()), "Also used for the app's on-screen messages.");
    // Simple Mode overrides Advanced Mode.
    if (!is_simple_mode) {
        try window.bind.toggle(context, global, "advanced_mode", "Advanced Mode");
        try window.widgets.hintText(context, .src(@src()), "Shows extra, rarely changed settings and tabs.");
    }
    const was_on_top = global.get("always_on_top");
    try window.bind.toggle(context, global, "always_on_top", "Always on Top");
    try window.widgets.hintText(context, .src(@src()), "Keeps this window above other windows.");
    if (global.get("always_on_top") != was_on_top) window.host.setAlwaysOnTop(!was_on_top);
    try window.bind.toggle(context, global, "show_portraits", "Show Character Portraits");
    try window.widgets.hintText(context, .src(@src()), "Loads your characters' pictures from EVE's image server.");
    try section.close(context);
}

fn streaming(window: *Window, context: *ui.Frame) !void {
    const section = try window.widgets.openSharedSection(context, "Streaming", "Keeping your characters off a stream or recording.", &style.section);
    const global = window.session.global();
    try window.bind.toggle(context, global, "hide_character_names", "Hide Character Names");
    try window.widgets.hintText(context, .src(@src()), "Shows your characters as Pilot 1, Pilot 2 and so on everywhere but this window, alerts and speech included.");
    if (screen_capture.IS_SUPPORTED) {
        try window.bind.toggle(context, global, "hide_from_screen_capture", "Hide From Screen Capture");
        try window.widgets.hintText(context, .src(@src()), "Screenshots, recordings and streams leave out EVE-Maj Preview's windows, this one included.");
    }
    try section.close(context);
}

fn startup(window: *Window, context: *ui.Frame) !void {
    const is_windows = run_on_startup.STARTS_WITH_WINDOWS;
    const section = try window.widgets.openSharedSection(context, "Startup", if (is_windows) "Starting with Windows." else "Starting when you log in.", &style.section);
    const global = window.session.global();
    try window.bind.toggle(context, global, "run_on_startup", "Run on Startup");
    try window.widgets.hintText(context, .src(@src()), if (is_windows) "Starts EVE-Maj Preview when you sign in to Windows." else "Starts EVE-Maj Preview when you log in.");
    try section.close(context);
}

fn updates(window: *Window, context: *ui.Frame) !void {
    const section = try window.widgets.openSharedSection(context, "Updates", "Finding and installing new versions.", &style.section);
    const global = window.session.global();
    try window.bind.invertedToggle(context, global, "disable_update_checks", "Check for Updates");
    try window.widgets.hintText(context, .src(@src()), "Looks online for a new version at startup.");
    const update_options = try window.widgets.openGroup(context, .src(@src()), !global.get("disable_update_checks"));
    try window.bind.toggle(context, global, "auto_update", "Auto-Update");
    try window.widgets.hintText(context, .src(@src()), "Installs a new version at startup, then restarts.");
    try window.bind.segmented(context, global, "update_channel", "Update Channel", &.{ "Stable", "Dev" });
    try window.widgets.hintText(context, .src(@src()), "Dev adds test builds made between releases, which may have bugs.");
    try update_options.close(context);
    try section.close(context);
}

fn protocolLinks(window: *Window, context: *ui.Frame) !void {
    const section = try window.widgets.openSharedSection(context, "Protocol Links", "Links in other apps, like Stream Deck buttons, that control EVE-Maj Preview.", &style.section);
    const global = window.session.global();
    var is_registering: bool = global.get("auto_register_protocol");
    const clicked = try window.widgets.switchRowWithLink(context, .src(@src()), "Auto-Register Protocol Handler", "Learn more", &is_registering);
    if (clicked.is_flipped) global.set("auto_register_protocol", is_registering);
    if (clicked.is_action_clicked) shell.openUrl(PROTOCOL_DOCS_URL) catch |err| slog.warn("Failed to open '{s}' in the browser: {}", .{ PROTOCOL_DOCS_URL, err });
    try window.widgets.hintText(context, .src(@src()), "Lets links in other apps control EVE-Maj Preview.");
    const links = global.child("protocol_links");
    try window.bind.toggle(context, links, "allow_close_all", "Allow Links to Close All Clients");
    try window.widgets.hintText(context, .src(@src()), "Lets a link close every client; any web page can open one.");
    try window.bind.toggle(context, links, "allow_close_active", "Allow Links to Close the Focused Client");
    try window.widgets.hintText(context, .src(@src()), "Lets a link close the client you're in; any web page can open one.");
    try window.bind.toggle(context, links, "allow_close_group", "Allow Links to Close a Group");
    try window.widgets.hintText(context, .src(@src()), "Lets a link close a hotkey group's clients; any web page can open one.");
    try window.bind.toggle(context, links, "allow_exit_app", "Allow Links to Exit the App");
    try window.widgets.hintText(context, .src(@src()), "Lets a link exit EVE-Maj Preview; any web page can open one.");
    try section.close(context);
}

fn logging(window: *Window, context: *ui.Frame) !void {
    const global = window.session.global();
    const section = try window.widgets.openSharedSection(context, "Logging", "How much detail is written to the log file.", &style.section);
    try window.bind.choice(context, global, "log_level", "Log Level");
    try window.widgets.hintText(context, .src(@src()), "Use Debug when reporting a problem.");
    try window.bind.toggle(context, global, "hide_names_in_logs", "Hide Names in Logs");
    try window.widgets.hintText(context, .src(@src()), "Writes characters as codes like Pilot-3FA9C1 and leaves out your folders, so a log is safe to share.");
    try section.close(context);
}
