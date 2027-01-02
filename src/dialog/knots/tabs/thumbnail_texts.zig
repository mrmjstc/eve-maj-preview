//! The configuration window's Thumbnails tab, its Texts page: a list of the texts beside the picked one's place, font, colour and own settings; main thread only.
const std = @import("std");
const ui = @import("ui");
const preview_card = @import("preview_card.zig");
const chips = @import("thumbnails/chips.zig");
const stage = @import("thumbnails/stage.zig");
const system_colors = @import("thumbnails/system_colors.zig");
const text_list = @import("thumbnails/text_list.zig");
const window_mod = @import("../window.zig");

const Window = window_mod.Window;

/// Leaves a text's settings in sight under it.
const PREVIEW_HEIGHT: f32 = 244;

/// Kept from one opening of the window to the next.
pub const Kept = struct {
    /// Null for All Texts.
    selected: ?chips.Part = .character_name,

    pub fn select(self: *Kept, context: *ui.Frame, part: ?chips.Part) void {
        if (self.selected == part) return;
        self.selected = part;
        context.requestRedraw();
    }
};

pub fn show(window: *Window, context: *ui.Frame) !void {
    followTarget(window);
    const list_width = try text_list.width(context);
    var bench = try window.widgets.openSizedBench(context, text_list.TITLE, list_width);
    const listed = window.kept.thumbnail_texts.selected;
    try text_list.show(window, context, list_width);
    if (window.kept.thumbnail_texts.selected != listed) bench.scrollDetailToTop(context);
    try bench.openDetail(context);
    const preview: preview_card.PreviewCard = try .open(window, context, .{ .key_name = "thumbnail_texts", .height = PREVIEW_HEIGHT, .hint = "Drag a text to move it, or click it for its settings.", .spans_page = true });
    try stage.show(window, context, &preview.scene);
    try preview.close(context, window.session.showsThumbnails());

    const pane = bench.detail.?.pane.key;
    if (window.search.isCapturing()) {
        try sharedSettings(window, context);
        try partSettings(window, context, .character_name, pane);
    } else if (window.kept.thumbnail_texts.selected) |selected| switch (selected) {
        inline else => |part| try partSettings(window, context, part, pane),
    } else try sharedSettings(window, context);
    try bench.close(context);
}

/// Whether the search finds any of what `part`, or All Texts for null, shows.
pub fn matches(window: *const Window, part: ?chips.Part) bool {
    const known = part orelse return window.search.sectionMatches(chips.SHARED_SECTION.hash());
    if (window.search.sectionMatches(chips.LOOK_SECTION.hash()) or window.search.sectionMatches(chips.ownSection(known).hash())) return true;
    return known == .system_name and window.search.sectionMatches(system_colors.PLACE.section.?.hash());
}

fn sharedSettings(window: *Window, context: *ui.Frame) !void {
    var columns = try window.widgets.openNarrowColumns(context, .str("knots.thumbnail_texts.shared"));
    try chips.sharedCard(window, context);
    try columns.next(context);
    try columns.close(context);
}

/// Every text's own settings while the search is being indexed, so it finds them all.
/// `pane`: what they scroll in.
fn partSettings(window: *Window, context: *ui.Frame, comptime part: chips.Part, pane: ui.Key) !void {
    const is_capturing = window.search.isCapturing();
    try chips.logsNotice(window, context, part);
    var columns = try window.widgets.openNarrowColumns(context, .str("knots.thumbnail_texts.columns"));
    try chips.lookCard(window, context, part);
    try columns.next(context);
    if (is_capturing) {
        inline for (comptime std.enums.values(chips.Part)) |known| try chips.ownCard(window, context, known);
    } else {
        try chips.ownCard(window, context, part);
    }
    if (is_capturing or part == .system_name) try system_colors.show(window, context, pane);
    try columns.close(context);
}

/// Turns to the text a link leads to or the search found.
fn followTarget(window: *Window) void {
    const kept = &window.kept.thumbnail_texts;
    if (window.form.arrival) |arrival| {
        // Every text has a Look card.
        if (arrival.section == chips.LOOK_SECTION.hash() and kept.selected == null) kept.selected = .character_name;
        if (arrival.section == chips.SHARED_SECTION.hash()) kept.selected = null;
        if (arrival.section == system_colors.PLACE.section.?.hash()) kept.selected = .system_name;
        for (std.enums.values(chips.Part)) |part| {
            if (arrival.section == chips.ownSection(part).hash()) kept.selected = part;
        }
        return;
    }
    if (!window.search.isActive() or matches(window, kept.selected)) return;
    if (matches(window, null)) {
        kept.selected = null;
        return;
    }
    for (std.enums.values(chips.Part)) |part| {
        if (!matches(window, part)) continue;
        kept.selected = part;
        return;
    }
}
