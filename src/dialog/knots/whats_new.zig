//! "What's New": the changelog sections an update brought, shown the first time the window opens after it; main thread only.
const std = @import("std");
const build_options = @import("build_options");
const ui = @import("ui");
const changelog = @import("../../update/changelog.zig");
const release = @import("../../update/release.zig");
const style = @import("style.zig");
const widgets = @import("widgets.zig");
const update_notice = @import("update_notice.zig");
const lang = @import("../../lang/lang.zig");
const window_mod = @import("window.zig");
const log = @import("../../log.zig");

const Rect = ui.component.Rect;
const Text = ui.component.Text;
const Button = ui.component.Button;
const Window = window_mod.Window;
const slog = log.Scoped("dialog_knots");

/// docs/CHANGELOG.md as this version was built with it, so it needs no download.
const CHANGELOG = @embedFile("changelog");

/// One window's, reset as each opens.
pub const State = struct {
    is_checked: bool = false,
    is_open: bool = false,
    /// Borrows from CHANGELOG.
    sections: std.ArrayList(changelog.Section) = .empty,

    pub fn deinit(self: *State, allocator: std.mem.Allocator) void {
        self.sections.deinit(allocator);
    }
};

pub fn show(window: *Window, context: *ui.Frame) !void {
    const notes = &window.whats_new;
    if (!notes.is_checked) {
        notes.is_checked = true;
        openIfUpdated(window);
    }
    if (!notes.is_open) return;
    const dialog = try widgets.openModal(context, .src(@src()), &notes.is_open, &style.modal_wide, lang.text("What's New"));
    for (notes.sections.items, 0..) |section, index| {
        // Unreleased is what this dev build was made from.
        const name = if (section.isUnreleased()) build_options.version else section.name;
        const title = if (section.date.len == 0)
            try context.arena().print("v{s}", .{name})
        else
            try context.arena().print("v{s}  \u{00B7}  {s}", .{ name, section.date });
        try context.e(Text{ .selectable = false, .key = ui.Key.str("knots.whats_new.title").indexed(index), .content = title, .style = &style.heading });
        try update_notice.notesColumn(context, ui.Key.str("knots.whats_new.notes").indexed(index), section.body);
    }
    const row = Rect{ .key = .src(@src()), .style = &style.modal_actions };
    _ = try row.open(context);
    if ((try context.interact(Button{ .key = .src(@src()), .label = lang.text("Close"), .style = &style.outline_button })).clicked) {
        notes.is_open = false;
        context.requestRedraw();
    }
    try row.close(context);
    try dialog.close(context);
}

/// Records this version as seen; a fresh install only starts counting from it.
fn openIfUpdated(window: *Window) void {
    const app_context = window.session.appContext();
    const settings = app_context.global_settings;
    if (std.mem.eql(u8, settings.lastSeenVersion, build_options.version)) return;
    if (!settings.isFirstRun()) collect(window, settings.lastSeenVersion) catch |err| {
        slog.warn("Failed to read what's new in v{s}, trying again next time: {}", .{ build_options.version, err });
        return;
    };
    settings.saveLastSeenVersion(app_context.io, build_options.version) catch |err| {
        slog.warn("Failed to record v{s} as seen, so What's New shows again next start: {}", .{ build_options.version, err });
    };
}

/// Opens the prompt if any section is new since `last_seen_text`, which is empty for a version that didn't record one.
fn collect(window: *Window, last_seen_text: []const u8) !void {
    const current = try release.parseTagVersion(build_options.version);
    const last_seen: ?std.SemanticVersion = if (last_seen_text.len == 0) null else release.parseTagVersion(last_seen_text) catch |err| blk: {
        slog.warn("Failed to read the last seen version '{s}', so showing only this version's changes: {}", .{ last_seen_text, err });
        break :blk null;
    };
    const notes = &window.whats_new;
    var sections: changelog.Sections = .init(CHANGELOG);
    while (sections.next()) |section| {
        if (changelog.isNew(section, current, last_seen)) try notes.sections.append(window.allocator, section);
    }
    notes.is_open = notes.sections.items.len > 0;
    if (notes.is_open) slog.info("Showing what's new since '{s}'", .{last_seen_text});
}
