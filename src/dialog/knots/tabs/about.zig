//! The General tab's About page: what the app is, its version and links, then credits and licences; main thread only.
const ui = @import("ui");
const build_options = @import("build_options");
const shell = @import("../../../platform/shell.zig");
const style = @import("../style.zig");
const widgets = @import("../widgets.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");
const log = @import("../../../log.zig");

const Rect = ui.component.Rect;
const Text = ui.component.Text;
const Window = window_mod.Window;
const slog = log.Scoped("dialog_knots");

const REPOSITORY_URL = "https://github.com/mrmjstc/eve-maj-preview";
const DISCORD_URL = "https://discord.com/users/159459744170508288";
/// Field ids and template names match .github/ISSUE_TEMPLATE/.
const BUG_REPORT_URL = REPOSITORY_URL ++ "/issues/new?template=bug_report.yml&labels=bug&version=" ++ build_options.version;
const FEATURE_REQUEST_URL = REPOSITORY_URL ++ "/issues/new?template=feature_request.yml&labels=enhancement";

const THANKS = [_][]const u8{ "Aulis", "Cy", "Amaliana", "Technoprobe", "Yabu Kusanagi", "Sevey", "GlassBlunt", "The Llama", "khivus", "Z4NR34L", "GrayM3rc", "Rhazien Shardani" };
const THANKS_COLUMNS = 3;

pub fn show(window: *Window, context: *ui.Frame) !void {
    var columns = try window.widgets.openColumns(context, .src(@src()));
    try app(window, context);
    try columns.next(context);
    try credits(window, context);
    try thanks(window, context);
    try license(window, context);
    try columns.close(context);
}

fn app(window: *Window, context: *ui.Frame) !void {
    const card = try window.widgets.openCard(context, "About", .{});
    try brand(window, context);
    window.widgets.describeRow("Set Log Level to Debug first, so the log shows what happened.");
    try pageRow(window, context, .str("knots.about.bug"), "Report a Bug", BUG_REPORT_URL);
    window.widgets.describeRow("Or say what you'd change about one that's here.");
    try pageRow(window, context, .str("knots.about.feature"), "Request a Feature", FEATURE_REQUEST_URL);
    window.widgets.describeRow("DM me for help, bugs or requests.");
    try linkRow(window, context, .str("knots.about.discord"), "Discord", "mjstc", DISCORD_URL);
    try linkRow(window, context, .str("knots.about.source"), "Source Code", "github.com/mrmjstc/eve-maj-preview", REPOSITORY_URL);
    try card.close(context);
}

/// The logo beside the name, what the app is and its version.
fn brand(window: *Window, context: *ui.Frame) !void {
    const lockup = Rect{ .key = .src(@src()), .style = &style.about_brand };
    _ = try lockup.open(context);
    if (window.images.image(.logo, .src(@src()), &style.logo)) |logo| try context.e(logo);
    const text = Rect{ .key = .src(@src()), .style = &style.about_brand_text };
    _ = try text.open(context);
    try context.e(Text{ .selectable = false, .key = .src(@src()), .content = "EVE-Maj Preview", .style = &style.about_name });
    try context.e(Text{ .selectable = false, .key = .src(@src()), .content = lang.text("A modern, lightweight window preview tool for EVE Online, built with Zig."), .style = &style.about_description });
    try context.e(Text{ .selectable = false, .key = .src(@src()), .content = try lang.format(context.arena(), "Version {version}", .{ .version = build_options.version }), .style = &style.muted_text });
    try text.close(context);
    try lockup.close(context);
    // Nothing above it divides the first row from the logo.
    try context.e(Rect{ .key = .src(@src()), .style = &style.separator });
}

/// A row whose button opens a GitHub page.
fn pageRow(window: *Window, context: *ui.Frame, key: ui.Key, label: []const u8, url: []const u8) !void {
    const row = try window.widgets.openBinding(context, key, label);
    const button_key = key.indexed(2);
    const is_clicked = try widgets.glyphButton(context, button_key, .open_window, "Open GitHub", &style.add_button, false);
    try context.ui().setAccessibilityName(button_key.hash(), try window.widgets.rowAction(context, lang.text("Open GitHub")));
    try row.close(context);
    if (is_clicked) openPage(url);
}

/// A row whose value, shown as it is, opens `url`.
fn linkRow(window: *Window, context: *ui.Frame, key: ui.Key, label: []const u8, value: []const u8, url: []const u8) !void {
    const row = try window.widgets.openBinding(context, key, label);
    const is_clicked = try widgets.link(context, key.indexed(2), value);
    try row.close(context);
    if (is_clicked) openPage(url);
}

fn openPage(url: []const u8) void {
    shell.openUrl(url) catch |err| slog.warn("Failed to open '{s}' in the browser: {}", .{ url, err });
}

fn credits(window: *Window, context: *ui.Frame) !void {
    const card = try window.widgets.openCard(context, "Credits", .{});
    try widgets.cardText(context, .src(@src()), &.{
        "Made by Mr Majestic for the APM special interest group in Goonswarm.",
        "Heavily inspired by the original EVE-O Preview and related tools.",
    });
    try card.close(context);
}

fn thanks(window: *Window, context: *ui.Frame) !void {
    const card = try window.widgets.openCard(context, "Thanks", .{});
    const box = Rect{ .key = .src(@src()), .style = &style.card_text_box };
    _ = try box.open(context);
    try context.e(Text{ .selectable = false, .key = .src(@src()), .content = lang.text("Everyone in the APM special interest group for their feedback"), .style = &style.card_text });
    var start: usize = 0;
    while (start < THANKS.len) : (start += THANKS_COLUMNS) {
        const row = Rect{ .key = ui.Key.str("knots.about.thanks.row").indexed(start), .style = &style.thanks_row };
        _ = try row.open(context);
        for (THANKS[start..@min(start + THANKS_COLUMNS, THANKS.len)], start..) |name, index| {
            try context.e(Text{ .selectable = false, .key = ui.Key.str("knots.about.thanks.name").indexed(index), .content = name, .style = &style.thanks_name });
        }
        try row.close(context);
    }
    try box.close(context);
    try card.close(context);
}

fn license(window: *Window, context: *ui.Frame) !void {
    const card = try window.widgets.openCard(context, "License", .{});
    try widgets.cardText(context, .src(@src()), &.{
        "Open source, under the GNU General Public License v3.0 (GPLv3). A copy is included with the app.",
        "It bundles the Geist and Cascadia Code fonts (SIL Open Font License 1.1), knots (MIT License) and FreeType (FreeType License). Their license texts are included too.",
    });
    try card.close(context);
}
