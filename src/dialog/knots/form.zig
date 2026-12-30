//! The configuration window's frame: categorised tab sidebar with the Simple | Standard switch and the profile button at its foot, the open tab, the Save footer and the unsaved-changes prompts; main thread only.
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
const overview = @import("tabs/overview.zig");
const performance = @import("tabs/performance.zig");
const hotkeys = @import("tabs/hotkeys.zig");
const hotkey_groups = @import("tabs/hotkey_groups.zig");
const display = @import("tabs/display.zig");
const characters = @import("tabs/characters.zig");
const client_windows = @import("tabs/client_windows.zig");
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
const Tab = tab_mod.Tab;

const MODE_KEY: ui.Key = .str("knots.simple_mode");

/// Which tabs the sidebar offers this frame, and whether they show their advanced sections.
const Offered = struct {
    is_simple: bool,
    /// Advanced Mode, which adds sections rather than tabs.
    is_advanced: bool,

    fn has(self: Offered, tab: Tab) bool {
        return !self.is_simple or tab.isSimple();
    }
};

/// A section to scroll to once a frame has measured it, since its tab or the sections above it may have just appeared.
const Arrival = struct {
    /// Its key's hash.
    section: u64,
    is_laid_out: bool = false,
};

/// Reset each time the window opens.
pub const State = struct {
    is_close_prompt_open: bool = false,
    /// The tab whose sections widgets listed last frame, which the sidebar lists under it.
    listed_tab: ?Tab = null,
    /// The tabs in the search's index.
    indexed: ?Offered = null,
    /// Where a link or the search is taking the open tab.
    arrival: ?Arrival = null,
};

/// Kept from one opening of the window to the next.
pub const Kept = struct {
    tab: Tab = .overview,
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
    var offered: Offered = .{ .is_simple = window.session.global().get("simple_mode"), .is_advanced = window.session.global().get("advanced_mode") };
    if (window.host.takeRequestedPage()) |page| {
        find_box.close(window);
        // Simple Mode leaves out most of the panels' settings.
        if (offered.is_simple) {
            window.session.global().set("simple_mode", false);
            offered.is_simple = false;
        }
        openPlace(window, context, switch (page) {
            .client_list => client_list.PLACE,
            .history_panel => .{ .tab = .notification_history },
            .intel_panel => intel.PANEL_PLACE,
        });
    }
    // Changing to Simple Mode can hide the open tab.
    if (!offered.has(window.kept.form.tab)) selectTab(window, context, .overview);
    // Else a match on a tab or section no longer offered would still count.
    if (!std.meta.eql(window.form.indexed, @as(?Offered, offered))) window.search.clearIndex();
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
    try header.show(window, context);

    const body = Rect{ .key = .src(@src()), .style = &.{ .width = .grow(), .height = .grow(), .direction = .row } };
    _ = try body.open(context);
    try sidebar(window, context, offered);
    // The footer spans only the open tab, so the sidebar runs down to the window's bottom edge.
    const main = Rect{ .key = .src(@src()), .style = &.{ .width = .grow(), .height = .grow(), .direction = .column } };
    _ = try main.open(context);
    // Outside the scroll pane, so the previews stay in sight while their settings scroll by; Simple Mode has no previews.
    if (!offered.is_simple and !window.search.needsIndex()) {
        const tab = window.kept.form.tab;
        if (tab == .appearance) try display.showPinnedPreviews(window, context);
        if (tab == .map_panel or tab == .map_colors) try map_preview.showPinned(window, context);
    }
    var fill: ?Rect = null;
    var scroll: ?widgets.ScrollPane = null;
    if (window.kept.form.tab.fills()) {
        fill = try window.widgets.openFillingTab(context, widgets.TAB_CONTENT_KEY);
    } else {
        scroll = try window.widgets.openScrollPane(context, widgets.TAB_CONTENT_KEY, style.content_scroll);
    }
    window.form.listed_tab = null;
    if (window.search.needsIndex()) {
        try indexTabs(window, context, offered);
    } else {
        if (window.search.isActive() and !window.search.tabHasMatches(window.kept.form.tab)) {
            if (window.search.firstMatchingTab()) |first| selectTab(window, context, first);
        }
        const tab = window.kept.form.tab;
        // A tab that fills the content area doesn't scroll to its sections.
        if (!tab.fills()) {
            window.widgets.listSections();
            window.form.listed_tab = tab;
        }
        try showTab(window, context, tab);
    }
    if (scroll) |pane| try pane.close(context);
    if (fill) |content| try content.close(context);
    try footer(window, context);
    try main.close(context);
    try body.close(context);
    if (window.widgets.takeRequestedPlace()) |requested| {
        // Else the search would switch straight back from a tab without a match.
        find_box.close(window);
        openPlace(window, context, requested);
    }
    if (try find_box.show(window, context)) |found| selectTab(window, context, found);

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

fn showTab(window: *Window, context: *ui.Frame, tab: Tab) !void {
    const was_aligned = window.widgets.useAlignedRows(true);
    defer _ = window.widgets.useAlignedRows(was_aligned);
    switch (tab) {
        .overview => try overview.show(window, context),
        .about => try about.show(window, context),
        .appearance => try display.show(window, context),
        .placement => try placement.show(window, context),
        .map_panel => try map_panel.show(window, context),
        .intel => try intel.show(window, context),
        .map_colors => try map_colors.show(window, context),
        .characters => try characters.show(window, context),
        .client_windows => try client_windows.show(window, context),
        .mouse => try mouse.show(window, context),
        .notifications => try notifications.show(window, context),
        .event_alerts => try event_alerts.show(window, context),
        .chat_alerts => try chat_alerts.show(window, context),
        .notification_history => try notification_history.show(window, context),
        .general => try general.show(window, context),
        .performance => try performance.show(window, context),
        .hotkeys => try hotkeys.show(window, context),
        .hotkey_groups => try hotkey_groups.show(window, context),
    }
}

/// Draws every tab the sidebar offers out of sight, once, so the search can see sections on tabs that aren't open.
fn indexTabs(window: *Window, context: *ui.Frame, offered: Offered) !void {
    const hidden = Rect{ .key = .src(@src()), .style = &style.section_hidden };
    _ = try hidden.open(context);
    for (std.enums.values(Tab)) |tab| {
        if (!offered.has(tab)) continue;
        // Its switches repeat other tabs' settings, so searching finds them there.
        if (tab == .overview) continue;
        window.search.beginCapture(tab);
        try showTab(window, context, tab);
    }
    window.search.endIndex();
    window.form.indexed = offered;
    try hidden.close(context);
    context.requestRedraw();
}

fn sidebar(window: *Window, context: *ui.Frame, offered: Offered) !void {
    const width = try sidebarWidth(context, offered);
    const bar = Rect{ .key = .src(@src()), .style = try widgets.withWidth(context, &style.sidebar, width) };
    _ = try bar.open(context);
    const tabs = Rect{ .key = .src(@src()), .style = &style.sidebar_tabs };
    _ = try tabs.open(context);
    var last_category: ?Category = null;
    for (std.enums.values(Tab)) |tab| {
        if (!offered.has(tab)) continue;
        if (!window.search.tabHasMatches(tab)) continue;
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
        try tabItem(window, context, tab);
        if (tab == window.kept.form.tab and window.form.listed_tab == tab) try sectionLinks(window, context, width);
    }
    try tabs.close(context);
    try modeSwitch(window, context, offered);
    const foot = Rect{ .key = .src(@src()), .style = &style.sidebar_foot };
    _ = try foot.open(context);
    try profile_menu.profileButton(window, context);
    try foot.close(context);
    try bar.close(context);
}

/// style.SIDEBAR_WIDTH, widened to the longest tab or category name in the chosen language.
fn sidebarWidth(context: *ui.Frame, offered: Offered) !f32 {
    const item_padding = comptime style.tab_item.padding.?;
    const category_padding = comptime style.tab_category.padding.?;
    const tabs_padding = comptime style.sidebar_tabs.padding.?;
    const bar_border = comptime style.sidebar.border_width.?.max();
    var widest: f32 = 0;
    for (std.enums.values(Tab)) |tab| {
        if (!offered.has(tab)) continue;
        const label_width = try widgets.textWidth(context, lang.text(tab.label()), &style.tab_label);
        widest = @max(widest, item_padding.left() + glyphs.TAB_SIZE + style.tab_item.gap.? + label_width + item_padding.right());
        const category_width = try widgets.textWidth(context, lang.text(tab.category().label()), &style.tab_category_text);
        widest = @max(widest, category_padding.left() + category_width + category_padding.right());
    }
    // The mode control's padding matches the tabs', so they share one inset.
    comptime std.debug.assert(style.sidebar_mode.padding.?.left() == tabs_padding.left());
    widest = @max(widest, try widgets.fillingSegmentedWidth(context, &tab_mod.MODE_LABELS));
    return std.math.clamp(@ceil(tabs_padding.left() + widest + tabs_padding.right() + bar_border), style.SIDEBAR_WIDTH, style.SIDEBAR_MAX_WIDTH);
}

fn tabItem(window: *Window, context: *ui.Frame, tab: Tab) !void {
    const is_active = window.kept.form.tab == tab;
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
    try item.close(context);
    if (response.clicked and !is_active) selectTab(window, context, tab);
}

/// Saved like any setting, so closing without saving puts the old mode back.
fn modeSwitch(window: *Window, context: *ui.Frame, offered: Offered) !void {
    const strip = Rect{ .key = .src(@src()), .style = &style.sidebar_mode };
    _ = try strip.open(context);
    if (try window.widgets.fillingSegmented(context, MODE_KEY, &tab_mod.MODE_LABELS, @intFromBool(!offered.is_simple))) |picked| {
        window.session.global().set("simple_mode", picked == 0);
    }
    try strip.close(context);
}

/// Under the open tab, its sections to jump to, cut short to the sidebar's width; one section has nothing to jump between.
fn sectionLinks(window: *Window, context: *ui.Frame, sidebar_width: f32) !void {
    const links = window.widgets.sectionLinks();
    if (links.len < 2) return;
    const tabs_padding = comptime style.sidebar_tabs.padding.?;
    const link_padding = comptime style.tab_section.padding.?;
    const room = sidebar_width - comptime (tabs_padding.left() + link_padding.left() + link_padding.right() + tabs_padding.right() + style.sidebar.border_width.?.max());
    for (links, 0..) |link, index| {
        const item = Button{ .key = ui.Key.str("knots.tab.section").indexed(index), .style = &style.tab_section };
        const response = try item.openResponse(context);
        const shown = lang.text(link.title);
        try context.ui().setAccessibilityName(response.id, shown);
        try context.e(Text{
            .selectable = false,
            .key = ui.Key.str("knots.tab.section.label").indexed(index),
            .content = try widgets.fittedText(context, shown, &style.tab_section_label, room),
            .style = if (response.hovered) &style.tab_section_label_lit else &style.tab_section_label,
        });
        try item.close(context);
        if (response.clicked) try window.widgets.scrollTabToSection(context, link.id);
    }
}

fn openPlace(window: *Window, context: *ui.Frame, place: widgets.Place) void {
    selectTab(window, context, place.tab);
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

/// The new tab starts at its top.
fn selectTab(window: *Window, context: *ui.Frame, tab: Tab) void {
    window.kept.form.tab = tab;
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
