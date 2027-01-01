//! The open tab's name and what it's for, its pages where it has several, and the settings the whole tab hangs on; main thread only.
const std = @import("std");
const ui = @import("ui");
const hotkeys = @import("tabs/hotkeys.zig");
const style = @import("style.zig");
const widgets = @import("widgets.zig");
const tab_mod = @import("tab.zig");
const lang = @import("../../lang/lang.zig");
const window_mod = @import("window.zig");

const Rect = ui.component.Rect;
const Text = ui.component.Text;
const Button = ui.component.Button;
const Mode = tab_mod.Mode;
const Page = tab_mod.Page;
const Tab = tab_mod.Tab;
const Window = window_mod.Window;

/// In types.ViewMode's order.
const VIEW_MODE_LABELS = [_][]const u8{ "Thumbnails", "Client List", "Both", "None" };
const VIEW_MODE_LABEL = "Show Clients As";
/// In types.PlacementMode's order.
const PLACEMENT_MODE_LABELS = [_][]const u8{ "By Hand", "By Thumbnail Spaces" };
/// A page narrower than this leaves out the label before the choice at its right end, which the choices make clear.
const LABELLED_LEAST_WIDTH: f32 = 860;

/// Returns the page picked.
pub fn show(window: *Window, context: *ui.Frame, mode: Mode, open_page: Page) !?Page {
    const tab = open_page.tab();
    const head = Rect{ .key = .src(@src()), .style = &style.page_head };
    _ = try head.open(context);
    const text = Rect{ .key = .src(@src()), .style = &style.page_head_text };
    _ = try text.open(context);
    const title = Rect{ .key = .src(@src()), .style = &style.page_title_row };
    _ = try title.open(context);
    try context.e(Text{ .selectable = false, .key = .src(@src()), .content = lang.text(tab.label()), .style = &style.page_title });
    try masterSwitch(window, context, tab);
    try title.close(context);
    const shown_description = description(window, tab);
    if (shown_description.len > 0) try context.e(Text{ .selectable = false, .key = .src(@src()), .content = lang.text(shown_description), .style = &style.page_description });
    try text.close(context);
    try controls(window, context, mode, open_page);
    const picked = try pagePicker(window, context, mode, open_page);
    try head.close(context);
    return picked;
}

/// Whether `page` is on offer and the search, if there is one, matches it.
pub fn isListed(window: *const Window, page: Page, mode: Mode) bool {
    return page.isOffered(mode) and window.search.pageHasMatches(page);
}

/// Says what's going on instead while the tab's feature is off.
fn description(window: *Window, tab: Tab) []const u8 {
    const view_mode = window.session.profile().target.display.view_mode;
    const nothing_shown = "Off. Clients aren't shown anywhere; hotkeys and alerts keep working.";
    return switch (tab) {
        .thumbnails => switch (view_mode) {
            .thumbnails, .thumbnails_and_list => tab.description(),
            .client_list => "Off. Clients show in the Client List only.",
            .nothing => nothing_shown,
        },
        .client_list => switch (view_mode) {
            .client_list, .thumbnails_and_list => tab.description(),
            .thumbnails => "Off. Clients show as thumbnails only.",
            .nothing => nothing_shown,
        },
        .placement => if (view_mode.showsThumbnails()) tab.description() else "Thumbnails aren't shown, so only the panels have settings here.",
        .overview, .general, .characters, .hotkey_groups, .client_windows, .performance, .map, .intel, .hotkeys, .mouse, .notifications, .event_alerts, .chat_alerts, .notification_history => tab.description(),
    };
}

/// Beside the tab's name, for a tab about one feature that's simply on or off.
fn masterSwitch(window: *Window, context: *ui.Frame, tab: Tab) !void {
    const was_aligned = window.widgets.useAlignedRows(true);
    defer _ = window.widgets.useAlignedRows(was_aligned);
    const previous_name = window.widgets.useControlName(lang.text(tab.label()));
    defer _ = window.widgets.useControlName(previous_name);
    switch (tab) {
        .map => try window.bind.toggle(context, window.session.profile().child("map_panel"), "show", ""),
        .overview, .general, .characters, .hotkey_groups, .client_windows, .performance, .thumbnails, .client_list, .placement, .intel, .hotkeys, .mouse, .notifications, .event_alerts, .chat_alerts, .notification_history => {},
    }
}

/// The open tab's pages that are on offer; nothing for a lone one, which goes by the tab's name.
fn pagePicker(window: *Window, context: *ui.Frame, mode: Mode, open_page: Page) !?Page {
    var pages: std.ArrayList(Page) = .empty;
    for (std.enums.values(Page)) |page| {
        if (page.tab() == open_page.tab() and isListed(window, page, mode)) try pages.append(context.arena(), page);
    }
    if (pages.items.len < 2) return null;
    var picked: ?Page = null;
    const picker = Rect{ .key = .src(@src()), .style = &style.page_picker };
    _ = try picker.open(context);
    for (pages.items) |page| {
        const is_open = page == open_page;
        const button = Button{ .key = ui.Key.str("knots.page").indexed(@backingInt(page)), .label = lang.text(page.label()), .style = if (is_open) &style.page_link_open else &style.page_link };
        if ((try context.interact(button)).clicked and !is_open) picked = page;
    }
    try picker.close(context);
    return picked;
}

/// The settings that turn the whole tab on or off, lead to its other half, or pick what it lists.
fn controls(window: *Window, context: *ui.Frame, mode: Mode, open_page: Page) !void {
    switch (open_page.tab()) {
        .thumbnails => {
            if (Page.placement.isOffered(mode) and try widgets.glyphButton(context, .src(@src()), .tiles, "Where They Go", &style.add_button, false)) window.widgets.requestPlace(context, .{ .page = .placement });
            try modePicker(window, context, "view_mode", VIEW_MODE_LABEL, &VIEW_MODE_LABELS);
        },
        // On both tabs it chooses between, so either can be turned on from the other.
        .client_list => try modePicker(window, context, "view_mode", VIEW_MODE_LABEL, &VIEW_MODE_LABELS),
        .placement => if (window.session.showsThumbnails()) try modePicker(window, context, "placement_mode", "Thumbnails are placed", &PLACEMENT_MODE_LABELS),
        // Simple Mode has too few to filter.
        .hotkeys => if (mode != .simple) try hotkeys.filter(window, context, open_page),
        .overview, .general, .characters, .hotkey_groups, .client_windows, .performance, .map, .intel, .mouse, .notifications, .event_alerts, .chat_alerts, .notification_history => {},
    }
}

/// One of the profile's display settings as a choice; `label_text` and `options` are in English.
fn modePicker(window: *Window, context: *ui.Frame, comptime field: []const u8, label_text: []const u8, comptime options: []const []const u8) !void {
    const display = window.session.profile().child("display");
    const group = Rect{ .key = .src(@src()), .style = &style.page_head_control };
    _ = try group.open(context);
    const label = lang.text(label_text);
    if (window.widgets.pageWidth() >= LABELLED_LEAST_WIDTH) try context.e(Text{ .selectable = false, .key = .src(@src()), .content = label, .style = &style.page_head_label });
    const previous_name = window.widgets.useControlName(label);
    try window.bind.segmentedBox(context, display, field, options);
    _ = window.widgets.useControlName(previous_name);
    try group.close(context);
}
