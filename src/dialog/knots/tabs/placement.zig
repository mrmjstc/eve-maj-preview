//! The configuration window's Placement tab: the thumbnail placement mode and a screen preview, hand-placement settings or a list of thumbnail spaces beside the selected one's details, then panel snapping; main thread only.
const std = @import("std");
const ui = @import("ui");
const monitor_id = @import("../../../platform/monitor_id.zig");
const geometry = @import("../../../util/geometry.zig");
const config = @import("../../../config.zig");
const spaces = @import("../../../layout/spaces.zig");
const session = @import("../session.zig");
const style = @import("../style.zig");
const widgets = @import("../widgets.zig");
const region = @import("../region.zig");
const roster_mod = @import("../roster.zig");
const hotkey_groups = @import("hotkey_groups.zig");
const screen_map = @import("../screen_map.zig");
const screen_math = @import("../screen_math.zig");
const space_hues = @import("../space_hues.zig");
const color_convert = @import("../color_convert.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");
const log = @import("../../../log.zig");

const Rect = ui.component.Rect;
const Text = ui.component.Text;
const Button = ui.component.Button;
const ProfileRef = session.Ref(config.Config);
const DisplayRef = session.Ref(config.Display);
const SpaceRef = session.Ref(config.ThumbnailSpace);
const ScreenMap = screen_map.ScreenMap;
// knots doesn't export its grid types by name.
const GridTemplate = @typeInfo(@FieldType(ui.Style, "grid")).optional.child;
const GridTrack = @typeInfo(@FieldType(GridTemplate, "rows")).pointer.child;
const Window = window_mod.Window;
const slog = log.Scoped("dialog_knots");

const SPACE_ROW_KEY: ui.Key = .str("knots.space.row");
/// How faded a switched-off space is, in the list and on the map alike.
const DISABLED_SPACE_ALPHA = 0.35;
/// Stronger than the others' SPACE_TINT, so the selected region stands out on the map; much stronger and its name gets hard to read.
const SELECTED_TINT: screen_map.Tint = .{ .fill_alpha = 0.25, .outline_alpha = 1 };
const CHIP_COLUMNS: [3]GridTrack = @splat(.{ .fr = 1 });

/// A pill in a space's Holds grid.
const Chip = struct {
    label: []const u8,
    group: union(enum) {
        named: []const u8,
        /// Its index in hotkey_groups; it's named when clicked.
        unnamed: usize,
    },
};

/// Who a built-in space holds and other spaces can take: unassigned characters or login-screen clients.
const Destination = enum {
    unassigned,
    login_screen,

    fn spaceIn(self: Destination, items: []const config.ThumbnailSpace) ?usize {
        return switch (self) {
            .unassigned => spaces.unassignedSpaceIn(items),
            .login_screen => spaces.loginScreenSpaceIn(items),
        };
    }

    fn isHeldBy(self: Destination, space: *const config.ThumbnailSpace) bool {
        return switch (self) {
            .unassigned => space.holds_unassigned,
            .login_screen => space.holds_login_screen,
        };
    }

    fn isTakenBy(self: Destination, space: *const config.ThumbnailSpace) bool {
        return switch (self) {
            .unassigned => space.takes_unassigned,
            .login_screen => space.takes_login_screen,
        };
    }
};

/// Kept from one opening of the window to the next.
pub const Kept = struct {
    /// The id of the space whose details are shown; not saved, and follows the space through reorders.
    selected_id: u32 = 0,
};

pub fn show(window: *Window, context: *ui.Frame) !void {
    if (window.session.showsThumbnails()) try thumbnailPlacement(window, context);
    try panelSnapping(window, context);
}

/// Each thumbnail no space holds: where it's saved, else where it is now.
pub fn addHandPlaced(window: *Window, context: *ui.Frame, map: *ScreenMap) !void {
    const profile = window.session.profile();
    try savedPositions(context, map, profile);
    try unsavedThumbnails(window, context, map, profile);
}

pub fn shownName(space: *const config.ThumbnailSpace) []const u8 {
    return shownNameWith(space, space.name);
}

fn thumbnailPlacement(window: *Window, context: *ui.Frame) !void {
    const profile = window.session.profile();
    const display = profile.child("display");
    // A search shows both modes' settings, so a match in the other mode is still found.
    const mode = display.get("placement_mode");
    const shows_manual = mode == .manual or window.search.isActive();
    const shows_spaces = mode == .thumbnail_spaces or window.search.isActive();

    const section = try window.widgets.openSection(context, "Thumbnail Placement", "Drag thumbnails where you want them, or let Thumbnail Spaces arrange them.", &style.section);
    try window.bind.segmented(context, display, "placement_mode", "Placement Mode", &.{ "Manual", "Thumbnail Spaces" });
    try window.widgets.hintText(context, .src(@src()), "Thumbnail Spaces arranges thumbnails for you in areas you draw.");
    if (shows_manual) try thumbnailPositionMap(window, context);
    if (shows_spaces) {
        const items = profile.target.thumbnail_spaces.items;
        try regionMap(window, context, items, selectedIndex(window, items));
    }
    try section.close(context);

    if (shows_manual) {
        const manual_section = try window.widgets.openSection(context, "Manual Placement", "Where thumbnails go when you place them by hand.", &style.section);
        try manual(window, context, display);
        try manual_section.close(context);
    }
    if (shows_spaces) {
        const spaces_section = try window.widgets.openSection(context, "Thumbnail Spaces", "Screen areas that arrange hotkey groups. Drag to reorder; the higher one wins.", &style.card_columns_fit);
        try spacesMode(window, context);
        try spaces_section.close(context);
    }
}

fn panelSnapping(window: *Window, context: *ui.Frame) !void {
    const section = try window.widgets.openSection(context, "Panel Snapping", "How the client list and the other panels line up as you drag them.", &style.section);
    const ref = window.session.profile().child("panel_snapping");
    try window.bind.toggle(context, ref, "enabled", "Snap While Dragging");
    try window.widgets.hintText(context, .src(@src()), "Turns all the snapping below on or off.");
    const group = try window.widgets.openGroup(context, .src(@src()), ref.get("enabled"));
    try window.bind.toggle(context, ref, "screen_edges", "Snap to Screen Edges");
    try window.widgets.hintText(context, .src(@src()), "Panels stick to the edges of your monitors.");
    try window.bind.toggle(context, ref, "panel_edges", "Snap to Other Panels");
    try window.widgets.hintText(context, .src(@src()), "Panels stick to each other's edges.");
    if (window.session.showsThumbnails()) {
        try window.bind.toggle(context, ref, "thumbnail_edges", "Snap to Thumbnail Edges");
        try window.widgets.hintText(context, .src(@src()), "Panels stick to thumbnails' edges.");
    }
    try window.bind.number(context, ref, "threshold", "Snap Distance", .{ .unit = "px" });
    try window.widgets.hintText(context, .src(@src()), "How close a panel gets before it snaps into place.");
    try group.close(context);
    try section.close(context);
}

fn manual(window: *Window, context: *ui.Frame, display: DisplayRef) !void {
    const profile = window.session.profile();
    const interaction = profile.child("interaction");
    const snapping = profile.child("snapping");
    const previous_rows = window.widgets.useDetailRows();
    defer window.widgets.restoreRows(previous_rows);

    const can_drag = !interaction.get("click_through") and interaction.get("enable_dragging");
    const dragging = try window.widgets.openFieldGroup(context, .str("knots.manual.dragging"), "Dragging");
    const drag = try window.widgets.openGroup(context, .src(@src()), !interaction.get("click_through"));
    try window.bind.toggle(context, interaction, "enable_dragging", "Enable Dragging");
    try drag.close(context);
    try window.widgets.hintText(context, .src(@src()), "Stays off while Click Through is on in the Mouse tab.");
    const outlines = try window.widgets.openGroup(context, .src(@src()), can_drag);
    try window.bind.toggle(context, snapping, "show_ghost_position_borders", "Outline Saved Positions While Dragging");
    try window.widgets.hintText(context, .src(@src()), "Shows where your other characters' thumbnails go.");
    try outlines.close(context);
    try window.bind.toggle(context, display, "honor_saved_positions", "Restore Saved Positions");
    try window.widgets.hintText(context, .src(@src()), "When off, thumbnails always start at the Start Position.");
    try dragging.close(context);
    try window.widgets.separator(context, .str("knots.manual.separator.dragging"));

    const snapping_group = try window.widgets.openFieldGroup(context, .str("knots.manual.snapping"), "Snapping");
    const drag_options = try window.widgets.openGroup(context, .src(@src()), can_drag);
    try window.bind.toggle(context, snapping, "enabled", "Snap While Dragging");
    try window.widgets.hintText(context, .src(@src()), "Turns all the snapping below on or off.");
    const group = try window.widgets.openGroup(context, .src(@src()), snapping.get("enabled"));
    try window.bind.toggle(context, snapping, "screen_edges", "Snap to Screen Edges");
    try window.widgets.hintText(context, .src(@src()), "Thumbnails stick to the edges of your monitors.");
    try window.bind.toggle(context, snapping, "thumbnail_edges", "Snap to Thumbnail Edges");
    try window.widgets.hintText(context, .src(@src()), "Thumbnails stick to each other's edges.");
    try window.bind.toggle(context, snapping, "panel_edges", "Snap to Panel Edges");
    try window.widgets.hintText(context, .src(@src()), "Thumbnails stick to the client list and the other panels.");
    try window.bind.toggle(context, snapping, "ghost_positions", "Snap to Other Characters' Saved Positions");
    try window.widgets.hintText(context, .src(@src()), "Includes characters that aren't logged in.");
    try window.bind.number(context, snapping, "threshold", "Snap Distance", .{ .unit = "px" });
    try window.widgets.hintText(context, .src(@src()), "How close a thumbnail gets before it snaps into place.");
    try group.close(context);
    try drag_options.close(context);
    try snapping_group.close(context);
    try window.widgets.separator(context, .str("knots.manual.separator.snapping"));

    const unplaced = try window.widgets.openFieldGroup(context, .str("knots.manual.new"), "Unplaced");
    const start = try window.widgets.openBinding(context, .src(@src()), "Start Position");
    try context.e(Text{ .selectable = false, .key = .src(@src()), .content = "X", .style = &style.muted_text });
    window.widgets.useRowPart("X");
    try window.bind.unitNumberBox(context, display, "start_x", "px", .{});
    try context.e(Text{ .selectable = false, .key = .src(@src()), .content = "Y", .style = &style.muted_text });
    window.widgets.useRowPart("Y");
    try window.bind.unitNumberBox(context, display, "start_y", "px", .{});
    try start.close(context);
    try window.widgets.hintText(context, .src(@src()), "Characters with no saved position line up from here, left to right.");
    try window.bind.number(context, display, "new_thumbnail_spacing", "Spacing", .{ .unit = "px" });
    try window.widgets.hintText(context, .src(@src()), "The gap between thumbnails lined up from the Start Position.");
    try unplaced.close(context);
}

fn spacesMode(window: *Window, context: *ui.Frame) !void {
    const profile = window.session.profile();
    try roster(window, context, profile);
    // As tall as the selected space's settings, so none scroll out of sight; the tab scrolls instead.
    const stack = Rect{ .key = .src(@src()), .style = &style.subsection_column };
    _ = try stack.open(context);
    try selectedDetail(window, context, profile);
    try stack.close(context);
}

fn selectedDetail(window: *Window, context: *ui.Frame, profile: ProfileRef) !void {
    if (selectedIndex(window, profile.target.thumbnail_spaces.items)) |index| {
        try detail(window, context, profile, index);
    } else {
        const empty = try window.widgets.openSubsection(context, .str("knots.space.empty"), "", "");
        try window.widgets.paragraph(context, .src(@src()), "Add a space, then draw its region and pick the hotkey groups whose thumbnails fill it.");
        try empty.close(context);
    }
}

/// The selected space, else the first, so a removed or never-picked selection still shows one.
fn selectedIndex(window: *Window, items: []const config.ThumbnailSpace) ?usize {
    if (items.len == 0) return null;
    for (items, 0..) |space, index| {
        if (space.id == window.kept.placement.selected_id) return index;
    }
    window.kept.placement.selected_id = items[0].id;
    return 0;
}

fn roster(window: *Window, context: *ui.Frame, profile: ProfileRef) !void {
    const items = profile.target.thumbnail_spaces.items;
    // Stretched to the details beside it, Add Space at the bottom.
    const list = try window.widgets.openCardRoster(context, .str("knots.space.roster"), true);
    if (items.len == 0) {
        try widgets.boxedText(context, .src(@src()), "No spaces yet.", &style.roster_empty, &style.roster_empty_text);
    }
    const hues = try space_hues.colors(context.arena(), items);
    const fixed_count = fixedCount(items);
    // Fixed rows don't join the drag, so nothing can be dropped above them.
    var order: widgets.ReorderList = .begin(&window.widgets, context, SPACE_ROW_KEY, items.len, fixed_count);
    for (0..items.len) |index| {
        if (index >= fixed_count) try window.widgets.reorderRow(context, SPACE_ROW_KEY, index);
        if (try order.next(context, index)) try spaceRow(window, context, items, index, hues[index], null);
    }
    if (try order.end(context)) |lifted| {
        const lifted_style = try order.liftedStyle(context, list.rowsKey(), roster_mod.rowStyle(items[lifted].id == window.kept.placement.selected_id));
        try spaceRow(window, context, items, lifted, hues[lifted], lifted_style);
    }
    const is_full = items.len >= spaces.MAX_SPACES;
    const action = try list.close(context, .{ .add_label = "Add Space", .is_add_disabled = is_full });

    if (window.widgets.reorderFinish(context, SPACE_ROW_KEY, items.len)) |moved| profile.move("thumbnail_spaces", moved.from_index, @max(moved.before_index, fixed_count));
    if (action == .add) {
        if (profile.append("thumbnail_spaces", .{ .name = lang.text("New Space") })) |added| window.kept.placement.selected_id = added.get("id");
    }
}

fn isBuiltIn(space: *const config.ThumbnailSpace) bool {
    return space.specialName() != null;
}

/// shownName with `own_name` for the space's name, e.g. as typed so far.
fn shownNameWith(space: *const config.ThumbnailSpace, own_name: []const u8) []const u8 {
    if (space.specialName()) |special| return lang.text(special);
    return if (own_name.len > 0) own_name else lang.text("Unnamed Space");
}

/// The name the list gives a space, as typed so far.
fn liveName(window: *Window, context: *ui.Frame, items: []const config.ThumbnailSpace, index: usize) ![]const u8 {
    return shownNameWith(&items[index], try window.bind.liveText(context, window.session.profile().item("thumbnail_spaces", index), "name"));
}

/// `lifted_style` while it's being dragged, otherwise the roster's own.
fn spaceRow(window: *Window, context: *ui.Frame, items: []const config.ThumbnailSpace, index: usize, hue: u32, lifted_style: ?*const ui.Style) !void {
    const arena = context.arena();
    const space = &items[index];
    var row: roster_mod.Row = try .open(&window.widgets, context, SPACE_ROW_KEY.indexed(index), space.id == window.kept.placement.selected_id, lifted_style);
    if (row.is_picked) window.kept.placement.selected_id = space.id;
    const dot_style = try arena.create(ui.Style);
    dot_style.* = style.space_dot.with(.{
        .background = .{ .color = color_convert.fromArgb(hue) },
        .opacity = if (space.enabled) @as(f32, 1) else DISABLED_SPACE_ALPHA,
    });
    try context.e(Rect{ .key = ui.Key.str("knots.space.dot").indexed(index), .style = dot_style });
    const name = try liveName(window, context, items, index);
    window.search.captureText(name);
    var badge: roster_mod.Badge = .{};
    if (!space.enabled) {
        badge = .{ .text = lang.text("Off") };
    } else if (takerOf(items, index)) |taker| {
        badge = .{ .text = try arena.print("\u{2192} {s}", .{shownName(&items[taker])}) };
    } else if (spaces.rect(space) == null) {
        badge = .{ .text = lang.text("No region"), .is_warning = true };
    }
    row.is_off = !space.enabled;
    try row.close(context, name, style.SPACE_DOT_SIZE, badge);
}

/// The space placing built-in space `index`'s characters instead of it; null when it places them itself or nothing does.
fn takerOf(items: []const config.ThumbnailSpace, index: usize) ?usize {
    const space = &items[index];
    if (!isBuiltIn(space)) return null;
    const kind: Destination = if (space.holds_login_screen) .login_screen else .unassigned;
    const winner = kind.spaceIn(items) orelse return null;
    return if (winner == index) null else winner;
}

/// Login Screen and Unassigned stay at the top, as config load puts them (see config/spaces.zig).
fn fixedCount(items: []const config.ThumbnailSpace) usize {
    var count: usize = 0;
    while (count < items.len and isBuiltIn(&items[count])) count += 1;
    return count;
}

fn detail(window: *Window, context: *ui.Frame, profile: ProfileRef, index: usize) !void {
    const space = profile.item("thumbnail_spaces", index);
    const id = space.get("id");
    const is_login_screen = space.get("holds_login_screen");
    const is_unassigned = space.get("holds_unassigned");
    // The Login Screen and Unassigned spaces are always in the list, so they can't be renamed or removed.
    const is_special = isBuiltIn(space.target);
    const identity = try window.widgets.openSubsection(context, .str("knots.space.identity"), "", "");
    if (is_special) {
        const row = try window.widgets.openBinding(context, .src(@src()), "Name");
        try context.e(Text{ .selectable = false, .key = .src(@src()), .content = shownName(space.target), .style = &style.space_fixed_name_text });
        const tag = Rect{ .key = .src(@src()), .style = &style.outline_tag };
        _ = try tag.open(context);
        try context.e(Text{ .selectable = false, .key = .src(@src()), .content = lang.text("Built-in"), .style = &style.hint_plain });
        try tag.close(context);
        try row.close(context);
    } else if (try window.bind.textWithRemove(context, space, "name", "Name", "e.g., Miners")) {
        try identity.close(context);
        const items = profile.target.thumbnail_spaces.items;
        window.kept.placement.selected_id = if (index + 1 < items.len) items[index + 1].id else if (index > 0) items[index - 1].id else 0;
        profile.remove("thumbnail_spaces", index);
        return;
    }
    var is_enabled: bool = space.get("enabled");
    if (try window.widgets.switchRow(context, ui.Key.str("knots.space.enabled").indexed(id), "Enabled", &is_enabled)) space.set("enabled", is_enabled);
    try window.widgets.hintText(context, .src(@src()), "When off, its characters go to the next space that holds them, or are placed by hand.");
    try identity.close(context);

    const settings = try window.widgets.openSubsectionGroup(context, .src(@src()), is_enabled);
    const area = try window.widgets.openSubsection(context, .str("knots.space.region"), "Region", "The area of the screen this space fills.");
    try regionRow(window, context, id);
    try window.widgets.hintText(context, .src(@src()), "Draw marks out an area on screen; Edit moves or resizes it.");
    try area.close(context);

    const items = profile.target.thumbnail_spaces.items;
    const held = try window.widgets.openSubsection(context, .str("knots.space.holds"), "Holds", "Whose thumbnails go in this space.");
    if (is_special) {
        try window.widgets.paragraph(context, .src(@src()), if (is_login_screen) "Clients still at the login screen." else "Characters no other active space holds.");
        const kind: Destination = if (is_login_screen) .login_screen else .unassigned;
        const winner = kind.spaceIn(items);
        if (winner != index) try destination(context, items, winner, kind);
    } else {
        try holds(window, context, profile, space);
        try overlaps(context, items, index);
    }
    try held.close(context);

    // Login Screen taking unassigned characters would mix them with logins, so it's shown only to switch off.
    const shows_unassigned = !is_unassigned and (!is_login_screen or space.get("takes_unassigned")) and showsTake(items, space.target, .unassigned);
    const shows_login_screen = !is_login_screen and showsTake(items, space.target, .login_screen);
    if (shows_unassigned or shows_login_screen) {
        const behavior = try window.widgets.openSubsection(context, .str("knots.space.behavior"), "Behavior", "Who else this space takes in.");
        if (shows_unassigned) {
            try window.bind.toggle(context, space, "takes_unassigned", "Move Unassigned to the End");
            try window.widgets.hintText(context, .src(@src()), "Characters not in any space go here, after its own.");
        }
        if (shows_login_screen) {
            try window.bind.toggle(context, space, "takes_login_screen", "Move Logged-Out Characters to the End");
            try window.widgets.hintText(context, .src(@src()), "Characters at the login screen go here, after its own.");
        }
        try behavior.close(context);
    }

    const layout = try window.widgets.openSubsection(context, .str("knots.space.layout"), "Layout", "How thumbnails are arranged inside this space.");
    try window.bind.choice(context, space, "direction", "Fill Order");
    try window.widgets.hintText(context, .src(@src()), "Which way thumbnails fill the space.");
    if (!is_login_screen) {
        try window.bind.segmented(context, space, "order", "Order By", &.{ "Characters", "Hotkey Groups" });
        try window.widgets.hintText(context, .src(@src()), "The Characters list's order, or this space's groups in order.");
    }
    try window.bind.number(context, space, "spacing", "Spacing", .{ .unit = "px" });
    try window.widgets.hintText(context, .src(@src()), "The gap between thumbnails in this space.");
    try window.bind.toggle(context, space, "limit_to_thumbnail_size", "Cap Size at Thumbnail Size");
    try window.widgets.hintText(context, .src(@src()), "Thumbnails stay at Size, even if there's room to grow.");
    try layout.close(context);
    try settings.close(context);
}

/// Whether to show `space`'s switch for taking these characters: not while their built-in space holds them, unless it's on.
fn showsTake(items: []const config.ThumbnailSpace, space: *const config.ThumbnailSpace, kind: Destination) bool {
    if (kind.isTakenBy(space)) return true;
    const winner = kind.spaceIn(items) orelse return true;
    return !kind.isHeldBy(&items[winner]);
}

/// Where `kind` goes while its built-in space isn't placing them: to `winner`, or by hand when null.
fn destination(context: *ui.Frame, items: []const config.ThumbnailSpace, winner: ?usize, kind: Destination) !void {
    const arena = context.arena();
    const content = if (winner) |winner_index| switch (kind) {
        .unassigned => try lang.format(arena, "Unassigned characters go to '{space}'.", .{ .space = shownName(&items[winner_index]) }),
        .login_screen => try lang.format(arena, "Logged-out characters go to '{space}'.", .{ .space = shownName(&items[winner_index]) }),
    } else switch (kind) {
        .unassigned => lang.text("Unassigned characters are placed by hand."),
        .login_screen => lang.text("Logged-out characters are placed by hand."),
    };
    try widgets.boxedText(context, .str("knots.space.destination"), content, &style.hint_box, &style.hint);
}

/// A pill per hotkey group, filled while held; a name no group has stays until clicked off.
fn holds(window: *Window, context: *ui.Frame, profile: ProfileRef, space: SpaceRef) !void {
    const groups = profile.target.hotkey_groups.items;
    if (groups.len == 0) {
        try window.widgets.paragraph(context, .src(@src()), "No hotkey groups yet: add some in the Hotkey Groups tab to put their characters in this space.");
    }
    const arena = context.arena();
    var chips: std.ArrayList(Chip) = .empty;
    for (groups, 0..) |group, group_index| {
        if (group.name.len == 0) {
            try chips.append(arena, .{
                .label = try lang.format(arena, hotkey_groups.UNNAMED_GROUP_FORMAT, .{ .n = group_index + 1 }),
                .group = .{ .unnamed = group_index },
            });
            continue;
        }
        try chips.append(arena, .{ .label = group.name, .group = .{ .named = group.name } });
    }
    for (space.target.groups.items) |name| {
        if (profile.target.hasHotkeyGroupNamed(name)) continue;
        try chips.append(arena, .{ .label = try lang.format(arena, "{name} (no such group)", .{ .name = name }), .group = .{ .named = name } });
    }
    if (chips.items.len == 0) return;

    const row_count = (chips.items.len + CHIP_COLUMNS.len - 1) / CHIP_COLUMNS.len;
    const rows = try arena.alloc(GridTrack, row_count);
    @memset(rows, .{ .fixed = style.GROUP_CHIP_HEIGHT });
    const grid_style = try arena.create(ui.Style);
    grid_style.* = style.group_chip_grid.with(.{ .grid = .{ .cols = &CHIP_COLUMNS, .rows = rows } });
    const grid = Rect{ .key = .src(@src()), .style = grid_style };
    _ = try grid.open(context);
    const base = ui.Key.str("knots.space.chip");
    var toggled: ?Chip = null;
    for (chips.items, 0..) |chip, chip_index| {
        window.search.captureText(chip.label);
        const is_held = switch (chip.group) {
            .named => |name| space.target.groupIndex(name) != null,
            .unnamed => false,
        };
        const chip_style = try arena.create(ui.Style);
        const look = if (is_held) &style.group_chip_held else &style.group_chip;
        chip_style.* = look.with(.{
            .grid_cell = .{ .row = @intCast(chip_index / CHIP_COLUMNS.len), .col = @intCast(chip_index % CHIP_COLUMNS.len) },
        });
        if ((try context.interact(Button{
            .key = base.indexed(chip_index),
            .label = chip.label,
            .style = chip_style,
            .parts = .{ .label = if (is_held) &style.group_chip_label_held else &style.group_chip_label },
        })).clicked) toggled = chip;
    }
    try grid.close(context);

    const chip = toggled orelse return;
    const name = switch (chip.group) {
        .named => |name| name,
        .unnamed => |group_index| try nameUnnamedGroup(arena, profile, group_index),
    };
    if (space.target.groupIndex(name)) |at| {
        space.remove("groups", at);
    } else {
        space.appendString("groups", name);
    }
}

/// Spaces hold groups by name, so an unnamed group takes its chip's name, or the next free number.
fn nameUnnamedGroup(arena: std.mem.Allocator, profile: ProfileRef, group_index: usize) ![]const u8 {
    var number = group_index + 1;
    const name = while (true) : (number += 1) {
        const candidate = try lang.format(arena, hotkey_groups.UNNAMED_GROUP_FORMAT, .{ .n = number });
        if (!profile.target.hasHotkeyGroupNamed(candidate)) break candidate;
    };
    profile.item("hotkey_groups", group_index).set("name", name);
    return name;
}

/// Warns about each group of this space whose characters another space gets.
fn overlaps(context: *ui.Frame, items: []const config.ThumbnailSpace, index: usize) !void {
    for (items[index].groups.items, 0..) |name, held_index| {
        const winner_index = spaces.groupSpaceIn(items, name) orelse continue;
        if (winner_index == index) continue;
        const winner = &items[winner_index];
        const content = try lang.format(context.arena(), "Characters in '{group}' go to '{space}' instead.", .{ .group = name, .space = shownName(winner) });
        try widgets.boxedText(context, ui.Key.str("knots.space.overlap").indexed(held_index), content, &style.hint_box, &style.hint_warning);
    }
}

/// The space's rectangle, then Draw while it has none or Edit to move or resize it, and × to clear it.
fn regionRow(window: *Window, context: *ui.Frame, space_id: u32) !void {
    const current = region.rect(window.session, space_id);
    const shown = if (current) |rect| try lang.format(context.arena(), "{width} \u{00D7} {height} at {x}, {y}", .{
        .width = rect.width(),
        .height = rect.height(),
        .x = rect.left,
        .y = rect.top,
    }) else lang.text("Not drawn yet");
    const row = try window.widgets.openBinding(context, .src(@src()), shown);
    if (current == null) {
        if ((try context.interact(Button{ .key = .src(@src()), .label = lang.text("Draw"), .style = &style.plain_button })).clicked) window.host.startRegionSelect(space_id, false);
    } else {
        if ((try context.interact(Button{ .key = .src(@src()), .label = lang.text("Edit"), .style = &style.plain_button })).clicked) window.host.startRegionSelect(space_id, true);
    }
    if (try window.widgets.confirmCrossButton(context, .str("knots.region.clear"), lang.text("Clear Region"), current != null)) region.clear(window.session, space_id);
    try row.close(context);
}

/// The selected region is drawn last, stronger and thicker; clicking a region selects its space.
fn regionMap(window: *Window, context: *ui.Frame, items: []const config.ThumbnailSpace, initial_selected: ?usize) !void {
    var map: ScreenMap = try .init(context, .str("knots.space.map"), .large);
    const ui_state = context.ui();
    var selected = initial_selected;
    if (regionUnderMouse(&map, ui_state, items, selected)) |index| {
        ui_state.requestCursor(.pointer);
        if (ui_state.leftClicked(map.key.hash(), .within) and selected != index) {
            window.kept.placement.selected_id = items[index].id;
            selected = index;
            context.requestRedraw();
        }
    }

    const arena = context.arena();
    const hues = try space_hues.colors(arena, items);
    for (0..items.len + 1) |pass| {
        // The selected space is drawn on the last pass, over the others.
        const index = if (pass < items.len) pass else selected orelse break;
        const is_selected = selected == index;
        if (pass < items.len and is_selected) continue;
        const box = regionBox(&map, &items[index]) orelse continue;
        const hue = color_convert.fromArgb(hues[index]).value;
        const strength: f32 = if (items[index].enabled) 1 else DISABLED_SPACE_ALPHA;
        const full_tint = if (is_selected) SELECTED_TINT else screen_map.SPACE_TINT;
        const tint: screen_map.Tint = .{ .fill_alpha = full_tint.fill_alpha * strength, .outline_alpha = full_tint.outline_alpha * strength };
        try map.addTinted(arena, box, hue, tint);
        // A second outline just inside doubles the selected region's border, unless the box is too small to inset.
        if (is_selected and box[2] > 4 and box[3] > 4) try map.addTinted(arena, .{ box[0] + 1, box[1] + 1, box[2] - 2, box[3] - 2 }, hue, .{ .fill_alpha = 0, .outline_alpha = tint.outline_alpha });
        try map.addName(context, box, try liveName(window, context, items, index), if (items[index].enabled) &style.space_name else &style.space_name_off);
    }
    try map.show(context, true);
}

fn thumbnailPositionMap(window: *Window, context: *ui.Frame) !void {
    var map: ScreenMap = try .init(context, .str("knots.manual.map"), .large);
    try addHandPlaced(window, context, &map);
    try map.show(context, false);
}

fn savedPositions(context: *ui.Frame, map: *ScreenMap, profile: ProfileRef) !void {
    for (profile.target.characters.items) |character| {
        const position = character.position orelse continue;
        if (profile.target.isThumbnailHidden(character.name)) continue;
        // A space ignores the saved position.
        if (spaces.spaceFor(profile.target, character.name) != null) continue;
        const size = profile.target.handPlacedSize(character.name);
        // Scaled for the monitor the thumbnail sits on, as thumbnail/arrange.zig does.
        const monitor: ?monitor_id.MonitorId = .nearestTo(.{ .x = position.x, .y = position.y });
        const scale = geometry.dpiToScale(if (monitor) |found| found.dpi() else geometry.DEFAULT_DPI);
        const rect: geometry.Rect = .fromSized(.{
            .left = position.x,
            .top = position.y,
            .width = geometry.scalePixels(size.width, scale),
            .height = geometry.scalePixels(size.height, scale),
        });
        const box = map.frame.visibleBox(rect) orelse continue;
        try map.addSavedPosition(context, box);
    }
}

/// Running thumbnails whose character has no saved position, where their windows are now.
fn unsavedThumbnails(window: *Window, context: *ui.Frame, map: *ScreenMap, profile: ProfileRef) !void {
    const thumbnail_set = window.session.thumbnailSet() orelse return;
    for (thumbnail_set.thumbnails.items) |*thumbnail| {
        const name = thumbnail.character_name;
        if (profile.target.isThumbnailHidden(name)) continue;
        if (spaces.spaceFor(profile.target, name) != null) continue;
        if (profile.target.findCharacterConst(name)) |character| if (character.position != null) continue;
        const rect = thumbnail.windows.screenRect() orelse {
            slog.debug("Failed to read the thumbnail rect of '{s}'", .{name});
            continue;
        };
        const box = map.frame.visibleBox(rect) orelse continue;
        try map.addSavedPosition(context, box);
    }
}

/// Null for a switched-off built-in space, which the map leaves out rather than fades.
fn regionBox(map: *const ScreenMap, space: *const config.ThumbnailSpace) ?screen_math.Box {
    if (!space.enabled and isBuiltIn(space)) return null;
    return map.frame.visibleBox(spaces.rect(space) orelse return null);
}

/// The topmost region under the mouse, checked in reverse of the order regionMap draws them in.
fn regionUnderMouse(map: *const ScreenMap, ui_state: *ui.UI, items: []const config.ThumbnailSpace, selected: ?usize) ?usize {
    const point = map.mousePoint(ui_state) orelse return null;
    if (selected) |index| {
        if (regionBox(map, &items[index])) |box| if (screen_math.contains(box, point)) return index;
    }
    var index = items.len;
    while (index > 0) {
        index -= 1;
        if (selected == index) continue;
        if (regionBox(map, &items[index])) |box| if (screen_math.contains(box, point)) return index;
    }
    return null;
}
