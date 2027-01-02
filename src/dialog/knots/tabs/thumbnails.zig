//! The configuration window's Thumbnails tab: a live preview over its parts, beside the picked part's settings; main thread only.
const std = @import("std");
const ui = @import("ui");
const style = @import("../style.zig");
const widgets = @import("../widgets.zig");
const preview_bench = @import("preview_bench.zig");
const chips = @import("thumbnails/chips.zig");
const parts = @import("thumbnails/parts.zig");
const settings = @import("thumbnails/settings.zig");
const size = @import("thumbnails/size.zig");
const stage = @import("thumbnails/stage.zig");
const system_colors = @import("thumbnails/system_colors.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");

const Text = ui.component.Text;
const Part = parts.Part;
const Window = window_mod.Window;

pub fn show(window: *Window, context: *ui.Frame) !void {
    const global = window.session.global().target;
    const groups = parts.offered(global);
    const picker = &window.kept.thumbnails.picker;
    picker.follow(window, groups);
    const bench: preview_bench.Bench = try .open(window, context, .str("knots.thumbnails.bench"), "Drag a text to move it. Click anything to edit it.");
    if (!global.simple_mode) try textSwitch(window, context);
    const scene = try bench.openScene(context);
    try stage.show(window, context, &scene);
    try bench.closeStage(context, &scene, window.session.profile().target.display.view_mode.showsThumbnails());
    const looks = partLooks(window);
    try picker.grid(window, context, &bench, groups, &looks, partSwitch);
    try picker.inspect(window, context, &bench, groups, &looks, partSwitch, partSettings);
    try bench.close(context);
}

/// Every text's master switch, at the end of the stage's head.
fn textSwitch(window: *Window, context: *ui.Frame) !void {
    const label = lang.text("Text Overlays");
    window.search.captureText(label);
    try context.e(Text{ .selectable = false, .key = .src(@src()), .content = label, .style = &style.preview_stage_label });
    const previous_name = window.widgets.useControlName(label);
    defer _ = window.widgets.useControlName(previous_name);
    try window.bind.switchBox(context, window.session.profile().child("thumbnail"), "show_text");
}

/// Each dot in the colour its part draws in, where it has one.
fn partLooks(window: *Window) parts.Picker.Looks {
    const profile = window.session.profile().target;
    var looks: parts.Picker.Looks = .initFill(.{});
    if (profile.thumbnail.show_border_when_focused) looks.getPtr(.borders).color = profile.focusedBorderColor();
    if (profile.system_colors.items.len > 0) looks.getPtr(.system_colors).color = profile.system_colors.items[0].color;
    const has_switches = !window.session.global().get("simple_mode");
    inline for (comptime std.enums.values(chips.Part)) |text_part| {
        const look = chips.look(window, text_part, 255);
        looks.set(.ofText(text_part), .{ .is_shown = look.is_shown, .has_switch = has_switches, .color = look.color });
    }
    return looks;
}

fn partSwitch(window: *Window, context: *ui.Frame, part: Part, ref_index: usize) !void {
    switch (part.text() orelse return) {
        inline else => |text_part| try chips.showSwitch(window, context, text_part, ref_index),
    }
}

fn partSettings(window: *Window, context: *ui.Frame, part: Part, ref_index: usize) !void {
    const thumbnail = window.session.profile().child("thumbnail");
    switch (part) {
        .size => try size.show(window, context, thumbnail),
        .picture => try settings.picture(window, context, thumbnail),
        .borders => try settings.borders(window, context, thumbnail),
        .visibility => try settings.visibility(window, context, thumbnail),
        .placement => try settings.placement(window, context, ref_index),
        .system_colors => try system_colors.show(window, context, widgets.inspectorRowsKey(window.kept.thumbnails.picker.sectionOf(part))),
        .all_texts => try chips.showSharedSettings(window, context, ref_index),
        inline else => |known| {
            const text_part = comptime known.text().?;
            if (window.session.global().get("simple_mode")) return chips.showSimpleSettings(window, context, text_part, ref_index);
            try chips.showSettings(window, context, text_part, ref_index);
        },
    }
}
