//! The configuration window's Placement tab: the desktop in miniature over the thumbnail spaces or the settings for placing by hand, beside what's picked; main thread only.
const ui = @import("ui");
const preview_bench = @import("preview_bench.zig");
const parts = @import("placement/parts.zig");
const settings = @import("placement/settings.zig");
const space_list = @import("placement/space_list.zig");
const space_settings = @import("placement/space_settings.zig");
const stage = @import("placement/stage.zig");
const window_mod = @import("../window.zig");

const Layout = parts.Layout;
const Part = parts.Part;
const Window = window_mod.Window;

pub const Kept = parts.Kept;
pub const State = stage.State;

pub fn show(window: *Window, context: *ui.Frame) !void {
    const picker = &window.kept.placement.picker;
    const used = usedLayout(window);
    picker.follow(window, if (window.search.isActive()) used.searchedGroups() else used.groups());
    const shown = used.shownFor(picker.selected);
    const bench: preview_bench.Bench = try .open(window, context, .str("knots.placement.bench"), hint(used, shown));
    const scene = try bench.openScene(context);
    try stage.show(window, context, &scene, shown);
    try bench.closeStage(context, &scene, true);

    var looks: parts.Picker.Looks = .initFill(.{});
    looks.getPtr(.new_thumbnails).color = parts.NEW_SPOT_COLOR;
    if (shown == .spaces) {
        try spacesGrid(window, context, &bench, &looks);
    } else {
        try picker.grid(window, context, &bench, shown.groups(), &looks, noSwitch);
    }
    const is_capturing = window.search.isCapturing();
    if (is_capturing or picker.selected != .space) try picker.inspect(window, context, &bench, used.handGroups(), &looks, noSwitch, partSettings);
    if (used != .panels_only and (is_capturing or picker.selected == .space)) try space_settings.show(window, context, &bench);
    try bench.close(context);
}

fn usedLayout(window: *const Window) Layout {
    if (!window.session.showsThumbnails()) return .panels_only;
    return switch (window.session.profile().target.display.placement_mode) {
        .manual => .hand,
        .thumbnail_spaces => .spaces,
    };
}

/// English.
fn hint(used: Layout, shown: Layout) []const u8 {
    return switch (shown) {
        .hand => if (used == shown) "Drag thumbnails on your screen to move them. Dashed ones aren't logged in." else "Used when thumbnails are placed by hand.",
        .spaces => if (used == shown) "Drag a space to move it, or its edges to resize it." else "Used when thumbnails are placed by Thumbnail Spaces.",
        .panels_only => "Drag panels on your screen to move them.",
    };
}

/// The spaces in the place of a group of parts.
fn spacesGrid(window: *Window, context: *ui.Frame, bench: *const preview_bench.Bench, looks: *const parts.Picker.Looks) !void {
    const card: preview_bench.Grid = try .open(context, bench, .str("knots.placement.grid"));
    const width = preview_bench.Grid.columnRoom(bench, 2) / 2;
    try space_list.show(window, context, card, 1, width);
    const picker = &window.kept.placement.picker;
    const lit_part = try picker.gridColumn(window, context, card, 2, parts.PANEL_GROUP, width, looks, noSwitch);
    try card.close(context);
    picker.light(context, lit_part);
}

/// None of the parts is switched on and off; a space's switch is drawn with its row.
fn noSwitch(_: *Window, _: *ui.Frame, _: Part, _: usize) !void {}

fn partSettings(window: *Window, context: *ui.Frame, part: Part, _: usize) !void {
    switch (part) {
        .dragging => try settings.dragging(window, context),
        .snapping => try settings.snapping(window, context),
        .new_thumbnails => try settings.newThumbnails(window, context),
        .panel_snapping => try settings.panelSnapping(window, context),
        // space_settings draws these, under the space's own name.
        .space => {},
    }
}
