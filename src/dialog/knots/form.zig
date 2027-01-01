//! The configuration window's frame: categorised tab sidebar with the Simple | Standard | Advanced switch and the profile button at its foot, the open tab's name and pages over the page that's open, the Save footer and the unsaved-changes prompts; main thread only.
const std = @import("std");
const ui = @import("ui");
const style = @import("style.zig");
const widgets = @import("widgets.zig");
const glyphs = @import("glyphs.zig");
const import_dialog = @import("import_dialog.zig");
const update_notice = @import("update_notice.zig");
const whats_new = @import("whats_new.zig");
const setup = @import("setup.zig");
const tab_mod = @import("tab.zig");
const header = @import("header.zig");
const find_box = @import("find_box.zig");
const profile_menu = @import("profile_menu.zig");
const profiles = @import("profiles.zig");
const lang = @import("../../lang/lang.zig");
const palette = @import("../../palette.zig");
const about = @import("tabs/about.zig");
const backups = @import("backups.zig");
const general = @import("tabs/general.zig");
const logs_and_prices = @import("tabs/logs_and_prices.zig");
const overview = @import("tabs/overview.zig");
const performance = @import("tabs/performance.zig");
const hotkeys = @import("tabs/hotkeys.zig");
const hotkey_groups = @import("tabs/hotkey_groups.zig");
const display = @import("tabs/display.zig");
const characters = @import("tabs/characters.zig");
const client_windows = @import("tabs/client_windows.zig");
const window_filters = @import("tabs/window_filters.zig");
const mouse = @import("tabs/mouse.zig");
const notifications = @import("tabs/notifications.zig");
const event_alerts = @import("tabs/event_alerts.zig");
const chat_alerts = @import("tabs/chat_alerts.zig");
const notification_history = @import("tabs/notification_history.zig");
const map_panel = @import("tabs/map_panel.zig");
const intel = @import("tabs/intel.zig");
const map_colors = @import("tabs/map_colors.zig");
const map_preview = @import("tabs/map_preview.zig");
const client_list = @import("tabs/client_list.zig");
const placement = @import("tabs/placement.zig");
const window_mod = @import("window.zig");

const Rect = ui.component.Rect;
const Text = ui.component.Text;
const Button = ui.component.Button;
const Canvas = ui.component.Canvas;
const Window = window_mod.Window;
const Category = tab_mod.Category;
const Mode = tab_mod.Mode;
const Page = tab_mod.Page;
const Tab = tab_mod.Tab;

const MODE_KEY: ui.Key = .str("knots.mode");
/// After the name of a tab whose feature is off.
const OFF_NOTE = "Off";

/// A section to scroll to once a frame has measured it, since its page or the sections above it may have just appeared.
const Arrival = struct {
    /// Its key's hash.
    section: u64,
    is_laid_out: bool = false,
};

/// Reset each time the window opens.
pub const State = struct {
    is_close_prompt_open: bool = false,
    /// The mode whose pages and sections are in the search's index.
    indexed: ?Mode = null,
    /// Where a link or the search is taking the open page.
    arrival: ?Arrival = null,
};

/// Kept from one opening of the window to the next.
pub const Kept = struct {
    page: Page = .overview,
};

/// The window's close button was pressed with unsaved changes.
pub fn confirmClose(window: *Window) void {
    window.form.is_close_prompt_open = true;
}

pub fn frame(window: *Window, context: *ui.Frame) !void {
    window.host.useLanguage(window.session.global().get("language"));
    window.session.beginFrame();
    window.widgets.beginFrame();
    window.bind.beginFrame();
    window.search.beginFrame();
    try window.hotkey.beginFrame(context);
    try followArrival(window, context);
    try find_box.beginFrame(window, context);
    applyAccent(window, context);
    var mode: Mode = .current(window.session.global().target);
    if (window.host.takeRequestedPage()) |page| {
        find_box.close(window);
        // Simple Mode leaves out most of the panels' settings.
        if (mode == .simple) {
            mode = .standard;
            setMode(window, mode);
        }
        openPlace(window, context, switch (page) {
            .client_list => client_list.PLACE,
            .history_panel => .{ .page = .notification_history },
            .intel_panel => intel.PANEL_PLACE,
        });
    }
    // Changing to a simpler mode can hide the open page.
    if (!window.kept.form.page.isOffered(mode)) selectPage(window, context, firstPage(window, window.kept.form.page.tab(), mode) orelse .overview);
    // Else a match on a page or section no longer offered would still count.
    if (window.form.indexed != mode) window.search.clearIndex();
    const size = context.input().logical_extent;
    // Style pointers must outlive the frame's layout, which the arena does.
    const root_style = try context.arena().create(ui.Style);
    root_style.* = .{
        .width = .fixed(@floatFromInt(size.width)),
        .height = .fixed(@floatFromInt(size.height)),
        .direction = .column,
        .background = .{ .color = style.BACKGROUND },
    };
    // Rounded and bordered like the Map Panel where the window manager gives it no frame; it clips its contents to the corners.
    if (window.host.native.drawsOwnFrame()) {
        root_style.border_width = .all(1);
        root_style.border_color = .{ .color = style.CARD_BORDER };
        root_style.radius = .{ .fixed = style.WINDOW_RADIUS };
        root_style.overflow = .hidden;
    }
    const root = Rect{ .key = .src(@src()), .style = root_style };
    _ = try root.open(context);
    if (try header.show(window, context)) |found| selectPage(window, context, found);

    const body = Rect{ .key = .src(@src()), .style = &.{ .width = .grow(), .height = .grow(), .direction = .row } };
    _ = try body.open(context);
    const sidebar_width = try sidebarWidth(window, context, mode);
    window.widgets.usePageWidth(@as(f32, @floatFromInt(size.width)) - sidebar_width - 2 * style.PAGE_MARGIN);
    try sidebar(window, context, mode, sidebar_width);
    // The footer spans only the open page, so the sidebar runs down to the window's bottom edge.
    const main = Rect{ .key = .src(@src()), .style = &.{ .width = .grow(), .height = .grow(), .direction = .column } };
    _ = try main.open(context);
    if (window.search.isActive() and !window.search.needsIndex() and !window.search.pageHasMatches(window.kept.form.page)) {
        if (window.search.firstMatchingPage()) |first| selectPage(window, context, first);
    }
    const page = window.kept.form.page;
    try pageHead(window, context, mode, page);
    // Outside the scroll pane, so the previews stay in sight while their settings scroll by; Simple Mode has no previews.
    if (mode != .simple and !window.search.needsIndex()) {
        if (page == .appearance) try display.showPinnedPreviews(window, context);
        if (page == .map_panel or page == .map_colors) try map_preview.showPinned(window, context);
    }
    var fill: ?Rect = null;
    var scroll: ?widgets.ScrollPane = null;
    if (page.fills()) {
        fill = try window.widgets.openFillingTab(context, widgets.TAB_CONTENT_KEY);
    } else {
        scroll = try window.widgets.openScrollPane(context, widgets.TAB_CONTENT_KEY, if (page.isOneColumn()) style.one_column_scroll else style.page_scroll);
    }
    if (window.search.needsIndex()) try indexPages(window, context, mode) else try showPage(window, context, page);
    if (scroll) |pane| try pane.close(context);
    if (fill) |content| try content.close(context);
    try footer(window, context);
    try main.close(context);
    try body.close(context);
    if (window.widgets.takeRequestedPlace()) |requested| {
        // Else the search would switch straight back from a page without a match.
        find_box.close(window);
        openPlace(window, context, requested);
    }
    find_box.endFrame(window, context);

    try profile_menu.popups(window, context);
    try backups.show(window, context);
    // Before Import, which its Import Settings button opens over it.
    try setup.show(window, context);
    try import_dialog.show(window, context);
    try whats_new.show(window, context);
    // After What's New, so an update found since opens over it.
    try update_notice.show(window, context);
    try unsavedPrompt(window, context);
    // Last, so it opens over the Import dialog that queued its switch.
    try switchPrompt(window, context);
    // If a setting changed after what shows it was drawn, e.g. by + Add Character under its list, the next frame shows it.
    if (window.session.takeEdited()) context.requestRedraw();

    try root.close(context);
    window.widgets.endFrame();
}

fn showPage(window: *Window, context: *ui.Frame, page: Page) !void {
    const was_aligned = window.widgets.useAlignedRows(true);
    defer _ = window.widgets.useAlignedRows(was_aligned);
    switch (page) {
        .overview => try overview.show(window, context),
        .app => try general.show(window, context),
        .logs_and_prices => try logs_and_prices.show(window, context),
        .about => try about.show(window, context),
        .appearance => try display.show(window, context),
        .placement => try placement.show(window, context),
        .map_panel => try map_panel.show(window, context),
        .intel => try intel.show(window, context),
        .map_colors => try map_colors.show(window, context),
        .characters => try characters.show(window, context),
        .client_windows => try client_windows.show(window, context),
        .window_filters => try window_filters.show(window, context),
        .mouse => try mouse.show(window, context),
        .notifications => try notifications.show(window, context),
        .event_alerts => try event_alerts.show(window, context),
        .chat_alerts => try chat_alerts.show(window, context),
        .notification_history => try notification_history.show(window, context),
        .performance => try performance.show(window, context),
        .hotkeys => try hotkeys.show(window, context),
        .hotkey_groups => try hotkey_groups.show(window, context),
    }
}

/// Draws every page on offer out of sight, once, so the search can see sections on pages that aren't open.
fn indexPages(window: *Window, context: *ui.Frame, mode: Mode) !void {
    const hidden = Rect{ .key = .src(@src()), .style = &style.section_hidden };
    _ = try hidden.open(context);
    for (std.enums.values(Page)) |page| {
        if (!page.isOffered(mode)) continue;
        // Its switches repeat other tabs' settings, so searching finds them there.
        if (page == .overview) continue;
        window.search.beginCapture(page);
        try showPage(window, context, page);
    }
    window.search.endIndex();
    window.form.indexed = mode;
    try hidden.close(context);
    context.requestRedraw();
}

fn sidebar(window: *Window, context: *ui.Frame, mode: Mode, width: f32) !void {
    const bar = Rect{ .key = .src(@src()), .style = try widgets.withWidth(context, &style.sidebar, width) };
    _ = try bar.open(context);
    const tabs = Rect{ .key = .src(@src()), .style = &style.sidebar_tabs };
    _ = try tabs.open(context);
    var last_category: ?Category = null;
    for (std.enums.values(Tab)) |tab| {
        const first_page = firstPage(window, tab, mode) orelse continue;
        if (last_category != tab.category()) {
            last_category = tab.category();
            const index = @backingInt(tab.category());
            try context.e(.{
                Rect{ .key = ui.Key.str("knots.tab.category").indexed(index), .style = &style.tab_category },
                .{Text{
                    .selectable = false,
                    .key = ui.Key.str("knots.tab.category.label").indexed(index),
                    .content = lang.text(tab.category().label()),
                    .style = &style.tab_category_text,
                }},
            });
        }
        try tabItem(window, context, tab, first_page);
    }
    try tabs.close(context);
    const foot = Rect{ .key = .src(@src()), .style = &style.sidebar_foot };
    _ = try foot.open(context);
    // Saved like any setting, so closing without saving puts the old mode back.
    if (try window.widgets.fillingSegmented(context, MODE_KEY, &tab_mod.MODE_LABELS, @backingInt(mode))) |picked| setMode(window, std.enums.values(Mode)[picked]);
    try profile_menu.profileButton(window, context);
    try foot.close(context);
    try bar.close(context);
}

/// style.SIDEBAR_WIDTH, widened to the longest tab or category name in the chosen language.
fn sidebarWidth(window: *Window, context: *ui.Frame, mode: Mode) !f32 {
    const item_padding = comptime style.tab_item.padding.?;
    const category_padding = comptime style.tab_category.padding.?;
    const tabs_padding = comptime style.sidebar_tabs.padding.?;
    const bar_border = comptime style.sidebar.border_width.?.max();
    var widest: f32 = 0;
    for (std.enums.values(Tab)) |tab| {
        if (!tab.isOffered(mode)) continue;
        const label_width = try widgets.textWidth(context, lang.text(tab.label()), &style.tab_label);
        // Kept whether it shows or not, so switching a feature off doesn't move the tab beside it.
        const note_width = if (featureState(window, tab) == null) 0 else style.tab_item.gap.? + try widgets.textWidth(context, lang.text(OFF_NOTE), &style.tab_note);
        widest = @max(widest, item_padding.left() + glyphs.TAB_SIZE + style.tab_item.gap.? + label_width + note_width + item_padding.right());
        const category_width = try widgets.textWidth(context, lang.text(tab.category().label()), &style.tab_category_text);
        widest = @max(widest, category_padding.left() + category_width + category_padding.right());
    }
    // The mode control's inset is the tabs', so they share one.
    comptime std.debug.assert(style.sidebar_foot.padding.?.left() == tabs_padding.left());
    widest = @max(widest, try widgets.fillingSegmentedWidth(context, &tab_mod.MODE_LABELS));
    return std.math.clamp(@ceil(tabs_padding.left() + widest + tabs_padding.right() + bar_border), style.SIDEBAR_WIDTH, style.SIDEBAR_MAX_WIDTH);
}

/// Clicking it opens `first_page`.
fn tabItem(window: *Window, context: *ui.Frame, tab: Tab, first_page: Page) !void {
    const is_active = window.kept.form.page.tab() == tab;
    const index = @backingInt(tab);
    const item = Button{
        .key = ui.Key.str("knots.tab").indexed(index),
        .style = if (is_active) &style.tab_item_active else &style.tab_item,
    };
    const response = try item.openResponse(context);
    const shown = lang.text(tab.label());
    try context.ui().setAccessibilityName(response.id, shown);
    const tint: ui.Color = if (is_active) context.ui().theme.primary else if (response.hovered) style.TEXT else style.MUTED;
    const glyph_key = ui.Key.str("knots.tab.glyph").indexed(index);
    try context.e(Canvas{
        .key = glyph_key,
        .commands = try glyphs.commands(context.arena(), tab.glyph(), glyphs.TAB_SIZE, tint.value),
        .style = &style.tab_glyph,
    });
    try context.e(Text{
        .selectable = false,
        .key = ui.Key.str("knots.tab.label").indexed(index),
        .content = shown,
        .style = if (is_active or response.hovered) &style.tab_label_lit else &style.tab_label,
    });
    if (featureState(window, tab) == false) try context.e(Text{ .selectable = false, .key = ui.Key.str("knots.tab.note").indexed(index), .content = lang.text(OFF_NOTE), .style = &style.tab_note });
    try item.close(context);
    if (response.clicked and !is_active) selectPage(window, context, first_page);
}

/// Whether the feature a tab is all about is on; null for a tab without a switch of its own.
fn featureState(window: *Window, tab: Tab) ?bool {
    const profile = window.session.profile().target;
    return switch (tab) {
        .map_panel => profile.map_panel.show,
        .notifications => profile.notifications.enabled,
        .notification_history => profile.history_panel.show,
        .overview, .general, .characters, .hotkey_groups, .client_windows, .performance, .appearance, .placement, .map_colors, .intel, .hotkeys, .mouse, .event_alerts, .chat_alerts => null,
    };
}

/// The first of `tab`'s pages that `mode` offers and the search, if there is one, matches.
fn firstPage(window: *const Window, tab: Tab, mode: Mode) ?Page {
    for (std.enums.values(Page)) |page| {
        if (page.tab() == tab and isListed(window, page, mode)) return page;
    }
    return null;
}

fn isListed(window: *const Window, page: Page, mode: Mode) bool {
    return page.isOffered(mode) and window.search.pageHasMatches(page);
}

/// Advanced Mode is turned off with Simple on, which would otherwise hide that it's on.
fn setMode(window: *Window, mode: Mode) void {
    window.session.global().setFields(.{ .simple_mode = mode == .simple, .advanced_mode = mode == .advanced });
}

/// The open tab's name and what it's for, then its pages where it has several.
fn pageHead(window: *Window, context: *ui.Frame, mode: Mode, open_page: Page) !void {
    const tab = open_page.tab();
    const head = Rect{ .key = .src(@src()), .style = &style.page_head };
    _ = try head.open(context);
    const text = Rect{ .key = .src(@src()), .style = &style.page_head_text };
    _ = try text.open(context);
    try context.e(Text{ .selectable = false, .key = .src(@src()), .content = lang.text(tab.label()), .style = &style.page_title });
    const description = tab.description();
    if (description.len > 0) try context.e(Text{ .selectable = false, .key = .src(@src()), .content = lang.text(description), .style = &style.page_description });
    try text.close(context);
    try pagePicker(window, context, mode, open_page);
    try head.close(context);
}

/// The open tab's pages that are on offer; nothing for a lone one, which goes by the tab's name.
fn pagePicker(window: *Window, context: *ui.Frame, mode: Mode, open_page: Page) !void {
    var pages: std.ArrayList(Page) = .empty;
    for (std.enums.values(Page)) |page| {
        if (page.tab() == open_page.tab() and isListed(window, page, mode)) try pages.append(context.arena(), page);
    }
    if (pages.items.len < 2) return;
    const picker = Rect{ .key = .src(@src()), .style = &style.page_picker };
    _ = try picker.open(context);
    for (pages.items) |page| {
        const is_open = page == open_page;
        const button = Button{ .key = ui.Key.str("knots.page").indexed(@backingInt(page)), .label = lang.text(page.label()), .style = if (is_open) &style.page_link_open else &style.page_link };
        if ((try context.interact(button)).clicked and !is_open) selectPage(window, context, page);
    }
    try picker.close(context);
}

fn openPlace(window: *Window, context: *ui.Frame, place: widgets.Place) void {
    selectPage(window, context, place.page);
    window.form.arrival = if (place.section) |section| .{ .section = section.hash() } else null;
}

fn followArrival(window: *Window, context: *ui.Frame) !void {
    const arrival = if (window.form.arrival) |*pending| pending else return;
    if (arrival.is_laid_out) {
        try window.widgets.scrollTabToSection(context, arrival.section);
        window.form.arrival = null;
        return;
    }
    arrival.is_laid_out = true;
    context.requestRedraw();
}

/// The new page starts at its top.
fn selectPage(window: *Window, context: *ui.Frame, page: Page) void {
    window.kept.form.page = page;
    const ui_state = context.ui();
    if (ui_state.state.get(.scroll, widgets.TAB_CONTENT_KEY.hash())) |scroll| scroll.offset = .{ 0, 0 };
    context.requestRedraw();
}

fn footer(window: *Window, context: *ui.Frame) !void {
    const bar = Rect{ .key = .src(@src()), .style = &style.footer };
    _ = try bar.open(context);
    // Typed text counts too: clicking Save applies it, so Save can't wait for it.
    const has_unsaved_changes = window.session.isDirty() or window.bind.has_unapplied_text or window.hotkey.hasUnappliedText();
    if (has_unsaved_changes) window.status.clearSaved();
    // Copied: a dialog drawn later this frame may rewrite the status buffer.
    try context.e(Text{ .selectable = false, .key = .src(@src()), .content = try context.arena().dupe(u8, window.status.text()), .style = switch (window.status.kind()) {
        .info => &style.status_info,
        .success, .saved => &style.status_success,
        .failure => &style.status_failure,
    } });
    if (has_unsaved_changes) try context.e(.{
        Rect{ .key = .src(@src()), .style = &style.unsaved_chip },
        .{
            Text{ .selectable = false, .key = .src(@src()), .content = "●", .style = &style.unsaved_dot },
            Text{ .selectable = false, .key = .src(@src()), .content = lang.text("Unsaved changes"), .style = &style.unsaved_text },
        },
    });
    if ((try context.interact(Button{ .key = .src(@src()), .label = lang.text("Close"), .style = &style.outline_button })).clicked) {
        window.host.requestClose();
    }
    if ((try context.interact(Button{ .key = .src(@src()), .label = lang.text("Save"), .disabled = !has_unsaved_changes, .style = if (has_unsaved_changes) &style.primary_button else &style.disabled_button })).clicked) {
        window.host.postCommand(.save);
    }
    try bar.close(context);
}

fn unsavedPrompt(window: *Window, context: *ui.Frame) !void {
    if (!window.form.is_close_prompt_open) return;
    const dialog = try widgets.openModal(context, .src(@src()), &window.form.is_close_prompt_open, &style.modal, lang.text("Unsaved Changes"));
    try context.e(Text{ .selectable = false, .key = .src(@src()), .content = lang.text("You have unsaved changes. Save them before closing, or close without saving?"), .style = &style.modal_text });
    const actions = Rect{ .key = .src(@src()), .style = &style.modal_actions };
    _ = try actions.open(context);
    // Furthest from Save, so the destructive choice isn't beside the default one.
    if ((try context.interact(Button{ .key = .src(@src()), .label = lang.text("Discard"), .style = &style.danger_button })).clicked) {
        window.form.is_close_prompt_open = false;
        window.host.postCommand(.discard_and_close);
    }
    if ((try context.interact(Button{ .key = .src(@src()), .label = lang.text("Cancel"), .style = &style.outline_button })).clicked) {
        window.form.is_close_prompt_open = false;
        context.requestRedraw();
    }
    if ((try context.interact(Button{ .key = .src(@src()), .label = lang.text("Save"), .style = &style.primary_button })).clicked) {
        window.form.is_close_prompt_open = false;
        window.host.postCommand(.save_and_close);
    }
    try actions.close(context);
    try dialog.close(context);
}

/// A profile switch waiting on unsaved changes, which it would otherwise drop.
fn switchPrompt(window: *Window, context: *ui.Frame) !void {
    const target = profiles.awaitedName(window) orelse return;
    const is_open = profiles.awaitingFlag(window);
    const dialog = try widgets.openModal(context, .src(@src()), is_open, &style.modal, lang.text("Unsaved Changes"));
    try context.e(Text{
        .selectable = false,
        .key = .src(@src()),
        .content = if (profiles.isAwaitingRename(window))
            lang.text("Renaming reloads the profile, which drops your unsaved changes. Save them first?")
        else
            try lang.format(context.arena(), "Switching to '{name}' drops your unsaved changes. Save them first?", .{ .name = target }),
        .style = &style.modal_text,
    });
    const actions = Rect{ .key = .src(@src()), .style = &style.modal_actions };
    _ = try actions.open(context);
    var choice: ?profiles.Unsaved = null;
    // Furthest from Save, so the destructive choice isn't beside the default one.
    if ((try context.interact(Button{ .key = .src(@src()), .label = lang.text("Discard"), .style = &style.danger_button })).clicked) choice = .discard;
    if ((try context.interact(Button{ .key = .src(@src()), .label = lang.text("Cancel"), .style = &style.outline_button })).clicked) is_open.* = false;
    if ((try context.interact(Button{ .key = .src(@src()), .label = lang.text(if (profiles.isAwaitingRename(window)) "Save and Rename" else "Save and Switch"), .style = &style.primary_button })).clicked) choice = .save;
    try actions.close(context);
    try dialog.close(context);
    if (choice) |unsaved| {
        profiles.resolve(window, unsaved);
    } else if (!is_open.*) {
        // Cancel, Escape and a click outside all close it without an answer.
        profiles.cancel(window);
        context.requestRedraw();
    }
}

/// The edited profile's accent_color tints the window, or the one a prompt is picking for a new profile.
fn applyAccent(window: *Window, context: *ui.Frame) void {
    const argb = profile_menu.previewAccent(window) orelse import_dialog.previewAccent(window) orelse window.session.profile().target.accent_color;
    const r: u8 = @truncate(argb >> 16);
    const g: u8 = @truncate(argb >> 8);
    const b: u8 = @truncate(argb);
    const theme = &context.ui().theme;
    theme.primary = .rgba(r, g, b, 255);
    theme.accented = .rgba(towardWhite(r), towardWhite(g), towardWhite(b), 255);
    const luminance = (0.299 * @as(f32, @floatFromInt(r)) + 0.587 * @as(f32, @floatFromInt(g)) + 0.114 * @as(f32, @floatFromInt(b))) / 255.0;
    // Past this brightness, dark text reads better on the accent than light text does.
    theme.on_primary = if (luminance > 0.55) style.INK_DARK else style.INK_LIGHT;
}

/// The hover shade.
fn towardWhite(channel: u8) u8 {
    return channel + @as(u8, @intFromFloat(@round(@as(f32, @floatFromInt(255 - channel)) * palette.HOVER_LIGHTEN_PERCENT / 100.0)));
}
