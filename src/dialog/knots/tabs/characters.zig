//! The configuration window's Characters tab: a reorderable list beside the selected character's details, of which Simple Mode shows only the names, hotkey and thumbnail; main thread only.
const std = @import("std");
const ui = @import("ui");
const config = @import("../../../config.zig");
const ranges = @import("../../../config/ranges.zig");
const look = @import("../../../thumbnail/look.zig");
const color = @import("../../../util/color.zig");
const session = @import("../session.zig");
const bind = @import("../bind.zig");
const faces = @import("../faces.zig");
const positions = @import("../positions.zig");
const roster_mod = @import("../roster.zig");
const selection = @import("../selection.zig");
const screen_map = @import("../screen_map.zig");
const screen_math = @import("../screen_math.zig");
const style = @import("../style.zig");
const widgets = @import("../widgets.zig");
const performance = @import("performance.zig");
const chips = @import("thumbnails/chips.zig");
const picture = @import("thumbnails/picture.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");
const log = @import("../../../log.zig");

const ScreenMap = screen_map.ScreenMap;
const Rect = ui.component.Rect;
const Text = ui.component.Text;
const ProfileRef = session.Ref(config.Config);
const CharacterRef = session.Ref(config.Character);
const Window = window_mod.Window;
const slog = log.Scoped("dialog_knots");

const ROW_KEY: ui.Key = .str("knots.roster.row");
/// What a row shows before the character's name.
const ROW_LEAD_WIDTH = style.ROSTER_GRIP_WIDTH + style.roster_row.gap.? + style.FACE_SIZE;
/// How big, in preview pixels, a saved position is marked when it was saved without a size.
const POSITION_MARKER_SIZE = 6;
/// The thumbnail's name colour is saved without alpha, which a swatch reads as transparent.
const OPAQUE = 0xFF000000;

const HIDE_FLAGS = [_]Flag{
    .{ .field = "hide_thumbnail", .label = "Hide Thumbnail", .hint = "Its row in the Client List still shows." },
    .{ .field = "hide_from_client_list", .label = "Hide From Client List", .hint = "Its thumbnail still shows." },
};
const EXCEPTION_FLAGS = [_]Flag{
    .{ .field = "exclude_from_auto_move", .label = "Never Move Its Window", .hint = "Restore Saved Position skips it." },
    .{ .field = "exclude_from_minimize", .label = "Never Auto-Minimize", .hint = "It stays open in the background." },
    .{ .field = "exclude_from_close_all", .label = "Keep Open on Close All", .hint = "The Close All key skips it." },
} ++ (if (performance.HAS_CPU_PRIORITY) [_]Flag{
    .{ .field = "exclude_from_cpu_priority", .label = "Never Lower CPU Priority", .hint = "It's never slowed down in the background." },
} else [_]Flag{}) ++ [_]Flag{
    .{ .field = "notifications_muted", .label = "No Alerts", .hint = "Silences game and chat alerts." },
    .{ .field = "exclude_from_chat_alerts", .label = "No Chat Alerts", .hint = "It still gets game alerts." },
};

const Flag = struct { field: []const u8, label: []const u8, hint: []const u8 };

/// Kept from one opening of the window to the next.
pub const Kept = struct {
    selected: selection.Selection = .{},
};

pub fn show(window: *Window, context: *ui.Frame) !void {
    const profile = window.session.profile();
    const character_count = profile.target.characters.items.len;
    if (character_count == 0) return emptyState(window, context, profile);
    window.kept.characters.selected.clamp(character_count);
    const logged_in_names = try positions.openClients(window.session, context.arena());
    var bench = try window.widgets.openBench(context, "Characters");
    try roster(window, context, profile, logged_in_names);
    try bench.openDetail(context);
    try detail(window, context, profile, logged_in_names);
    try bench.close(context);
}

/// Instead of the list and details, until there's a character.
fn emptyState(window: *Window, context: *ui.Frame, profile: ProfileRef) !void {
    const state = try window.widgets.openEmptyBench(context, "Characters", "No characters yet", "They're added on their own as their EVE clients log in.");
    if (try widgets.glyphButton(context, .str("knots.characters.empty.open"), .import, "Add Open Clients", &style.add_button, false)) try populateFromClients(window, context, profile);
    if (try widgets.glyphButton(context, .str("knots.characters.empty.add"), .add, "Add Manually", &style.add_button, false)) {
        if (profile.append("characters", .{})) |added| window.kept.characters.selected.index = added.index;
    }
    try state.close(context);
}

fn roster(window: *Window, context: *ui.Frame, profile: ProfileRef, logged_in_names: []const []const u8) !void {
    const characters = profile.target.characters.items;
    const list = try window.widgets.openRoster(context, .str("knots.characters.roster"));
    var order: widgets.ReorderList = .begin(&window.widgets, context, ROW_KEY, characters.len, 0);
    for (characters, 0..) |*character, index| {
        try window.widgets.reorderRow(context, ROW_KEY, index);
        if (try order.next(context, index)) try characterRow(window, context, character, index, logged_in_names, null);
    }
    if (try order.end(context)) |lifted| {
        const lifted_style = try order.liftedStyle(context, list.rowsKey(), roster_mod.rowStyle(lifted == window.kept.characters.selected.index));
        try characterRow(window, context, &characters[lifted], lifted, logged_in_names, lifted_style);
    }
    const action = try list.close(context, .{
        .add_label = "Add a Character by Name",
        .has_open_clients = true,
        .note = "Added as they log in. Sets the order in the Client List and when cycling.",
    });

    if (window.widgets.reorderFinish(context, ROW_KEY, characters.len)) |moved| {
        profile.move("characters", moved.from_index, moved.before_index);
        window.kept.characters.selected.afterMove(moved.from_index, moved.before_index);
    }
    // After the reorder, which reads `characters`, since adding can move the list.
    switch (action) {
        .none => {},
        .add => {
            if (profile.append("characters", .{})) |added| window.kept.characters.selected.index = added.index;
        },
        .add_open_clients => try populateFromClients(window, context, profile),
    }
}

/// `lifted_style` while it's being dragged, otherwise the roster's own; `logged_in_names` borrows from positions.openClients.
fn characterRow(window: *Window, context: *ui.Frame, character: *const config.Character, index: usize, logged_in_names: []const []const u8, lifted_style: ?*const ui.Style) !void {
    const row: roster_mod.Row = try .open(&window.widgets, context, ROW_KEY.indexed(index), index == window.kept.characters.selected.index, lifted_style);
    if (row.is_picked) window.kept.characters.selected.index = index;
    try row.showGrip(context);
    try faces.show(window, context, ui.Key.str("knots.roster.face").indexed(index), character.name, .small, positions.isListed(logged_in_names, character.name));
    try row.close(context, try rosterName(window, context, index), ROW_LEAD_WIDTH, .{ .keys = character.hotkey, .conflicts = window.hotkey.conflicts });
}

fn rosterName(window: *Window, context: *ui.Frame, index: usize) ![]const u8 {
    const name = try window.bind.liveText(context, window.session.profile().item("characters", index), "name");
    return if (name.len > 0) name else try lang.format(context.arena(), "Character {n}", .{ .n = index + 1 });
}

fn detail(window: *Window, context: *ui.Frame, profile: ProfileRef, logged_in_names: []const []const u8) !void {
    const index = window.kept.characters.selected.index;
    const character = profile.item("characters", index);
    const is_removed = try identity(window, context, profile, character, logged_in_names);

    const is_simple_mode = window.session.global().get("simple_mode");
    var columns = try window.widgets.openColumns(context, .str("knots.character.columns"));
    try thumbnail(window, context, character, is_simple_mode);
    try columns.next(context);
    try directHotkey(window, context, character);
    if (!is_simple_mode) {
        try windowPosition(window, context, character);
        const exceptions = try window.widgets.openCard(context, "Exceptions", .{ .hint = "What this client skips, even when it's on for the others." });
        try toggles(window, context, character, &EXCEPTION_FLAGS);
        try exceptions.close(context);
    }
    try columns.close(context);

    if (is_removed) {
        profile.remove("characters", index);
        window.kept.characters.selected.afterRemove(index, profile.target.characters.items.len);
    }
}

/// The character's face and names; returns whether removing the character was confirmed.
fn identity(window: *Window, context: *ui.Frame, profile: ProfileRef, character: CharacterRef, logged_in_names: []const []const u8) !bool {
    const arena = context.arena();
    const name = try arena.dupe(u8, character.get("name"));
    const card = Rect{ .key = .str("knots.character.head"), .style = &style.bench_head };
    _ = try card.open(context);
    try faces.show(window, context, .str("knots.character.face"), name, .large, positions.isListed(logged_in_names, name));

    const fields = try window.widgets.openHeadFields(context, .str("knots.character.fields"));
    const name_field = try window.widgets.openField(context, .str("knots.character.name"), "Character Name", "Matched to the client's window.");
    try window.bind.textBox(context, character, "name", "Character Name");
    try name_field.close(context);
    const display_field = try window.widgets.openField(context, .str("knots.character.display_name"), "Display Name", "Shown on the thumbnail and spoken.");
    try window.bind.textBox(context, character, "display_name", "Same as character name");
    try display_field.close(context);
    try fields.close(context);

    const shown_name = try rosterName(window, context, character.index);
    const remove_box = Rect{ .key = .str("knots.character.remove_box"), .style = try removeBoxStyle(context) };
    _ = try remove_box.open(context);
    const is_removed = try window.widgets.deleteButton(context, .str("knots.character.remove"), try lang.format(arena, "Remove {name}", .{ .name = shown_name }));
    try remove_box.close(context);
    try card.close(context);

    const name_box = bind.boxKey(character, "name");
    const taken = try characterNames(arena, profile.target.characters.items);
    if (try window.suggest.openClients(window.session, context, name_box, window.bind.typedText(name_box), taken)) |picked| character.set("name", picked);
    return is_removed;
}

/// Starts below a field's label, so the button in it is level with the field's box, as on the Hotkey Groups tab.
fn removeBoxStyle(context: *ui.Frame) !*const ui.Style {
    const lowered = try context.arena().create(ui.Style);
    lowered.* = .{ .padding = .init(try widgets.lineHeight(context, &style.field_label) + style.field.gap.?, 0, 0, 0) };
    return lowered;
}

/// Borrows each name from `characters`.
fn characterNames(arena: std.mem.Allocator, characters: []const config.Character) ![]const []const u8 {
    const names = try arena.alloc([]const u8, characters.len);
    for (characters, names) |character, *name| name.* = character.name;
    return names;
}

fn thumbnail(window: *Window, context: *ui.Frame, character: CharacterRef, is_simple_mode: bool) !void {
    const card = try window.widgets.openCard(context, "Thumbnail", .{ .hint = "Only for this character." });
    try preview(window, context, character);
    // Simple Mode has no thumbnail spaces.
    window.widgets.describeRow(if (is_simple_mode) "Blank follows Thumbnails." else "Thumbnail spaces ignore it.");
    try thumbnailSize(window, context, character);
    try opacity(window, context, character);
    try pictureChoice(window, context, character);
    try colors(window, context, character);
    try toggles(window, context, character, &HIDE_FLAGS);
    try card.close(context);
}

fn directHotkey(window: *Window, context: *ui.Frame, character: CharacterRef) !void {
    const card = try window.widgets.openNamedCard(context, "Keys:character", "Keys", .{});
    try window.hotkey.describeRow(context, &.{character.get("hotkey")}, "Brings this client to the front.");
    const row = try window.widgets.openWrappingBinding(context, .str("knots.character.hotkey"), "Direct Hotkey");
    try window.hotkey.field(context, character, "hotkey");
    try row.close(context);
    try card.close(context);
}

fn toggles(window: *Window, context: *ui.Frame, character: CharacterRef, comptime flags: []const Flag) !void {
    inline for (flags) |flag| {
        window.widgets.describeRow(flag.hint);
        try window.bind.toggle(context, character, flag.field, flag.label);
    }
}

/// The character's thumbnail while its client has focus.
fn preview(window: *Window, context: *ui.Frame, character: CharacterRef) !void {
    const profile = window.session.profile().target;
    const inherited = &profile.thumbnail;
    const own_size: config.CharacterThumbnailSize = character.get("thumbnail_size") orelse .{};
    const size = picture.sizeOf(own_size.width orelse inherited.width, own_size.height orelse inherited.height);
    const scale = picture.scaleToFit(size, style.PREVIEW_STRIP_ROOM);
    const stage_size = picture.scaledSize(size, scale);
    const borders: config.CharacterBorderColors = character.get("border_colors") orelse .{};
    const is_live = character.get("preview").showsLive(inherited.show_live_preview);

    const box = Rect{ .key = .str("knots.character.preview"), .style = &style.preview_strip };
    _ = try box.open(context);
    const strip = Rect{ .key = .str("knots.character.preview.strip"), .style = &style.preview_strip_fill };
    _ = try strip.open(context);
    const key: ui.Key = .str("knots.character.preview.stage");
    const fill: picture.Fill = if (is_live) .live else .{ .blank = character.get("blank_thumbnail_color") orelse blankFallback(window, character) };
    const thumbnail_opacity = character.get("opacity") orelse inherited.thumbnail_opacity;
    const stage = try picture.open(window, context, key, stage_size, fill, thumbnail_opacity);
    try previewTexts(window, context, character, key, thumbnail_opacity, stage_size, scale);
    if (inherited.show_border_when_focused) try picture.border(context, key.indexed(2), .{ .width = inherited.border_width, .style = inherited.border_style, .color = borders.active_border_color orelse profile.focusedBorderColor() }, stage_size, scale);
    try stage.close(context);
    try strip.close(context);
    try box.close(context);
}

/// The two texts that depend on the character.
fn previewTexts(window: *Window, context: *ui.Frame, character: CharacterRef, key: ui.Key, thumbnail_opacity: u8, stage_size: [2]f32, scale: f32) !void {
    var name_look = chips.look(window, .character_name, thumbnail_opacity);
    if (name_look.is_shown) {
        if (character.get("name_color")) |own_color| name_look.color = color.withRgb(name_look.color, own_color);
        const display_name = try window.bind.liveText(context, character, "display_name");
        const shown_name = if (display_name.len > 0) display_name else try rosterName(window, context, character.index);
        try picture.text(context, key.indexed(3), name_look, shown_name, stage_size, scale, scale);
    }
    const badge_look = chips.look(window, .group_badge, thumbnail_opacity);
    if (badge_look.is_shown) {
        const badge = try look.groupBadgeLabel(context.arena(), window.session.profile().target, character.get("name"));
        if (badge.len > 0) try picture.text(context, key.indexed(4), badge_look, badge, stage_size, scale, scale);
    }
}

/// Unset follows the Thumbnails tab's size, shown greyed in the empty box; either box alone overrides that half.
fn thumbnailSize(window: *Window, context: *ui.Frame, character: CharacterRef) !void {
    const inherited = &window.session.profile().target.thumbnail;
    const arena = context.arena();
    const row = try window.widgets.openWrappingBinding(context, .str("knots.character.size"), "Thumbnail Size");
    const size: config.CharacterThumbnailSize = character.get("thumbnail_size") orelse .{};
    var next = size;
    window.widgets.useRowPart(lang.text("Width"));
    switch (try window.bind.optionalUnitValueBox(context, ui.Key.str("knots.character.width").indexed(character.index), size.width, try arena.print("{d}", .{inherited.width}), "px")) {
        .unchanged => {},
        .cleared => next.width = null,
        .value => |width| next.width = width,
    }
    try context.e(Text{ .selectable = false, .key = .src(@src()), .content = "\u{00D7}", .style = &style.muted_text });
    window.widgets.useRowPart(lang.text("Height"));
    switch (try window.bind.optionalUnitValueBox(context, ui.Key.str("knots.character.height").indexed(character.index), size.height, try arena.print("{d}", .{inherited.height}), "px")) {
        .unchanged => {},
        .cleared => next.height = null,
        .value => |height| next.height = height,
    }
    try row.close(context);
    if (!std.meta.eql(next, size)) character.set("thumbnail_size", if (next.width == null and next.height == null) null else next);
}

/// Unset follows the Thumbnails tab's opacity; moving the slider gives the character its own.
fn opacity(window: *Window, context: *ui.Frame, character: CharacterRef) !void {
    const inherited = window.session.profile().target.thumbnail.thumbnail_opacity;
    const key = ui.Key.str("knots.character.opacity").indexed(character.index);
    const row = try window.widgets.openWrappingBinding(context, key, "Opacity");
    const range: widgets.SliderRange = .{ .min = ranges.OPACITY[0], .max = ranges.OPACITY[1] };
    switch (try window.bind.optionalPercentSlider(context, key, character.get("opacity"), inherited, range, "Follows Thumbnails")) {
        .unchanged => {},
        .cleared => character.set("opacity", null),
        .value => |value| character.set("opacity", @as(u8, @intCast(value))),
    }
    try row.close(context);
}

/// With the blank colour's swatch before the choice while the character ends up blank.
fn pictureChoice(window: *Window, context: *ui.Frame, character: CharacterRef) !void {
    const choice = character.get("preview");
    const choices = comptime std.enums.values(@TypeOf(choice));
    window.widgets.describeRow("Default follows Thumbnails.");
    const row = try window.widgets.openWrappingBinding(context, ui.Key.str("knots.character.picture").indexed(character.index), "Picture");
    if (!choice.showsLive(window.session.profile().target.thumbnail.show_live_preview)) {
        window.widgets.useRowPart(lang.text("Blank Color"));
        if (try window.widgets.optionalColorBox(context, ui.Key.str("knots.character.blank_color").indexed(character.index), character.get("blank_thumbnail_color"), blankFallback(window, character) | OPAQUE)) |change| {
            character.set("blank_thumbnail_color", change.color());
        }
        window.widgets.useRowPart(null);
    }
    const current = std.mem.findScalar(@TypeOf(choice), choices, choice) orelse 0;
    if (try window.widgets.segmented(context, ui.Key.str("knots.character.picture.options").indexed(character.index), &.{ "Default", "Live", "Blank" }, current)) |picked| {
        character.set("preview", choices[picked]);
    }
    try row.close(context);
}

/// What an unset blank colour follows, from the configured border colour since unique ones aren't known here.
fn blankFallback(window: *Window, character: CharacterRef) u32 {
    const profile = window.session.profile().target;
    const own_border = if (character.get("border_colors")) |borders| borders.active_border_color else null;
    return profile.thumbnail.blankFill(own_border orelse profile.focusedBorderColor());
}

/// Each follows the Thumbnails tab until it's set.
fn colors(window: *Window, context: *ui.Frame, character: CharacterRef) !void {
    const profile = window.session.profile().target;
    const inherited = &profile.thumbnail;
    const borders: config.CharacterBorderColors = character.get("border_colors") orelse .{};
    var next = borders;
    const grid = Rect{ .key = .str("knots.character.colors"), .style = &style.color_grid };
    _ = try grid.open(context);
    const upper = Rect{ .key = .str("knots.character.colors.upper"), .style = &style.color_cells };
    _ = try upper.open(context);
    if (try window.widgets.optionalColorCell(context, ui.Key.str("knots.character.active").indexed(character.index), "Focused Border", borders.active_border_color, profile.focusedBorderColor())) |change| {
        next.active_border_color = change.color();
    }
    if (try window.widgets.optionalColorCell(context, ui.Key.str("knots.character.hover").indexed(character.index), "Hover Border", borders.hover_border_color, inherited.hover_border_color)) |change| {
        next.hover_border_color = change.color();
    }
    try upper.close(context);
    const lower = Rect{ .key = .str("knots.character.colors.lower"), .style = &style.color_cells };
    _ = try lower.open(context);
    if (try window.widgets.optionalColorCell(context, ui.Key.str("knots.character.inactive").indexed(character.index), "Inactive Border", borders.inactive_border_color, inherited.inactive_border_color)) |change| {
        next.inactive_border_color = change.color();
    }
    if (try window.widgets.optionalColorCell(context, ui.Key.str("knots.character.name_color").indexed(character.index), "Name", character.get("name_color"), inherited.character_name_text.color | OPAQUE)) |change| {
        character.set("name_color", change.color());
    }
    try lower.close(context);
    try grid.close(context);
    if (!std.meta.eql(next, borders)) character.set("border_colors", if (std.meta.eql(next, config.CharacterBorderColors{})) null else next);
}

/// Saved at once for the running profile, like a drag; Save Current needs the character's client open.
fn windowPosition(window: *Window, context: *ui.Frame, character: CharacterRef) !void {
    const card = try window.widgets.openNamedCard(context, "Window Position:character", "Window Position", .{});
    const content = Rect{ .key = .str("knots.character.position"), .style = &style.saved_position };
    _ = try content.open(context);
    const map = Rect{ .key = .str("knots.character.position.map_box"), .style = &style.saved_position_map };
    _ = try map.open(context);
    try positionMap(context, character);
    try map.close(context);

    const text = Rect{ .key = .str("knots.character.position.text"), .style = &style.saved_position_text };
    _ = try text.open(context);
    try context.e(Text{ .selectable = false, .key = .src(@src()), .content = try placeText(context.arena(), character), .style = &style.saved_position_place });
    const hint = try placeHint(context.arena(), character);
    window.search.captureText(hint);
    try context.e(Text{ .selectable = false, .key = .src(@src()), .content = hint, .style = &style.row_hint });
    try positionButtons(window, context, character);
    try text.close(context);
    try content.close(context);
    try card.close(context);
}

/// Where the saved position is, in `arena`.
fn placeText(arena: std.mem.Allocator, character: CharacterRef) ![]const u8 {
    const saved = character.get("window_position") orelse return lang.text("Not set");
    if (screen_map.monitorPoint(saved)) |place| return lang.format(arena, "Monitor {n} at {x}, {y}", .{ .n = place.number, .x = place.x, .y = place.y });
    return lang.format(arena, "Off every monitor, at {x}, {y}", .{ .x = saved.x, .y = saved.y });
}

/// What the saved position is for, or how to save one, in `arena`.
fn placeHint(arena: std.mem.Allocator, character: CharacterRef) ![]const u8 {
    if (character.get("window_position") == null) return lang.text("Place its window, then save it.");
    const size = character.get("window_size") orelse return lang.text("Where its window opens.");
    return lang.format(arena, "{width} \u{00D7} {height}, where this client's window goes when it opens.", .{ .width = size.width, .height = size.height });
}

fn positionButtons(window: *Window, context: *ui.Frame, character: CharacterRef) !void {
    const name = character.get("name");
    const buttons = Rect{ .key = .str("knots.character.position.buttons"), .style = &style.saved_position_buttons };
    _ = try buttons.open(context);
    if (try widgets.glyphButton(context, ui.Key.str("knots.character.position.set").indexed(character.index), .crosshair, "Save Current", &style.add_button, false)) {
        if (positions.set(window.session, name)) {
            window.status.show(.success, "Window position saved", .{});
        } else |err| {
            slog.err("Failed to save the window position of '{s}': {}", .{ name, err });
            window.status.show(.failure, "Failed to save: {err}", .{ .err = err });
        }
    }
    if (character.get("window_position") != null and try window.widgets.confirmButton(context, ui.Key.str("knots.character.position.clear").indexed(character.index), "Clear", "Confirm", &style.danger_button, &style.confirm_button)) {
        positions.clear(window.session, name) catch |err| {
            slog.err("Failed to clear the window position of '{s}': {}", .{ name, err });
            window.status.show(.failure, "Failed to save: {err}", .{ .err = err });
        };
    }
    try buttons.close(context);
}

/// Every monitor with the saved window on it, or a marker at its top-left when it was saved without a size.
fn positionMap(context: *ui.Frame, character: CharacterRef) !void {
    var map: ScreenMap = try .init(context, .str("knots.character.position.map"), .tiny);
    if (character.get("window_position")) |position| {
        const size = character.get("window_size");
        const width = if (size) |saved| saved.width else 0;
        const height = if (size) |saved| saved.height else 0;
        const window_box = map.frame.box(.fromSized(.{ .left = position.x, .top = position.y, .width = width, .height = height }));
        const box: screen_math.Box = if (window_box[2] >= 1 and window_box[3] >= 1) window_box else .{ window_box[0], window_box[1], POSITION_MARKER_SIZE, POSITION_MARKER_SIZE };
        try map.addSavedPosition(context, box);
    }
    try map.show(context, false);
}

/// Adds every logged-in client that isn't listed yet.
fn populateFromClients(window: *Window, context: *ui.Frame, profile: ProfileRef) !void {
    const names = positions.clientsNotIn(window.session, &window.status, context.arena(), try characterNames(context.arena(), profile.target.characters.items)) orelse return;
    var added_count: usize = 0;
    for (names) |name| {
        const added = profile.append("characters", .{}) orelse break;
        added.set("name", name);
        added_count += 1;
    }
    if (added_count > 0) {
        window.status.show(.success, "Added {n} character(s) from open EVE clients", .{ .n = added_count });
    } else {
        window.status.show(.info, "All open EVE clients are already in the list", .{});
    }
}
