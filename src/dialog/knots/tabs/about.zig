//! The configuration window's About tab: logo, version and links, credits and licences; main thread only.
const ui = @import("ui");
const build_options = @import("build_options");
const shell = @import("../../../platform/shell.zig");
const update = @import("../../../update.zig");
const os_release = @import("../../../update/os_release.zig");
const update_notice = @import("../update_notice.zig");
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
/// Holds a release's tag, e.g. "v1.0.9".
const VERSION_TEXT_MAX = 64;
/// A bold label then its value, inset like a row.
const FACT_ROW: ui.Style = .{ .direction = .row, .@"align" = .center, .gap = 6, .padding = .xy(style.ROW_INSET, 0) };

const Link = struct {
    /// Borrows a literal or lang.text's table.
    label: []const u8,
    /// A literal.
    url: []const u8,
};

pub fn show(window: *Window, context: *ui.Frame) !void {
    try brand(window, context);
    try credits(window, context);
    try thanks(window, context);
    try license(window, context);
}

fn brand(window: *Window, context: *ui.Frame) !void {
    const section = Rect{ .key = .src(@src()), .style = &style.section };
    _ = try section.open(context);
    if (window.images.image(.logo, .src(@src()), &style.logo)) |logo| {
        const centre = Rect{ .key = .src(@src()), .style = &.{ .width = .grow(), .justify = .center, .padding = .init(0, 0, 4, 0) } };
        _ = try centre.open(context);
        try context.e(logo);
        try centre.close(context);
    }
    try window.widgets.paragraph(context, .str("knots.about.description"), "A modern, lightweight window preview tool for EVE Online, built with Zig.");
    try versionFact(window, context);
    try links(context, "Repository:", &.{.{ .label = "github.com/mrmjstc/eve-maj-preview", .url = REPOSITORY_URL }}, null);
    try links(context, "Discord:", &.{.{ .label = "mjstc", .url = DISCORD_URL }}, lang.text("DM me for help, bugs or requests"));
    try links(context, "Feedback:", &.{
        .{ .label = lang.text("Report a bug"), .url = BUG_REPORT_URL },
        .{ .label = lang.text("Request a feature"), .url = FEATURE_REQUEST_URL },
    }, null);
    try section.close(context);
}

/// A bold label, then links that open in the browser, separated by dots, then `note` in plain text.
fn links(context: *ui.Frame, comptime label: []const u8, entries: []const Link, note: ?[]const u8) !void {
    const row = Rect{ .key = .str("knots.about.fact:" ++ label), .style = &FACT_ROW };
    _ = try row.open(context);
    try context.e(Text{ .selectable = false, .key = .str("knots.about.fact.label:" ++ label), .content = lang.text(label), .style = &style.fact_label });
    for (entries, 0..) |entry, index| {
        if (index > 0) {
            try context.e(Text{ .selectable = false, .key = ui.Key.str("knots.about.fact.separator:" ++ label).indexed(index), .content = "·", .style = &style.hint_plain });
        }
        if (try widgets.link(context, ui.Key.str("knots.about.fact.link:" ++ label).indexed(index), entry.label)) {
            shell.openUrl(entry.url) catch |err| slog.warn("Failed to open '{s}' in the browser: {}", .{ entry.url, err });
        }
    }
    if (note) |content| {
        try context.e(Text{ .selectable = false, .key = .str("knots.about.fact.note_separator:" ++ label), .content = "·", .style = &style.hint_plain });
        try context.e(Text{ .selectable = false, .key = .str("knots.about.fact.note:" ++ label), .content = content, .style = &style.hint_plain });
    }
    try row.close(context);
}

/// The version, then a link to a newer release once a check has found one.
fn versionFact(window: *Window, context: *ui.Frame) !void {
    const row = Rect{ .key = .src(@src()), .style = &FACT_ROW };
    _ = try row.open(context);
    try context.e(Text{ .selectable = false, .key = .src(@src()), .content = lang.text("Version:"), .style = &style.fact_label });
    try context.e(Text{ .selectable = false, .key = .src(@src()), .content = build_options.version, .style = &style.hint_plain });
    var buffer: [VERSION_TEXT_MAX]u8 = undefined;
    if (update.g_update_status.terminatedVersion(window.session.appContext().io, &buffer)) |version| {
        const label = try lang.format(context.arena(), "{version} available", .{ .version = version });
        if (try widgets.link(context, .src(@src()), label)) {
            update_notice.openIfAvailable(window);
            context.requestRedraw();
        }
    }
    try row.close(context);
}

fn credits(window: *Window, context: *ui.Frame) !void {
    const section = try window.widgets.openSection(context, "Credits", "", &style.section);
    try window.widgets.paragraph(context, .str("knots.about.made_by"), "Made by Mr Majestic for the APM special interest group in Goonswarm.");
    try window.widgets.paragraph(context, .str("knots.about.inspired_by"), "Heavily inspired by the original EVE-O Preview and related tools.");
    if (os_release.IS_ZANREAL_RELEASE) try window.widgets.paragraph(context, .str("knots.about.macos_release"), "The macOS version is released by ZanReal.");
    try section.close(context);
}

fn thanks(window: *Window, context: *ui.Frame) !void {
    const section = try window.widgets.openSection(context, "Thanks", "", &style.section);
    try window.widgets.paragraph(context, .str("knots.about.thanks"), "Everyone in the APM special interest group for their feedback");
    var start: usize = 0;
    while (start < THANKS.len) : (start += THANKS_COLUMNS) {
        const row = Rect{ .key = ui.Key.str("knots.about.thanks.row").indexed(start), .style = &.{ .width = .grow(), .direction = .row, .gap = 16, .padding = .xy(style.ROW_INSET, 0) } };
        _ = try row.open(context);
        for (THANKS[start..@min(start + THANKS_COLUMNS, THANKS.len)], start..) |name, index| {
            try context.e(Text{ .selectable = false, .key = ui.Key.str("knots.about.thanks.name").indexed(index), .content = name, .style = &style.thanks_name });
        }
        try row.close(context);
    }
    try section.close(context);
}

fn license(window: *Window, context: *ui.Frame) !void {
    const section = try window.widgets.openSection(context, "License", "", &style.section);
    try window.widgets.paragraph(context, .str("knots.about.license"), "This project is open source and released under the GNU General Public License v3.0 (GPLv3). A copy of the license is included with the application.");
    try window.widgets.paragraph(context, .str("knots.about.third_party"), "This application bundles third-party components: the Geist and Cascadia Code fonts (SIL Open Font License 1.1), knots (MIT License) and FreeType (FreeType License). Their license texts are included with the application.");
    try section.close(context);
}
