//! The Overview's list of every hotkey that has a key, each row opening where it's set; main thread only.
const std = @import("std");
const ui = @import("ui");
const key_list = @import("../../../config/key_list.zig");
const bindings = @import("../../../hotkeys/bindings.zig");
const strings = @import("../../../util/strings.zig");
const hotkey = @import("../hotkey.zig");
const labels = @import("../labels.zig");
const profiles = @import("../profiles.zig");
const style = @import("../style.zig");
const tab = @import("../tab.zig");
const widgets = @import("../widgets.zig");
const app_hotkeys = @import("app_hotkeys.zig");
const hotkey_groups = @import("hotkey_groups.zig");
const hotkeys = @import("hotkeys.zig");
const rows = @import("hotkeys/rows.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");

const Button = ui.component.Button;
const Rect = ui.component.Rect;
const Text = ui.component.Text;
const KeyList = key_list.KeyList;
const Window = window_mod.Window;

const LIST_KEY: ui.Key = .str("knots.overview.hotkeys");
const HEADING_KEY: ui.Key = .str("knots.overview.hotkeys.heading");
const ROW_KEY: ui.Key = .str("knots.overview.hotkeys.row");
/// In a shorter window the page scrolls too.
const MIN_LIST_HEIGHT = 200;
/// Kept for a row's name before its key caps are drawn compact.
const MIN_NAME_WIDTH = 120;

/// In the order they're listed.
const Heading = enum {
    groups,
    characters,
    clients,
    app,
    outside_eve,

    fn label(self: Heading) []const u8 {
        return switch (self) {
            .groups => "GROUPS",
            .characters => "CHARACTERS",
            .clients => "CLIENTS",
            .app => "APP",
            .outside_eve => "OUTSIDE EVE",
        };
    }
};

/// What a row's click opens.
const Target = union(enum) {
    /// An index into the profile's hotkey groups.
    group: usize,
    /// An index into the profile's characters.
    character: usize,
    place: widgets.Place,
};

const Half = struct {
    /// English; empty for a hotkey that isn't half of a pair.
    direction: []const u8 = "",
    keys: KeyList,
};

const Item = struct {
    /// Already translated, or the user's own name for it.
    name: []const u8,
    /// Only those with a key; lives in the frame arena.
    halves: []const Half,
    target: Target,
};

/// Built each frame in its arena, so there's nothing to free.
const Listing = struct {
    /// Borrows the window whose settings it lists.
    window: *Window,
    arena: std.mem.Allocator,
    mode: tab.Mode,
    items: std.EnumArray(Heading, std.ArrayList(Item)) = .initFill(.empty),

    /// Simple Mode lists only the hotkeys that stay registered in it.
    fn init(window: *Window, arena: std.mem.Allocator) !Listing {
        const mode: tab.Mode = .current(window.session.global().target);
        var listing: Listing = .{ .window = window, .arena = arena, .mode = mode };
        try listing.addGroups();
        for (window.session.profile().target.characters.items, 0..) |*character, index| {
            try listing.add(.characters, character.name, &.{.{ .keys = character.hotkey }}, .{ .character = index });
        }
        try listing.addCards(.clients, .hotkeys, &hotkeys.CARDS);
        try listing.addCards(.app, .app_hotkeys, &app_hotkeys.APP_CARDS);
        if (mode != .simple) try listing.addOwnEntries();
        return listing;
    }

    fn isEmpty(self: *const Listing) bool {
        for (self.items.values) |items| {
            if (items.items.len > 0) return false;
        }
        return true;
    }

    fn addGroups(self: *Listing) !void {
        for (self.window.session.profile().target.hotkey_groups.items, 0..) |*group, index| {
            const name = try hotkey_groups.shownName(self.arena, group, index);
            const target: Target = .{ .group = index };
            try self.add(.groups, name, &.{ .{ .direction = "Backward", .keys = group.backward_key }, .{ .direction = "Forward", .keys = group.forward_key } }, target);
            if (self.mode == .simple) continue;
            inline for (hotkey_groups.ACTION_KEYS) |action| {
                try self.add(.groups, try self.arena.print("{s}: {s}", .{ name, lang.text(action.label) }), &.{.{ .keys = @field(group, action.field) }}, target);
            }
        }
    }

    /// `page`: where `cards` are, except that Simple Mode has them all on its one page.
    fn addCards(self: *Listing, heading: Heading, page: tab.Page, comptime cards: []const rows.Card) !void {
        inline for (cards) |card| {
            const settings = rows.settingsOf(self.window, card);
            const target: Target = .{ .place = .{ .page = if (self.mode == .simple) .hotkeys else page, .section = widgets.sectionKey(card.title) } };
            inline for (card.rows) |row| {
                const field = comptime switch (row) {
                    .binding => |binding| binding.field,
                    .pair => |pair| pair.previous,
                };
                if (self.mode != .simple or comptime bindings.bindingOf(field).is_simple) {
                    const name = lang.text(comptime labels.hotkeyLabel(field).text);
                    switch (row) {
                        .binding => try self.add(heading, name, &.{.{ .keys = settings.get(field) }}, target),
                        .pair => |pair| try self.add(heading, name, &.{ .{ .direction = "Backward", .keys = settings.get(pair.previous) }, .{ .direction = "Forward", .keys = settings.get(pair.next) } }, target),
                    }
                }
            }
        }
    }

    /// The profiles, programs and web pages with hotkeys of their own.
    fn addOwnEntries(self: *Listing) !void {
        const global = self.window.session.global().target;
        const names = profiles.list(self.window);
        for (global.profile_switch_hotkeys.items) |*entry| {
            // Its profile is gone, so the Hotkeys tab has no row for it either.
            if (strings.indexOfString(names, entry.target_profile) == null) continue;
            const name = try lang.format(self.arena, "Switch to: {name}", .{ .name = profiles.displayName(entry.target_profile) });
            try self.add(.app, name, &.{.{ .keys = entry.hotkey }}, .{ .place = app_hotkeys.PROFILES_PLACE });
        }
        try self.addCards(.outside_eve, .app_hotkeys, &.{app_hotkeys.OUTSIDE_CARD});
        for (global.app_hotkeys.items) |*app| {
            const name = if (app.executable_name.len > 0) app.executable_name else lang.text("Not set");
            try self.add(.outside_eve, name, &.{.{ .keys = app.hotkey }}, .{ .place = app_hotkeys.OUTSIDE_PLACE });
        }
        for (global.url_hotkeys.items) |*page| {
            try self.add(.outside_eve, app_hotkeys.withoutScheme(page.url), &.{.{ .keys = page.hotkey }}, .{ .place = app_hotkeys.OUTSIDE_PLACE });
        }
    }

    /// Leaves out what has no key.
    fn add(self: *Listing, heading: Heading, name: []const u8, halves: []const Half, target: Target) !void {
        var bound: std.ArrayList(Half) = .empty;
        for (halves) |half| {
            if (!half.keys.isEmpty()) try bound.append(self.arena, half);
        }
        if (bound.items.len == 0) return;
        try self.items.getPtr(heading).append(self.arena, .{ .name = name, .halves = bound.items, .target = target });
    }
};

/// Draws nothing until something has a key.
pub fn show(window: *Window, context: *ui.Frame) !void {
    const listing: Listing = try .init(window, context.arena());
    if (listing.isEmpty()) return;
    const card = try window.widgets.openCard(context, "Your Hotkeys", .{ .link = .{ .page = .hotkeys } });
    // Stacked columns leave the page long already, so the list is shown whole and only the page scrolls.
    const list = if (window.widgets.open.are_columns_stacked) try window.widgets.openScrollPane(context, LIST_KEY, style.table_scroll) else try window.widgets.openTableScroll(context, LIST_KEY, MIN_LIST_HEIGHT);
    var is_first = true;
    for (std.enums.values(Heading)) |heading| {
        const items = listing.items.get(heading).items;
        if (items.len == 0) continue;
        try widgets.boxedText(context, HEADING_KEY.indexed(@backingInt(heading)), heading.label(), if (is_first) &style.table_group_header else &style.table_group_header_next, &style.table_group_title);
        is_first = false;
        for (items, 0..) |*item, index| try itemRow(window, context, ROW_KEY.indexed(@backingInt(heading)).indexed(index), item);
    }
    try list.close(context);
    try card.close(context);
}

fn itemRow(window: *Window, context: *ui.Frame, key: ui.Key, item: *const Item) !void {
    const button = Button{ .key = key, .style = &style.bound_key_row };
    const response = try widgets.openRosterRow(context, button);
    try context.ui().setAccessibilityName(response.id, item.name);

    var caps_room = window.widgets.columnRowRoom() - MIN_NAME_WIDTH;
    for (item.halves) |half| {
        caps_room -= comptime style.bound_key_row.gap.?;
        if (half.direction.len > 0) caps_room -= try widgets.textWidth(context, lang.text(half.direction), &style.muted_text) + comptime style.cycle_key.gap.?;
    }
    const half_room = caps_room / @as(f32, @floatFromInt(item.halves.len));
    var name_room = MIN_NAME_WIDTH + caps_room;
    for (item.halves) |half| name_room -= try hotkey.shownWidth(context, half.keys, half_room);
    try context.e(Text{ .selectable = false, .key = widgets.partKey(key, .label), .content = try widgets.fittedText(context, item.name, &style.table_name, name_room), .style = &style.table_name });

    for (item.halves, 0..) |half, index| {
        const holder = Rect{ .key = widgets.partKey(key, .keycap).indexed(index), .style = &style.cycle_key };
        _ = try holder.open(context);
        if (half.direction.len > 0) try context.e(Text{ .selectable = false, .key = holder.key.indexed(1), .content = lang.text(half.direction), .style = &style.muted_text });
        _ = try hotkey.showKeys(context, holder.key.indexed(2), half.keys, window.hotkey.conflicts, half_room);
        try holder.close(context);
    }
    try button.close(context);
    if (response.clicked) openTarget(window, context, item.target);
}

fn openTarget(window: *Window, context: *ui.Frame, target: Target) void {
    switch (target) {
        .group => |index| {
            window.kept.hotkey_groups.selected.index = index;
            window.widgets.requestPlace(context, .{ .page = .hotkey_groups });
        },
        .character => |index| {
            window.kept.characters.selected.index = index;
            window.widgets.requestPlace(context, .{ .page = .characters });
        },
        .place => |place| window.widgets.requestPlace(context, place),
    }
}
