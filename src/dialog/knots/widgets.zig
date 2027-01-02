//! The configuration window's layout pieces and low-level controls, which show the text they're given in the chosen language; main thread only.
const std = @import("std");
const ui = @import("ui");
const style = @import("style.zig");
const glyphs = @import("glyphs.zig");
const tab = @import("tab.zig");
const search_mod = @import("search.zig");
const color_convert = @import("color_convert.zig");
const reorder_math = @import("reorder_math.zig");
const lang = @import("../../lang/lang.zig");
const log = @import("../../log.zig");

const Rect = ui.component.Rect;
const Text = ui.component.Text;
const Canvas = ui.component.Canvas;
const SliderInput = ui.component.SliderInput;
const ColorPicker = ui.component.ColorPicker;
const Checkbox = ui.component.Checkbox;
const Button = ui.component.Button;
const Tooltip = ui.component.Tooltip;
const Dialog = ui.component.Dialog;
const slog = log.Scoped("dialog_knots");

/// Kept between a menu and the window's edges.
const POPOVER_MARGIN: f32 = 8;
/// Between a menu and the button it opens from.
const MENU_GAP: f32 = 4;
/// accentChoices keys each preset as its own key indexed past this, clear of its other parts.
const ACCENT_PRESET_INDEX = 10;
/// The swatch, its popup and the popup's Reset button, as every colour setting draws them.
pub const COLOR_PARTS: ColorPicker.Parts = .{
    .swatch = &style.color_swatch,
    .popup = &style.color_popup,
    .reset = &style.full_width_button,
    .reset_label = &style.button_text,
};
/// Movement under this is a click, not a drag; matches knots' own click slop (press_drag_threshold_sq).
pub const DRAG_THRESHOLD = 8;
const ADD_OPEN_CLIENTS = "Add Open Clients";
/// How long a confirm button waits for its second click.
const CONFIRM_TIMEOUT_MS = 2000;
/// openWrappingBinding's controls are keyed as the row's own key indexed by this.
const ROW_CONTROLS_INDEX = 13;
/// How many scroll panes can be waiting to scroll to their end at once, e.g. a roster and the tab it's on.
const MAX_PENDING_SCROLLS = 4;
/// Past any pane's height; layout clamps a scroll offset to the content, so this lands at its end.
const SCROLL_TO_END: f32 = 1e9;
/// How long a heading scrollTabToSection jumped to stays in the accent colour.
const SECTION_FLASH_HOLD_MS = 500;
/// How long it then takes to fade back to its own colour.
const SECTION_FLASH_FADE_MS = 500;
/// A dropdown's widest; longer names are clipped rather than stretching the row.
const SELECT_MAX_WIDTH: f32 = 300;
/// rowSelect's floor, so a section's dropdowns line up.
const SELECT_MIN_WIDTH: f32 = 170;
/// How narrow a long hint may wrap under a card row's label before the row's controls drop under it.
const ROW_HINT_MIN_WIDTH: f32 = 150;
/// Space between a dropdown's longest option and its arrow.
const SELECT_ARROW_GAP: f32 = 12;
/// The index partKey puts between a component's key and its part's, above any index knots uses for its components' own parts.
const PART_NAMESPACE = std.math.maxInt(u32);

/// The open tab's content, scrolling or filling, which form draws each tab in.
pub const TAB_CONTENT_KEY: ui.Key = .str("knots.content");

/// A laid-out element's rectangle, in window coordinates.
pub const Box = @FieldType(ui.State.Measured, "box");

/// What the dialog draws inside a knots component, keyed by partKey.
pub const Part = enum { glyph, label, detail, badge, heading, dot, column, knob, spacer, swatch, chevron, outline, trend_mark, keycap, wrapped, line, grip, delete };

/// Where a link leads.
pub const Place = struct {
    page: tab.Page,
    /// A sectionKey to scroll to; null, or a section that isn't shown, stays at the page's top.
    section: ?ui.Key = null,
};

/// What a link under a card's rows or after a row's hint reads, in English, and where it leads.
pub const NoteLink = struct {
    label: []const u8,
    place: Place,

    /// Named after `page`'s tab.
    pub fn toPage(page: tab.Page) NoteLink {
        return .{ .label = page.tab().label(), .place = .{ .page = page } };
    }
};

const DeleteLook = struct {
    unarmed: *const ui.Style,
    armed: *const ui.Style,
    /// The glyph's until it's armed.
    color: ui.Color,
};

/// Whose settings a section holds.
pub const SectionScope = enum { profile, all_profiles };

/// Whether a segmented control's options are as wide as their labels or share the width it's given.
const SegmentSizing = enum { natural, filling };

/// A segmented control at the right of a section's heading, e.g. a filter for the whole tab.
pub const HeadingPicker = struct {
    /// Borrows the caller's; segmented translates them.
    options: []const []const u8,
    selected: usize,
    /// What it sets, before it, in English; empty where the heading says so.
    label: []const u8 = "",
    /// Under the label, in English.
    hint: []const u8 = "",
};

/// At the right of a card's heading, for what's done to the whole card, e.g. filling its list.
pub const HeadingButton = struct {
    /// English.
    label: []const u8,
    is_disabled: bool = false,
};

pub const CardOptions = struct {
    /// Shares the heading's line; English, like the title.
    hint: []const u8 = "",
    scope: SectionScope = .profile,
    picker: ?HeadingPicker = null,
    button: ?HeadingButton = null,
    /// Whose settings this card shows some of, linked to by its tab's name at the end of the heading's line.
    link: ?Place = null,
    /// For the last card in a column of openBench's details: reaches down level with the list, unless the columns stack.
    fills_column: bool = false,
};

/// How many lines a master list's name takes.
pub const NameLines = enum { one, two };

const RowHover = struct {
    /// Whether it takes the mouse.
    is_live: bool,
    is_lit: bool,

    fn fill(self: RowHover) ui.Color.Input {
        return if (self.is_lit) .{ .color = style.ROW_HOVER } else .transparent;
    }
};

const BindingRow = struct {
    /// Last frame's width inside the row's insets.
    room: f32,
    /// Borrows from the frame; null once the controls have wrapped under it.
    label: ?[]const u8,
    label_style: *const ui.Style,
};

/// A disabled group's controls are inert; closing it veils them so they read as off.
pub const Group = struct {
    key: ui.Key,
    rect: Rect,
    is_enabled: bool,
    /// Laid over the group while it's disabled, sized to it here.
    veil: *const ui.Style = &style.group_veil,

    pub fn close(self: Group, context: *ui.Frame) !void {
        if (!self.is_enabled) {
            const ui_state = context.ui();
            ui_state.inert_depth -= 1;
            const measured = ui_state.state.get(.measured, self.key.hash()) orelse {
                try self.rect.close(context);
                return;
            };
            const veil = try context.arena().create(ui.Style);
            veil.* = self.veil.with(.{
                .width = .fixed(measured.box.w()),
                .height = .fixed(measured.box.h()),
            });
            // Not a button, so hovering still reaches the tooltips under it.
            try context.e(Rect{ .key = self.key.indexed(1), .style = veil });
        }
        try self.rect.close(context);
    }
};

/// A settings row is lit while hovered; closing it ends the row.
pub const Row = struct {
    /// Borrows the Widgets that opened it.
    widgets: *Widgets,
    rect: Rect,
    /// The row's own space, e.g. its label, was clicked rather than a control in it.
    is_clicked: bool,
    /// openWrappingBinding's box around the controls, measured to choose their line.
    controls: ?Rect = null,
    /// openField's hint, already translated, drawn under the controls.
    hint_below: []const u8 = "",
    hint_below_style: *const ui.Style = &style.row_hint,

    pub fn close(self: Row, context: *ui.Frame) !void {
        const open = &self.widgets.open;
        open.row_depth -|= 1;
        open.was_row_lit = open.is_row_lit;
        open.is_row_lit = false;
        open.is_row_click_pending = false;
        open.binding_row = null;
        open.row_label = null;
        open.row_part = null;
        open.row_room_shares = 1;
        if (self.controls) |controls| try controls.close(context);
        if (self.hint_below.len > 0) try context.e(Text{ .selectable = false, .key = partKey(self.rect.key, .detail), .content = self.hint_below, .style = self.hint_below_style });
        try self.rect.close(context);
    }
};

pub const LinkedSwitch = struct { is_flipped: bool, is_link_clicked: bool };

/// What openCard returns.
pub const Section = struct {
    /// Borrows the Widgets that opened it.
    widgets: *Widgets,
    block: Rect,
    card: Rect,
    /// The option clicked in its HeadingPicker this frame.
    picked: ?usize = null,
    /// Its HeadingButton was clicked this frame.
    is_button_clicked: bool = false,

    pub fn close(self: Section, context: *ui.Frame) !void {
        self.widgets.open.section = null;
        try self.card.close(context);
        try self.block.close(context);
    }
};

/// A card's heading while controls can still be added to its line.
const TitleLine = struct { key: ui.Key, block: Rect, line: Rect, is_hidden: bool };

/// What openHeading returns, with room for the caller's controls open at the heading's end.
pub const Heading = struct {
    /// Borrows the Widgets that opened it.
    widgets: *Widgets,
    title: TitleLine,
    controls: Rect,
    card_key: ui.Key,

    /// Ends the heading and opens its card; the caller closes that.
    pub fn openCard(self: Heading, context: *ui.Frame) !Section {
        try self.controls.close(context);
        return self.widgets.openUnderTitle(context, self.card_key, self.title, false);
    }
};

/// What openColumns returns, with the left column open.
pub const Columns = struct {
    /// Borrows the Widgets that opened it.
    widgets: *Widgets,
    row: Rect,
    column: Rect,
    /// A search left nothing in the left column, so the right one is drawn in its place.
    is_left_hidden: bool,

    /// Closes the left column and opens the right one.
    pub fn next(self: *Columns, context: *ui.Frame) !void {
        try self.column.close(context);
        self.column = .{ .key = self.row.key.indexed(2), .style = &style.page_column };
        self.widgets.search.captureColumn(self.column.key.hash());
        _ = try self.column.open(context);
    }

    pub fn close(self: Columns, context: *ui.Frame) !void {
        try self.column.close(context);
        self.widgets.open.has_short_sliders = false;
        // The right column keeps its width.
        if (self.is_left_hidden) try context.e(Rect{ .key = self.row.key.indexed(3), .style = &style.page_column });
        try self.row.close(context);
    }
};

/// What openScrollPane returns; closing it closes the pane and its content column.
pub const ScrollPane = struct {
    pane: Rect,
    content: Rect,

    pub fn close(self: ScrollPane, context: *ui.Frame) !void {
        try self.content.close(context);
        try self.pane.close(context);
    }
};

/// Set by markRow.
const RowGlyph = struct { glyph: glyphs.Glyph, color: ui.Color };

/// What openEmptyBench returns; closing it ends its button row and itself.
pub const EmptyState = struct {
    state: Rect,
    actions: Rect,

    pub fn close(self: EmptyState, context: *ui.Frame) !void {
        try self.actions.close(context);
        try self.state.close(context);
    }
};

/// What openBench returns, with the list's side open.
pub const Bench = struct {
    /// Borrows the Widgets that opened it.
    widgets: *Widgets,
    row: Rect,
    /// The page's width before the list took its share; close gives it back, as the search draws every page in one frame.
    whole_page_width: f32,
    detail: ?ScrollPane = null,

    /// Once the list is drawn: the selected item's details, which scroll apart from it.
    pub fn openDetail(self: *Bench, context: *ui.Frame) !void {
        const detail = try self.widgets.openScrollPane(context, self.detailKey(), style.list_bench_detail);
        self.widgets.open.detail_pane = detail.pane.key;
        self.detail = detail;
    }

    pub fn close(self: Bench, context: *ui.Frame) !void {
        self.widgets.open.detail_pane = null;
        self.widgets.open.page_width = self.whole_page_width;
        if (self.detail) |detail| try detail.close(context);
        try self.row.close(context);
    }

    /// Call when another item is picked, so its details start with what it's called.
    pub fn scrollDetailToTop(self: Bench, context: *ui.Frame) void {
        if (context.ui().state.get(.scroll, self.detailKey().hash())) |scroll| scroll.offset = .{ 0, 0 };
    }

    fn detailKey(self: Bench) ui.Key {
        return self.row.key.indexed(1);
    }
};

/// What openInspector returns, with its rows open.
pub const Inspector = struct {
    /// Borrows the Widgets that opened it.
    widgets: *Widgets,
    block: Rect,
    card: Rect,
    rows: ScrollPane,

    pub fn close(self: Inspector, context: *ui.Frame) !void {
        const open = &self.widgets.open;
        open.section = null;
        open.is_in_inspector = false;
        try self.rows.close(context);
        try self.card.close(context);
        try self.block.close(context);
    }
};

/// What openRoster returns: the caller draws its rows, then close draws the footer.
pub const Roster = struct {
    /// Borrows the Widgets that opened it.
    widgets: *Widgets,
    key: ui.Key,
    card: Rect,
    rows: ScrollPane,

    /// The column holding the rows inside their scroll pane, for ReorderList.liftedStyle.
    pub fn rowsKey(self: Roster) ui.Key {
        return self.paneKey().indexed(1);
    }

    /// Closes the rows, then draws the footer every list shares; returns which of its buttons was clicked.
    pub fn close(self: Roster, context: *ui.Frame, footer: RosterFooter) !RosterAction {
        try self.rows.close(context);
        try self.widgets.fitRoster(context, footer);
        const foot = Rect{ .key = self.key.indexed(2), .style = &style.roster_footer };
        _ = try foot.open(context);
        if (footer.note.len > 0) {
            self.widgets.search.captureText(lang.text(footer.note));
            try boxedText(context, self.key.indexed(5), footer.note, &style.roster_note, &style.row_hint);
        }
        const buttons = Rect{ .key = self.key.indexed(6), .style = &style.roster_buttons };
        _ = try buttons.open(context);
        var action: RosterAction = .none;
        self.widgets.search.captureText(lang.text(footer.add_label));
        if (footer.has_open_clients) {
            self.widgets.search.captureText(lang.text(ADD_OPEN_CLIENTS));
            if (try glyphButton(context, self.key.indexed(4), .import, ADD_OPEN_CLIENTS, &style.roster_add, false)) action = .add_open_clients;
            if (try namedIconButton(context, self.key.indexed(3), .add, footer.add_label, &style.icon_button)) action = .add;
        } else if (try glyphButton(context, self.key.indexed(3), .add, footer.add_label, &style.roster_add, footer.is_add_disabled)) {
            action = .add;
        }
        try buttons.close(context);
        try foot.close(context);
        try self.card.close(context);
        // Added rows go last.
        if (action != .none) self.widgets.scrollToEnd(context, self.paneKey());
        return action;
    }

    fn paneKey(self: Roster) ui.Key {
        return self.key.indexed(1);
    }
};

pub const RosterFooter = struct {
    /// e.g. "Add Character"; the button draws its own add glyph.
    add_label: []const u8,
    is_add_disabled: bool = false,
    /// Makes the wide button Add Open Clients, with a + beside it for adding one by hand.
    has_open_clients: bool = false,
    /// What the list is for, or how it fills, in English.
    note: []const u8 = "",
};

pub const RosterAction = enum { none, add, add_open_clients };

pub const TextOptions = struct {
    is_grown: bool = false,
    is_bold: bool = false,
};

/// What an optional colour row changed to.
pub const ColorChange = union(enum) {
    cleared,
    set: u32,

    /// As the setting saves it; null when cleared.
    pub fn color(self: ColorChange) ?u32 {
        return switch (self) {
            .cleared => null,
            .set => |argb| argb,
        };
    }
};

/// What openColorCell returns: the caller draws its colour, then closes it.
pub const ColorCell = struct {
    /// Borrows the Widgets that opened it.
    widgets: *Widgets,
    rect: Rect,
    /// What closing puts back with useControlName.
    previous_name: ?[]const u8,
    is_lit: bool,

    pub fn close(self: ColorCell, context: *ui.Frame) !void {
        const open = &self.widgets.open;
        open.is_row_click_pending = false;
        open.was_row_lit = self.is_lit;
        _ = self.widgets.useControlName(self.previous_name);
        try self.rect.close(context);
    }
};

/// A slider's ends, and the step it moves by.
pub const SliderRange = struct { min: f32, max: f32, step: f32 = 1 };

/// A finished drag: the item at `from_index` now goes before the one that was at `before_index`.
pub const Move = struct { from_index: usize, before_index: usize };

/// A card's row is inset for its hover highlight; a modal's or a field sits flush with what's around it.
const RowLook = enum { card, flush };

/// A row being dragged, drawn under the cursor with a gap where it would land.
const Lifted = struct {
    from_index: usize,
    /// The gap's place among the other rows.
    slot: usize,
    /// Where the row's top is drawn, in window coordinates.
    top: f32,
    row_height: f32,
};

/// Draws a reorderable list: call next for each row, then end; draw the row it returns last, with liftedStyle.
pub const ReorderList = struct {
    /// Borrows the Widgets that began it.
    widgets: *Widgets,
    lifted: ?Lifted,
    /// Rows before this can't be moved, so the gap never opens among them.
    first_slot: usize,
    slot: usize = 0,

    pub fn begin(widgets: *Widgets, context: *ui.Frame, base: ui.Key, count: usize, first_slot: usize) ReorderList {
        const lifted = widgets.reorderLifted(context, base);
        const is_valid = if (lifted) |row| row.from_index < count else false;
        return .{ .widgets = widgets, .lifted = if (is_valid) lifted else null, .first_slot = first_slot };
    }

    /// Whether to draw row `index` in its place; false for the lifted row, which is drawn after end.
    pub fn next(self: *ReorderList, context: *ui.Frame, index: usize) !bool {
        const lifted = self.lifted orelse return true;
        if (index == lifted.from_index) return false;
        try self.gapIfDue(context, lifted);
        self.slot += 1;
        return true;
    }

    /// After the rows; returns the lifted row's index, if one is being dragged.
    pub fn end(self: *const ReorderList, context: *ui.Frame) !?usize {
        const lifted = self.lifted orelse return null;
        try self.gapIfDue(context, lifted);
        return lifted.from_index;
    }

    /// `row_style` raised and under the cursor, over the rows container keyed `container`; unchanged when no row is lifted.
    pub fn liftedStyle(self: *const ReorderList, context: *ui.Frame, container: ui.Key, row_style: *const ui.Style) !*const ui.Style {
        const lifted = self.lifted orelse return row_style;
        const box = measuredBox(context.ui(), container);
        const lifted_style = try context.arena().create(ui.Style);
        lifted_style.* = row_style.with(style.lifted_row);
        lifted_style.width = .fixed(box.w());
        lifted_style.offset = .{ 0, lifted.top - box.y() };
        return lifted_style;
    }

    fn gapIfDue(self: *const ReorderList, context: *ui.Frame, lifted: Lifted) !void {
        if (self.slot != @max(lifted.slot, self.first_slot)) return;
        if (self.widgets.pending.reorder) |*drag| drag.drawn_slot_index = self.slot;
        const gap_style = try context.arena().create(ui.Style);
        gap_style.* = style.reorder_gap.with(.{ .height = .fixed(lifted.row_height) });
        try context.e(Rect{ .key = .src(@src()), .style = gap_style });
    }
};

/// What the frame being drawn has open.
const Open = struct {
    /// Set by openFillingTab, whose content leaves its right margin to each section and notice.
    is_in_filling_tab: bool = false,
    section: ?u64 = null,
    /// The open section is one of openInspector's, which leaves its notices their margins.
    is_in_inspector: bool = false,
    /// Between openNarrowColumns and its close, where a row's width leaves little room for a slider.
    has_short_sliders: bool = false,
    /// Settings rows drawn so far in the open section; every one after the first gets a divider above it.
    section_row_count: usize = 0,
    /// Settings rows opened and not yet closed; never above 1, since the fields below hold one row's state.
    row_depth: usize = 0,
    /// Whether the settings row being drawn is lit; see isRowLit.
    is_row_lit: bool = false,
    /// The last settings row closed was lit; see wasRowLit.
    was_row_lit: bool = false,
    /// The settings row being drawn had its label clicked, and no control in it has taken the click yet; see takeRowClick.
    is_row_click_pending: bool = false,
    /// The open binding row, for controlsRoom; null outside one.
    binding_row: ?BindingRow = null,
    /// The settings row's shown label, which nameControl gives its controls; borrowed for the frame, null outside a labelled row.
    row_label: ?[]const u8 = null,
    /// Set by useRowPart: which of the row's controls are being drawn; borrowed for the frame.
    row_part: ?[]const u8 = null,
    /// Set by describeRow for the card row opened next; already translated and borrowed for the frame, empty for none.
    row_hint: []const u8 = "",
    /// Set by describeRowWithLink: where the link after `row_hint` leads.
    row_hint_link: ?NoteLink = null,
    /// Set by warnRow: `row_hint` is a problem rather than an explanation.
    is_row_hint_warning: bool = false,
    /// Set by splitRowRoom: how many equal parts controlsRoom divides the row's room into.
    row_room_shares: usize = 1,
    /// Set by markRow for the card row opened next.
    row_glyph: ?RowGlyph = null,
    /// Set by usePageWidth, for openColumns.
    page_width: f32 = 0,
    /// The scroll pane of openBench's details, while they're open.
    detail_pane: ?ui.Key = null,
    /// The columns opened last were too narrow to sit side by side.
    are_columns_stacked: bool = false,
};

/// Measured by one frame for the next, which beginFrame hands over.
const Carried = struct {
    /// Every master list's width this frame: wide enough for last frame's widest footer and row names.
    roster_width: f32 = style.ROSTER_WIDTH,
    roster_width_next: f32 = style.ROSTER_WIDTH,
};

/// A row being dragged to a new place in its list.
const Reorder = struct {
    list: u64,
    from_index: usize,
    start_y: f64,
    /// From the row's top to the cursor at the press, so the lifted row stays where it was picked up.
    grab_y: f32,
    row_height: f32,
    insert_index: usize,
    /// The gap's slot in this frame's layout, starting at `from_index`, where the row sits before it lifts.
    drawn_slot_index: usize,
    /// The gap's slot in the layout the measured boxes come from, a frame behind.
    measured_slot_index: usize,
    has_moved: bool = false,
};

/// Clicks and drags that carry on over frames until they're used up or the window closes.
const Pending = struct {
    confirm_key: ?u64 = null,
    confirm_until_ms: i64 = 0,
    /// Scroll panes that just had something added at their end, to scroll there when next opened; searched linearly, since there are only a few.
    scroll_to_end: [MAX_PENDING_SCROLLS]u64 = undefined,
    scroll_to_end_count: usize = 0,
    reorder: ?Reorder = null,
    /// Set by requestPlace; see takeRequestedPlace.
    requested_place: ?Place = null,
    /// The section scrollTabToSection jumped to, whose heading flashes the accent colour.
    flash_section: ?u64 = null,
    flash_start_ms: i64 = 0,
};

pub const Widgets = struct {
    /// Reset as each frame begins, so a frame that failed partway can't leave anything open.
    open: Open = .{},
    carried: Carried = .{},
    pending: Pending = .{},
    /// Logged once per opening of the window, since a frame draws many times a second.
    has_reported_misuse: bool = false,
    /// Borrows the window's; widgets add their text to its index.
    search: *search_mod.Search,

    pub fn beginFrame(self: *Widgets) void {
        self.open = .{};
        self.carried.roster_width = self.carried.roster_width_next;
        self.carried.roster_width_next = style.ROSTER_WIDTH;
    }

    /// How wide the open tab is inside its margins; call before drawing it.
    pub fn usePageWidth(self: *Widgets, width: f32) void {
        self.open.page_width = width;
    }

    pub fn pageWidth(self: *const Widgets) f32 {
        return self.open.page_width;
    }

    /// After the frame has drawn: logs a section or row that a caller didn't close.
    pub fn endFrame(self: *Widgets) void {
        if (self.open.section != null) self.reportMisuse("a section wasn't closed");
        if (self.open.row_depth > 0) self.reportMisuse("a settings row wasn't closed");
        if (self.open.row_hint.len > 0 or self.open.row_hint_link != null or self.open.row_glyph != null) self.reportMisuse("a row was described but not drawn");
    }

    /// The content of a tab that fills it itself; the caller closes it.
    pub fn openFillingTab(self: *Widgets, context: *ui.Frame, key: ui.Key) !Rect {
        self.open.is_in_filling_tab = true;
        const fill = Rect{ .key = key, .style = &style.content_fill };
        _ = try fill.open(context);
        return fill;
    }

    /// How wide a row of openColumns' cards is inside its insets, once the columns are open.
    pub fn columnRowRoom(self: *const Widgets) f32 {
        const column_width = if (self.open.are_columns_stacked) self.open.page_width else self.columnWidth();
        return column_width - 2 * style.SECTION_EDGE;
    }

    /// One of two columns side by side across the page.
    pub fn columnWidth(self: *const Widgets) f32 {
        return (self.open.page_width - style.COLUMN_GAP) / 2;
    }

    /// Two columns of cards, the left one open, or one under the other where a column would be too narrow; the caller closes it.
    pub fn openColumns(self: *Widgets, context: *ui.Frame, key: ui.Key) !Columns {
        return self.openSizedColumns(context, key, self.columnWidth() >= style.MIN_COLUMN_WIDTH);
    }

    /// openColumns for rows short enough to sit side by side in less room, e.g. beside a wide list; their sliders are shorter too.
    pub fn openNarrowColumns(self: *Widgets, context: *ui.Frame, key: ui.Key) !Columns {
        const column_width = self.columnWidth();
        const are_side_by_side = column_width >= style.MIN_NARROW_COLUMN_WIDTH;
        self.open.has_short_sliders = are_side_by_side and column_width < style.MIN_COLUMN_WIDTH;
        return self.openSizedColumns(context, key, are_side_by_side);
    }

    /// A card whose rows each say what they do under their label, through describeRow; the caller closes it.
    pub fn openCard(self: *Widgets, context: *ui.Frame, comptime title: []const u8, options: CardOptions) !Section {
        return self.openNamedCard(context, title, title, options);
    }

    /// openCard for a title that a card on any tab already has; `name` keys it apart, as the search draws every tab in one frame.
    pub fn openNamedCard(self: *Widgets, context: *ui.Frame, comptime name: []const u8, comptime title: []const u8, options: CardOptions) !Section {
        const opened = try self.openTitle(context, name, title, options.hint, options.scope);
        const picked = if (options.picker) |picker| try self.headingPicker(context, name, picker, &style.card_picker_holder) else null;
        const is_button_clicked = if (options.button) |button| try self.headingButton(context, name, button) else false;
        if (options.link) |place| {
            const label = try context.arena().print("{s} \u{203A}", .{lang.text(place.page.tab().label())});
            if (try link(context, .str("knots.title_link:" ++ name), label)) self.requestPlace(context, place);
        }
        var card = try self.openUnderTitle(context, .str("knots.card:" ++ name), opened, options.fills_column);
        card.picked = picked;
        card.is_button_clicked = is_button_clicked;
        return card;
    }

    /// A part's settings scrolling in their own card under its name, `width` wide, as one section of the search.
    /// `shown_title`: already translated, as it may be the user's own name for the part.
    /// `description`: English; empty for none.
    pub fn openInspector(self: *Widgets, context: *ui.Frame, key: ui.Key, shown_title: []const u8, description: []const u8, width: f32) !Inspector {
        _ = try self.captureSection(context, key, shown_title, description);
        const block = Rect{ .key = key, .style = try withWidth(context, &style.section_block_fill, width) };
        _ = try block.open(context);
        try shownCardHeading(context, key.indexed(1), try fittedText(context, shown_title, &style.heading, width), try self.headingStyle(context, key.hash()), description);
        const card = Rect{ .key = key.indexed(2), .style = &style.inspector };
        _ = try card.open(context);
        const rows = try self.openScrollPane(context, key.indexed(3), style.inspector_scroll);
        self.startSection(key.hash());
        self.open.is_in_inspector = true;
        return .{ .widgets = self, .block = block, .card = card, .rows = rows };
    }

    /// openNamedCard's heading alone, for the caller to end in its own controls before opening the card under it; `hint`, in English, may be empty.
    pub fn openHeading(self: *Widgets, context: *ui.Frame, comptime name: []const u8, comptime title: []const u8, hint: []const u8) !Heading {
        const opened = try self.openTitle(context, name, title, hint, .profile);
        return .{ .widgets = self, .title = opened, .controls = try headingHolder(context, name, &style.card_picker_holder), .card_key = .str("knots.card:" ++ name) };
    }

    /// Under a card's rows, in English: what none of their hints has room for, then a link to where that's set.
    pub fn cardNote(self: *Widgets, context: *ui.Frame, key: ui.Key, content: []const u8, target: ?NoteLink) !void {
        return self.cardNoteWithLinks(context, key, content, if (target) |to| &.{to} else &.{});
    }

    /// cardNote for something set in several places.
    pub fn cardNoteWithLinks(self: *Widgets, context: *ui.Frame, key: ui.Key, content: []const u8, targets: []const NoteLink) !void {
        const shown = lang.text(content);
        self.search.captureText(shown);
        const box = Rect{ .key = key, .style = &style.card_note };
        _ = try box.open(context);
        try context.e(Text{ .selectable = false, .key = key.indexed(1), .content = shown, .style = &style.hint });
        if (targets.len > 0) {
            const links = Rect{ .key = key.indexed(2), .style = &style.card_note_links };
            _ = try links.open(context);
            for (targets, 0..) |to, index| {
                const label = try context.arena().print("{s} \u{203A}", .{lang.text(to.label)});
                if (try link(context, links.key.indexed(index), label)) self.requestPlace(context, to.place);
            }
            try links.close(context);
        }
        try box.close(context);
    }

    /// Opens `page`, under its tab's name, for a setting that lives there.
    pub fn pageLink(self: *Widgets, context: *ui.Frame, key: ui.Key, page: tab.Page) !void {
        const label = try context.arena().print("{s} \u{203A}", .{lang.text(page.tab().label())});
        if (try link(context, key, label)) self.requestPlace(context, .{ .page = page });
    }

    /// What the card row opened next does, in English, shown under its label.
    pub fn describeRow(self: *Widgets, hint: []const u8) void {
        self.describeRowAs(lang.text(hint));
    }

    /// describeRow with `shown` already translated, e.g. a count; borrowed for the frame.
    pub fn describeRowAs(self: *Widgets, shown: []const u8) void {
        self.open.row_hint = shown;
        self.open.is_row_hint_warning = false;
        self.search.captureText(shown);
    }

    /// describeRow ending in a link to what the row hangs on; `hint` may be empty.
    pub fn describeRowWithLink(self: *Widgets, hint: []const u8, target: NoteLink) void {
        self.describeRow(hint);
        self.open.row_hint_link = target;
    }

    /// In place of describeRow: what's wrong with the setting in the card row opened next, already translated; borrowed for the frame.
    pub fn warnRow(self: *Widgets, shown: []const u8) void {
        self.open.row_hint = shown;
        self.open.is_row_hint_warning = true;
    }

    /// Puts `glyph` before the label of the card row opened next.
    pub fn markRow(self: *Widgets, glyph: glyphs.Glyph, color: ui.Color) void {
        self.open.row_glyph = .{ .glyph = glyph, .color = color };
    }

    /// A label-then-controls row; the caller adds the controls and closes it.
    pub fn openBinding(self: *Widgets, context: *ui.Frame, key: ui.Key, label: []const u8) !Row {
        return self.openNamedBinding(context, key, lang.text(label));
    }

    /// openBinding with `shown` already translated, or the user's own name for it.
    pub fn openNamedBinding(self: *Widgets, context: *ui.Frame, key: ui.Key, shown: []const u8) !Row {
        const row = try self.openSettingsRow(context, key, &style.settings_row, .card);
        self.search.captureText(shown);
        const label_style = try rowLabelStyle(context, shown);
        const room = measuredBox(context.ui(), key).w() - 2 * style.ROW_INSET;
        self.open.binding_row = if (room > 0) .{ .room = room, .label = shown, .label_style = label_style } else null;
        try self.rowLabel(context, key, shown, label_style);
        return row;
    }

    /// openBinding whose controls drop under the label when they don't fit beside it.
    pub fn openWrappingBinding(self: *Widgets, context: *ui.Frame, key: ui.Key, label: []const u8) !Row {
        return self.openNamedWrappingBinding(context, key, lang.text(label));
    }

    /// openWrappingBinding with `shown` already translated, or the user's own name for it.
    pub fn openNamedWrappingBinding(self: *Widgets, context: *ui.Frame, key: ui.Key, shown: []const u8) !Row {
        const ui_state = context.ui();
        const controls_key = key.indexed(ROW_CONTROLS_INDEX);
        // Unmeasured, the controls stay beside the label for a frame, then move if they don't fit.
        if (ui_state.state.get(.measured, controls_key.hash()) == null) context.requestRedraw();
        _ = try ui_state.state.getOrCreate(.measured, ui_state.allocator, controls_key.hash());
        const label_style = try rowLabelStyle(context, shown);
        // The controls fit their content on either line, so last frame's width can't flip the choice back.
        const controls_width = measuredBox(ui_state, controls_key).w();
        const room = measuredBox(ui_state, key).w() - 2 * style.ROW_INSET;
        const word_width = if (label_style.width) |width| width.min else 0;
        const label_width = if (self.open.row_hint.len > 0) @max(word_width, @min(try textWidth(context, self.open.row_hint, &style.row_hint), ROW_HINT_MIN_WIDTH)) else word_width;
        const wraps = controls_width > 0 and room > 0 and label_width + style.settings_row.gap.? + controls_width > room;
        var row = try self.openSettingsRow(context, key, if (wraps) &style.settings_row_wrapped else &style.settings_row, .card);
        // Wrapped, the controls have the row to themselves.
        self.open.binding_row = if (room > 0) .{ .room = room, .label = if (wraps) null else shown, .label_style = label_style } else null;
        self.search.captureText(shown);
        try self.rowLabel(context, key, shown, label_style);
        const controls = Rect{ .key = controls_key, .style = &style.row_controls };
        _ = try controls.open(context);
        row.controls = controls;
        return row;
    }

    /// openBinding whose controls are always under the label, sharing the row's whole width, e.g. a folder's path and its Browse button.
    pub fn openStackedBinding(self: *Widgets, context: *ui.Frame, key: ui.Key, label: []const u8) !Row {
        var row = try self.openSettingsRow(context, key, &style.stacked_row, .card);
        const shown = lang.text(label);
        self.search.captureText(shown);
        try self.rowLabel(context, key, shown, &style.label);
        const controls = Rect{ .key = key.indexed(ROW_CONTROLS_INDEX), .style = &style.stacked_controls };
        _ = try controls.open(context);
        row.controls = controls;
        return row;
    }

    /// Widens every master list, from the next frame, to fit `name` on one line with `lead` before it and `badge` after it, each a width or 0 for none.
    pub fn fitRosterRow(self: *Widgets, context: *ui.Frame, name: []const u8, lead: f32, badge: f32) !void {
        const gap = comptime style.roster_row.gap.?;
        const needed = rosterRowWidth(try textWidth(context, name, &style.roster_name_selected), lead);
        self.widenRosters(context, if (badge > 0) needed + gap + badge else needed);
    }

    /// A list beside the selected item's details, filling the tab; the search finds both, bar their cards, under `title`.
    pub fn openBench(self: *Widgets, context: *ui.Frame, comptime title: []const u8) !Bench {
        return self.openSizedBench(context, title, self.carried.roster_width);
    }

    /// openBench with a list `list_width` wide, which the caller draws itself instead of through openRoster.
    pub fn openSizedBench(self: *Widgets, context: *ui.Frame, comptime title: []const u8, list_width: f32) !Bench {
        const key = sectionKey(title);
        // Shown even where the search doesn't match it, since the list picks whose cards are searched.
        _ = try self.captureSection(context, key, lang.text(title), "");
        const row = Rect{ .key = key, .style = &style.list_bench };
        _ = try row.open(context);
        const whole_page_width = self.open.page_width;
        self.open.page_width -= list_width + style.LIST_BENCH_GAP;
        return .{ .widgets = self, .row = row, .whole_page_width = whole_page_width };
    }

    /// The row at the top of openBench's details holding the item's fields, stacked where they'd be too narrow side by side; the caller closes it.
    pub fn openHeadFields(self: *const Widgets, context: *ui.Frame, key: ui.Key) !Rect {
        const fields = Rect{ .key = key, .style = if (self.areHeadFieldsStacked()) &style.bench_head_fields_stacked else &style.bench_head_fields };
        _ = try fields.open(context);
        return fields;
    }

    /// Whether openHeadFields puts its fields under each other.
    pub fn areHeadFieldsStacked(self: *const Widgets) bool {
        return self.open.page_width < style.MIN_HEAD_FIELDS_WIDTH;
    }

    /// A label over its control over `hint`, or over what warnRow said; the caller adds the control and closes it.
    pub fn openField(self: *Widgets, context: *ui.Frame, key: ui.Key, label: []const u8, hint: []const u8) !Row {
        var row = try self.openSettingsRow(context, key, &style.field, .flush);
        const shown = lang.text(label);
        self.search.captureText(shown);
        const room = measuredBox(context.ui(), key).w();
        self.open.binding_row = if (room > 0) .{ .room = room, .label = null, .label_style = &style.field_label } else null;
        row.hint_below = lang.text(hint);
        self.search.captureText(row.hint_below);
        if (self.open.row_hint.len > 0) {
            row.hint_below = self.open.row_hint;
            row.hint_below_style = &style.row_hint_warning;
            self.open.row_hint = "";
        }
        // After its hint is taken, which would otherwise show beside the label.
        try self.rowLabel(context, key, shown, &style.field_label);
        return row;
    }

    /// For openRoster's list over a card of settings all its rows share; the caller closes it.
    pub fn openRosterColumn(self: *const Widgets, context: *ui.Frame, key: ui.Key) !Rect {
        const column = Rect{ .key = key, .style = try withWidth(context, &style.roster_column, self.carried.roster_width) };
        _ = try column.open(context);
        return column;
    }

    /// How wide a line under a roster row's name can be beside `badge`, already translated or empty, and the delete button.
    pub fn rosterDetailRoom(self: *const Widgets, context: *ui.Frame, badge: []const u8) !f32 {
        const gap = comptime style.roster_row.gap.?;
        const room = self.carried.roster_width - rosterRowWidth(0, 0);
        return if (badge.len > 0) room - gap - try textWidth(context, badge, &style.roster_badge) else room;
    }

    /// A list in its own card, whose rows scroll above its add buttons.
    pub fn openRoster(self: *Widgets, context: *ui.Frame, key: ui.Key) !Roster {
        const card = Rect{ .key = key, .style = try withWidth(context, &style.roster, self.carried.roster_width) };
        _ = try card.open(context);
        return .{ .widgets = self, .key = key, .card = card, .rows = try self.openScrollPane(context, key.indexed(1), style.roster_scroll) };
    }

    /// A message and a row for buttons in place of openBench, before its list has anything in it; the caller closes it.
    pub fn openEmptyBench(self: *Widgets, context: *ui.Frame, comptime tab_title: []const u8, title: []const u8, message: []const u8) !EmptyState {
        const key = sectionKey(tab_title);
        _ = try self.captureSection(context, key, lang.text(tab_title), "");
        const state = Rect{ .key = key, .style = &style.empty_bench };
        _ = try state.open(context);
        const shown_title = lang.text(title);
        const shown_message = lang.text(message);
        self.search.captureText(shown_title);
        self.search.captureText(shown_message);
        try context.e(Text{ .selectable = false, .key = key.indexed(1), .content = shown_title, .style = &style.heading });
        try context.e(Text{ .selectable = false, .key = key.indexed(2), .content = shown_message, .style = &style.muted_text });
        const actions = Rect{ .key = key.indexed(3), .style = &style.empty_bench_actions };
        _ = try actions.open(context);
        return .{ .state = state, .actions = actions };
    }

    /// Adds every open EVE client, for a row with no room for its name.
    pub fn addOpenClientsButton(self: *Widgets, context: *ui.Frame, key: ui.Key, button_style: *const ui.Style) !bool {
        self.search.captureText(lang.text(ADD_OPEN_CLIENTS));
        return namedIconButton(context, key, .import, ADD_OPEN_CLIENTS, button_style);
    }

    /// addOpenClientsButton with its name where that fits in `room`.
    pub fn fittedAddOpenClientsButton(self: *Widgets, context: *ui.Frame, key: ui.Key, room: f32) !bool {
        if (try glyphButtonWidth(context, ADD_OPEN_CLIENTS) > room) return self.addOpenClientsButton(context, key, &style.icon_button);
        self.search.captureText(lang.text(ADD_OPEN_CLIENTS));
        return glyphButton(context, key, .import, ADD_OPEN_CLIENTS, &style.add_button, false);
    }

    /// Whether the settings row being drawn is under the mouse, for controls that show more of themselves while it is.
    pub fn isRowLit(self: *const Widgets) bool {
        return self.open.is_row_lit;
    }

    /// isRowLit for the row just closed, for a preview of what it sets.
    pub fn wasRowLit(self: *const Widgets) bool {
        return self.open.was_row_lit;
    }

    /// Names the controls drawn next as nameControl does in a row, e.g. a switch beside a heading; returns the previous name, for putting back.
    pub fn useControlName(self: *Widgets, name: ?[]const u8) ?[]const u8 {
        const previous = self.open.row_label;
        self.open.row_label = name;
        return previous;
    }

    /// Ends the names of the controls drawn next with `part`, already translated, until the row closes or null drops it.
    pub fn useRowPart(self: *Widgets, part: ?[]const u8) void {
        self.open.row_part = part;
    }

    /// Names a button that many rows have, e.g. "Cycle Forward, Set key"; `action`, already translated, stands alone outside a labelled row.
    pub fn rowAction(self: *const Widgets, context: *ui.Frame, action: []const u8) ![]const u8 {
        const name = try self.controlName(context) orelse return action;
        return joinedName(context, name, action);
    }

    /// Gives the control keyed `key`, once drawn, the settings row's label as its name, for screen readers and UI tests.
    pub fn nameControl(self: *const Widgets, context: *ui.Frame, key: ui.Key) !void {
        const name = try self.controlName(context) orelse return;
        try context.ui().setAccessibilityName(key.hash(), name);
    }

    /// nameControl for a colour swatch, which knots leaves out of the accessibility tree: a button with its colour as the value.
    pub fn nameColor(self: *const Widgets, context: *ui.Frame, key: ui.Key, argb: u32) !void {
        const name = try self.controlName(context) orelse return;
        try describeColor(context, key, name, argb, null);
    }

    /// nameControl for a dropdown, which knots names by its choice: `choice` moves to its value.
    pub fn nameSelect(self: *const Widgets, context: *ui.Frame, key: ui.Key, choice: []const u8) !void {
        const name = try self.controlName(context) orelse return;
        const ui_state = context.ui();
        const is_open = if (ui_state.state.get(.select_input, key.hash())) |state| state.open else false;
        try ui_state.setAccessibility(key.hash(), .{ .role = .select, .name = name, .state = .{ .expanded = is_open, .value_text = choice } });
    }

    /// True once per label click on the settings row being drawn, for the first control in it that acts on one, e.g. by taking focus.
    pub fn takeRowClick(self: *Widgets) bool {
        defer self.open.is_row_click_pending = false;
        return self.open.is_row_click_pending;
    }

    /// The width the open binding row's controls have beside its label on one line, or under it once wrapped; null outside one or before it's measured.
    pub fn controlsRoom(self: *const Widgets, context: *ui.Frame) !?f32 {
        const row = self.open.binding_row orelse return null;
        const room = if (row.label) |label| row.room - try labelWidth(context, label, row.label_style) - style.settings_row.gap.? else row.room;
        const shares: f32 = @floatFromInt(self.open.row_room_shares);
        return (room - style.row_controls.gap.? * (shares - 1)) / shares;
    }

    /// Gives each of the open binding row's `count` controls an equal part of controlsRoom, until the row closes.
    pub fn splitRowRoom(self: *Widgets, count: usize) void {
        self.open.row_room_shares = count;
    }

    /// A row of a table, its cells `gap` apart after its label, in English and empty for a row that draws its own; the caller closes it.
    pub fn openTableRow(self: *Widgets, context: *ui.Frame, key: ui.Key, gap: f32, label: []const u8) !Row {
        const row_style = try context.arena().create(ui.Style);
        row_style.* = style.settings_row.with(.{ .gap = gap });
        const row = try self.openSettingsRow(context, key, row_style, .card);
        if (label.len == 0) return row;
        const shown = lang.text(label);
        self.search.captureText(shown);
        try self.rowLabel(context, key, shown, try rowLabelStyle(context, shown));
        return row;
    }

    /// The caller's own cells, spaced and divided like other settings rows; the caller closes it.
    pub fn openRow(self: *Widgets, context: *ui.Frame, key: ui.Key) !Row {
        return self.openSettingsRow(context, key, &style.settings_row, .card);
    }

    /// openRow for a modal, flush with its text and buttons; the caller closes it.
    pub fn openModalFieldRow(self: *Widgets, context: *ui.Frame, key: ui.Key) !Row {
        return self.openSettingsRow(context, key, &style.settings_row, .flush);
    }

    /// Scrolls the pane keyed `key`, e.g. TAB_CONTENT_KEY, to its end from the next frame, once what was added there is drawn.
    pub fn scrollToEnd(self: *Widgets, context: *ui.Frame, key: ui.Key) void {
        const id = key.hash();
        context.requestRedraw();
        if (std.mem.findScalar(u64, self.pending.scroll_to_end[0..self.pending.scroll_to_end_count], id) != null) return;
        if (self.pending.scroll_to_end_count == MAX_PENDING_SCROLLS) return;
        self.pending.scroll_to_end[self.pending.scroll_to_end_count] = id;
        self.pending.scroll_to_end_count += 1;
    }

    /// Scrolls the open tab so section `id` sits where its first section does, and flashes its heading; a section not yet measured only flashes.
    pub fn scrollTabToSection(self: *Widgets, context: *ui.Frame, id: u64) !void {
        const ui_state = context.ui();
        self.pending.flash_section = id;
        self.pending.flash_start_ms = ui_state.input.now_ms;
        context.requestRedraw();
        const section = ui_state.state.get(.measured, id) orelse return;
        const pane = measuredBox(ui_state, TAB_CONTENT_KEY);
        const content = measuredBox(ui_state, TAB_CONTENT_KEY.indexed(1));
        const offset = std.math.clamp(section.box.y() - content.y(), 0, @max(0, content.h() - pane.h()));
        (try ui_state.state.getOrCreate(.scroll, ui_state.allocator, TAB_CONTENT_KEY.hash())).offset = .{ 0, offset };
    }

    /// How much of openBench's details shows from the top of `key` down, less `footer_height` and at least `least`, for a list that scrolls by itself.
    pub fn remainingDetailHeight(self: *const Widgets, context: *ui.Frame, key: ui.Key, footer_height: f32, least: f32) !f32 {
        const pane = self.open.detail_pane orelse return least;
        return @max(least, @floor(try heightBelow(context, pane, key) - footer_height));
    }

    /// Keeps a scrollbar gutter only while scrolling, so rows otherwise reach the edge.
    pub fn openScrollPane(self: *Widgets, context: *ui.Frame, key: ui.Key, styles: style.ScrollPane) !ScrollPane {
        const content_key = key.indexed(1);
        const ui_state = context.ui();
        if (std.mem.findScalar(u64, self.pending.scroll_to_end[0..self.pending.scroll_to_end_count], key.hash())) |index| {
            self.pending.scroll_to_end_count -= 1;
            self.pending.scroll_to_end[index] = self.pending.scroll_to_end[self.pending.scroll_to_end_count];
            (try ui_state.state.getOrCreate(.scroll, ui_state.allocator, key.hash())).offset = .{ 0, SCROLL_TO_END };
        }
        _ = try ui_state.state.getOrCreate(.measured, ui_state.allocator, key.hash());
        _ = try ui_state.state.getOrCreate(.measured, ui_state.allocator, content_key.hash());
        // Measured last frame; the content column fits its rows, so it outgrows the pane once the pane scrolls.
        const is_scrolling = blk: {
            const pane = ui_state.state.get(.measured, key.hash()) orelse break :blk false;
            const content = ui_state.state.get(.measured, content_key.hash()) orelse break :blk false;
            break :blk content.height > pane.height;
        };
        if (ui_state.state.get(.measured, key.hash())) |pane| {
            if (pane.height == 0) context.requestRedraw();
        }
        const pane = Rect{ .key = key, .style = if (is_scrolling) styles.scrolling else styles.pane };
        _ = try pane.open(context);
        const content = Rect{ .key = content_key, .style = styles.content };
        _ = try content.open(context);
        return .{ .pane = pane, .content = content };
    }

    /// A table's rows, scrolling by themselves in the height the page has left for them, at least `least`.
    pub fn openTableScroll(self: *Widgets, context: *ui.Frame, key: ui.Key, least: f32) !ScrollPane {
        const height = try remainingHeight(context, key, least);
        return self.openScrollPane(context, key, .{
            .pane = try withMaxHeight(context, style.table_scroll.pane, height),
            .scrolling = try withMaxHeight(context, style.table_scroll.scrolling, height),
            .content = style.table_scroll.content,
        });
    }

    /// A scrolling middle for openModal's `modal_key` prompt, short enough that `footer`, its last row, stays in the window.
    pub fn openModalScroll(self: *Widgets, context: *ui.Frame, modal_key: ui.Key, key: ui.Key, footer: ui.Key) !ScrollPane {
        const ui_state = context.ui();
        const heading_key = partKey(modal_key, .heading);
        _ = try ui_state.state.getOrCreate(.measured, ui_state.allocator, heading_key.hash());
        _ = try ui_state.state.getOrCreate(.measured, ui_state.allocator, footer.hash());
        // Measured last frame: the heading and footer keep their heights however tall the pane gets.
        const heading = measuredBox(ui_state, heading_key);
        const pane = measuredBox(ui_state, key);
        const last = measuredBox(ui_state, footer);
        if (last.h() == 0) context.requestRedraw();
        const window_height: f32 = @floatFromInt(context.input().logical_extent.height);
        const above = pane.y() - heading.y();
        const below = last.y() + last.h() - (pane.y() + pane.h());
        const max_height = @max(0, window_height - style.MODAL_CHROME_HEIGHT - above - below);
        return self.openScrollPane(context, key, .{
            .pane = try withMaxHeight(context, style.modal_scroll.pane, max_height),
            .scrolling = try withMaxHeight(context, style.modal_scroll.scrolling, max_height),
            .content = style.modal_scroll.content,
        });
    }

    /// Returns the index clicked, unless it's `selected`.
    pub fn segmented(self: *Widgets, context: *ui.Frame, key: ui.Key, options: []const []const u8, selected: usize) !?usize {
        return self.sizedSegmented(context, key, options, selected, .natural);
    }

    /// segmented with its options sharing the width it's given, for a narrow column such as the sidebar.
    pub fn fillingSegmented(self: *Widgets, context: *ui.Frame, key: ui.Key, options: []const []const u8, selected: usize) !?usize {
        return self.sizedSegmented(context, key, options, selected, .filling);
    }

    /// segmented with each option on or off by itself; returns the index clicked, to flip.
    pub fn toggleSegments(self: *Widgets, context: *ui.Frame, key: ui.Key, options: []const []const u8, selected: []const bool) !?usize {
        std.debug.assert(options.len == selected.len);
        const group = Rect{ .key = key, .style = &style.segmented };
        _ = try group.open(context);
        var clicked_index: ?usize = null;
        for (options, selected, 0..) |option, is_selected, index| {
            if (try self.segment(context, key.indexed(index + 1), option, is_selected, .natural)) clicked_index = index;
        }
        try group.close(context);
        return clicked_index;
    }

    /// `label` left, the caller's controls right; the caller closes it.
    pub fn openModalRow(self: *Widgets, context: *ui.Frame, key: ui.Key, label: []const u8) !Row {
        const row = try self.openModalFieldRow(context, key);
        try self.rowLabel(context, key, lang.text(label), &style.label);
        return row;
    }

    /// switchRow for a modal, flush with its text and buttons.
    pub fn modalSwitchRow(self: *Widgets, context: *ui.Frame, key: ui.Key, label: []const u8, is_checked: *bool) !void {
        const row = try self.openModalRow(context, key, label);
        const is_flipped = try self.toggleSwitch(context, key.indexed(4), is_checked);
        try row.close(context);
        if (row.is_clicked and !is_flipped) is_checked.* = !is_checked.*;
    }

    /// Unset inherits `fallback`, shown struck through; Reset unsets it.
    pub fn optionalColorBox(self: *const Widgets, context: *ui.Frame, key: ui.Key, current: ?u32, fallback: u32) !?ColorChange {
        const picker_key = optionalPickerKey(key);
        var change: ?ColorChange = null;
        var value = color_convert.fromArgb(current orelse fallback);
        var is_reset = false;
        if ((try context.interact(ColorPicker{
            .key = picker_key,
            .value = &value,
            .style = &style.color_picker,
            .parts = COLOR_PARTS,
            .show_hex = false,
            .show_alpha = false,
            .is_unset = current == null,
            .reset = &is_reset,
            .reset_label = lang.text("Reset"),
        })).changed) change = .{ .set = color_convert.toArgb(value) };
        try self.nameColor(context, picker_key, current orelse fallback);
        if (is_reset) change = .cleared;
        return change;
    }

    /// Half a grid row of optional colours: optionalColorBox after its label, with a button to unset it once it's set.
    pub fn optionalColorCell(self: *Widgets, context: *ui.Frame, key: ui.Key, label: []const u8, current: ?u32, fallback: u32) !?ColorChange {
        const shown = lang.text(label);
        self.search.captureText(shown);
        const cell = Rect{ .key = key, .style = &style.color_cell };
        _ = try cell.open(context);
        const previous_name = self.useControlName(shown);
        defer _ = self.useControlName(previous_name);
        try context.e(Text{ .selectable = false, .key = partKey(key, .label), .content = shown, .style = &style.color_cell_label });
        const is_cleared = current != null and try quietIconButton(context, partKey(key, .glyph), .reset, try self.rowAction(context, lang.text("Reset")), false);
        const change = try self.optionalColorBox(context, key, current, fallback);
        try cell.close(context);
        return if (is_cleared) .cleared else change;
    }

    /// Half a style.color_line, its `label` and tooltip `hint` in English; the caller draws its colour, and wasRowLit goes by it once closed.
    pub fn openColorCell(self: *Widgets, context: *ui.Frame, key: ui.Key, label: []const u8, hint: []const u8) !ColorCell {
        const shown = lang.text(label);
        const shown_hint = lang.text(hint);
        self.search.captureText(shown);
        self.search.captureText(shown_hint);
        const hover = try hoverOf(context, key);
        const cell_style = try context.arena().create(ui.Style);
        cell_style.* = style.color_line_cell.with(.{ .background = hover.fill() });
        const ui_state = context.ui();
        _ = try ui_state.openStyled(key, .{ .base = &Rect.base.root, .user = cell_style }, .{}, .{ .interactive = true });
        const tip = Tooltip{ .key = partKey(key, .wrapped), .content = shown_hint, .style = &style.spacer };
        const is_clicked = hover.is_live and (ui_state.leftClicked(key.hash(), .exact) or ui_state.leftClicked(tip.key.hash(), .within));
        self.open.is_row_click_pending = is_clicked;
        // The picker that takes the click opens after it has drawn.
        if (is_clicked) context.requestRedraw();
        _ = try tip.open(context);
        try context.e(Text{ .selectable = false, .key = partKey(key, .label), .content = shown, .style = &style.color_cell_label });
        try tip.close(context);
        return .{ .widgets = self, .rect = .{ .key = key, .style = cell_style }, .previous_name = self.useControlName(shown), .is_lit = hover.is_lit };
    }

    /// Call for each row, keyed `base.indexed(index)`, before drawing it: a press on `handle` starts dragging it.
    pub fn reorderRowByHandle(self: *Widgets, context: *ui.Frame, base: ui.Key, index: usize, handle: ui.Key) !void {
        return self.trackReorderRow(context, base, index, context.ui().leftPressed(handle.hash(), .within));
    }

    /// reorderRowByHandle for a row dragged by anything but its button keyed `button`, with the move cursor unless the row sets its own.
    pub fn reorderRowAroundButton(self: *Widgets, context: *ui.Frame, base: ui.Key, index: usize, button: ui.Key) !void {
        const ui_state = context.ui();
        const row_id = base.indexed(index).hash();
        const button_id = button.hash();
        if (ui_state.isHoveredWithin(row_id) and !ui_state.isHoveredWithin(button_id)) ui_state.requestCursor(.move);
        return self.trackReorderRow(context, base, index, ui_state.leftPressed(row_id, .within) and !ui_state.leftPressed(button_id, .within));
    }

    /// Call once the rows are drawn: follows the drag, and returns the move once it's dropped somewhere new.
    pub fn reorderFinish(self: *Widgets, context: *ui.Frame, base: ui.Key, count: usize) ?Move {
        const drag = if (self.pending.reorder) |*active| active else return null;
        if (drag.list != base.hash()) return null;
        const ui_state = context.ui();
        const mouse_y = ui_state.input.mouse_pos[1];
        if (ui_state.input.mouseButton(.left).down) {
            if (@abs(mouse_y - drag.start_y) > DRAG_THRESHOLD) drag.has_moved = true;
            if (drag.has_moved) {
                ui_state.requestCursor(.move);
                const place: reorder_math.Drag = .{
                    .from_index = drag.from_index,
                    .measured_slot_index = drag.measured_slot_index,
                    .top = @as(f32, @floatCast(mouse_y)) - drag.grab_y,
                    .row_height = drag.row_height,
                };
                if (rowMiddles(context, base, count)) |middles| {
                    drag.insert_index = reorder_math.insertIndex(middles, place);
                } else |err| slog.err("Failed to follow a dragged row: {}", .{err});
                context.requestRedraw();
            }
            drag.measured_slot_index = drag.drawn_slot_index;
            return null;
        }
        const finished = drag.*;
        self.pending.reorder = null;
        context.requestRedraw();
        if (!finished.has_moved or !reorder_math.isMove(finished.from_index, finished.insert_index)) return null;
        return .{ .from_index = finished.from_index, .before_index = finished.insert_index };
    }

    /// openGroup around all of a page's cards, for a tab with a switch beside its name.
    pub fn openPageGroup(self: *const Widgets, context: *ui.Frame, key: ui.Key, is_enabled: bool) !Group {
        var group = try openAnyGroup(context, key, if (self.open.is_in_filling_tab) &style.page_group_fill else &style.page_group, is_enabled);
        group.veil = &style.group_veil_background;
        return group;
    }

    /// The first click arms it and shows `confirm_label`; a second within CONFIRM_TIMEOUT_MS returns true.
    pub fn confirmButton(self: *Widgets, context: *ui.Frame, key: ui.Key, label: []const u8, confirm_label: []const u8, button_style: *const ui.Style, armed_style: *const ui.Style) !bool {
        const is_armed = self.isConfirmArmed(context, key);
        const is_clicked = (try context.interact(Button{
            .key = key,
            .label = lang.text(if (is_armed) confirm_label else label),
            .style = if (is_armed) armed_style else button_style,
        })).clicked;
        return is_clicked and self.takeConfirmClick(context, key);
    }

    /// A trash button that asks for a second click, red meanwhile; `name`, already translated, says what it removes.
    pub fn deleteButton(self: *Widgets, context: *ui.Frame, key: ui.Key, name: []const u8) !bool {
        return self.styledDeleteButton(context, key, name, .{ .unarmed = &style.icon_button_danger, .armed = &style.icon_button_confirm, .color = style.TEXT });
    }

    /// deleteButton at the end of a list's row keyed `row_key`, without a box until it's hovered; `name` is the item's, already translated.
    pub fn rowDeleteButton(self: *Widgets, context: *ui.Frame, row_key: ui.Key, name: []const u8) !bool {
        const key = rowDeleteKey(row_key);
        const color = if (context.ui().isHoveredWithin(key.hash())) style.DESTRUCTIVE else style.TEXT_SECONDARY;
        const shown = try lang.format(context.arena(), "Remove {name}", .{ .name = name });
        return self.styledDeleteButton(context, key, shown, .{ .unarmed = &style.row_delete, .armed = &style.row_delete_armed, .color = color });
    }

    /// crossButton that asks for a second click, showing OK meanwhile.
    pub fn confirmCrossButton(self: *Widgets, context: *ui.Frame, key: ui.Key, name: []const u8) !bool {
        if (!self.isConfirmArmed(context, key)) return try crossButton(context, key, name) and self.takeConfirmClick(context, key);
        const ok = lang.text("OK");
        const is_clicked = (try context.interact(Button{ .key = key, .label = ok, .style = &style.icon_button_confirm })).clicked;
        try context.ui().setAccessibilityName(key.hash(), try joinedName(context, name, ok));
        return is_clicked and self.takeConfirmClick(context, key);
    }

    /// Above a tab's sections, for what's as it should be but still holds something back, so without the caution colour.
    pub fn note(self: *const Widgets, context: *ui.Frame, key: ui.Key, content: []const u8) !void {
        const inset = try self.openNoticeInset(context, key);
        try boxedText(context, key, content, &style.note, &style.note_text);
        if (inset) |opened| try opened.close(context);
    }

    /// A warning above a tab's sections that something is off; its button opens `target`, which turns it on.
    pub fn noticeWithButton(self: *Widgets, context: *ui.Frame, key: ui.Key, content: []const u8, button_label: []const u8, target: Place) !void {
        if (try self.noticeWithAction(context, key, content, button_label)) self.requestPlace(context, target);
    }

    /// noticeWithButton for a button that puts it right on the spot; returns whether it was clicked.
    pub fn noticeWithAction(self: *const Widgets, context: *ui.Frame, key: ui.Key, content: []const u8, button_label: []const u8) !bool {
        const inset = try self.openNoticeInset(context, key);
        const box = Rect{ .key = key, .style = &style.notice_with_button };
        _ = try box.open(context);
        try context.e(Text{ .selectable = false, .key = key.indexed(1), .content = lang.text(content), .style = &style.notice_text });
        const is_clicked = (try context.interact(Button{ .key = key.indexed(2), .label = lang.text(button_label), .style = &style.notice_button })).clicked;
        try box.close(context);
        if (inset) |opened| try opened.close(context);
        return is_clicked;
    }

    /// Opens `target` once this frame's page is drawn.
    pub fn requestPlace(self: *Widgets, context: *ui.Frame, target: Place) void {
        self.pending.requested_place = target;
        context.requestRedraw();
    }

    /// The place requestPlace asked for since the last call, for form to open once the page is drawn.
    pub fn takeRequestedPlace(self: *Widgets) ?Place {
        defer self.pending.requested_place = null;
        return self.pending.requested_place;
    }

    /// Returns whether the user moved it this frame.
    pub fn slider(self: *const Widgets, context: *ui.Frame, key: ui.Key, value: *f32, range: SliderRange) !bool {
        return self.sizedSlider(context, key, value, range, self.fixedSlider());
    }

    /// slider with its own track width, e.g. to leave room for more controls in its row.
    pub fn sizedSlider(self: *const Widgets, context: *ui.Frame, key: ui.Key, value: *f32, range: SliderRange, track_style: *const ui.Style) !bool {
        const track = Rect{ .key = key, .style = track_style };
        _ = try track.open(context);
        const response = try context.interact(SliderInput{
            .key = key.indexed(1),
            .value = value,
            .min = range.min,
            .max = range.max,
            .steps = range.step,
            .parts = .{ .track = &style.slider_track, .fill = &style.slider_fill, .thumb = &style.slider_thumb },
        });
        try self.nameControl(context, key.indexed(1));
        try track.close(context);
        return response.changed;
    }

    /// For a list to pick from, where a setting would have a switch; returns whether the user ticked or cleared it this frame.
    /// `label`: empty draws the box alone, named by nameControl.
    pub fn checkbox(self: *Widgets, context: *ui.Frame, key: ui.Key, label: []const u8, is_checked: *bool) !bool {
        const shown = lang.text(label);
        self.search.captureText(shown);
        const response = try context.interact(Checkbox{
            .key = key,
            .checked = is_checked,
            // An empty label would still take the gap beside the box, pushing it off centre.
            .label = if (shown.len > 0) shown else null,
            .style = &style.checkbox,
            .parts = .{ .box = &style.checkbox_box, .label = &style.checkbox_label },
        });
        if (shown.len == 0) try self.nameControl(context, key);
        return response.changed;
    }

    /// knots has no switch: a pill button with a sliding knob; returns whether it flipped.
    pub fn toggleSwitch(self: *const Widgets, context: *ui.Frame, key: ui.Key, is_checked: *bool) !bool {
        // knots never animates layout, so the knob is pushed along by a spacer whose width is eased here.
        const position = context.ui().anim(key.hash(), "knob", if (is_checked.*) 1 else 0, .{ .duration_ms = style.SWITCH_ANIMATION_MS });
        const spacer = try context.arena().create(ui.Style);
        spacer.* = .{ .width = .fixed(position * style.SWITCH_TRAVEL) };
        const button = Button{ .key = key, .style = &style.switch_track };
        const response = try button.openResponse(context);
        try context.ui().setAccessibility(response.id, .{ .role = .checkbox, .name = try self.controlName(context) orelse "", .state = .{ .checked = is_checked.* } });
        try context.e(Rect{ .key = partKey(key, .spacer), .style = spacer });
        try context.e(Rect{ .key = partKey(key, .knob), .style = if (is_checked.*) &style.switch_knob_on else &style.switch_knob_off });
        try button.close(context);
        if (!response.clicked) return false;
        is_checked.* = !is_checked.*;
        context.requestRedraw();
        return true;
    }

    /// A click anywhere on the row flips the switch; returns whether it flipped.
    pub fn switchRow(self: *Widgets, context: *ui.Frame, key: ui.Key, label: []const u8, is_checked: *bool) !bool {
        return (try self.linkedSwitchRow(context, key, label, null, is_checked)).is_flipped;
    }

    /// switchRow with a link before the switch.
    pub fn switchRowWithLink(self: *Widgets, context: *ui.Frame, key: ui.Key, label: []const u8, link_label: []const u8, is_checked: *bool) !LinkedSwitch {
        return self.linkedSwitchRow(context, key, label, lang.text(link_label), is_checked);
    }

    /// switchRow with a link to `place`, under its tab's name, before the switch; returns whether it flipped.
    pub fn switchRowWithPlace(self: *Widgets, context: *ui.Frame, key: ui.Key, label: []const u8, place: Place, is_checked: *bool) !bool {
        const shown_link = try context.arena().print("{s} \u{203A}", .{lang.text(place.page.tab().label())});
        const clicked = try self.linkedSwitchRow(context, key, label, shown_link, is_checked);
        if (clicked.is_link_clicked) self.requestPlace(context, place);
        return clicked.is_flipped;
    }

    /// Half a style.switch_cells row: a dot, a label and a switch, which a click anywhere on it flips; returns whether it flipped.
    pub fn switchCell(self: *Widgets, context: *ui.Frame, key: ui.Key, label: []const u8, dot_color: ui.Color, is_checked: *bool) !bool {
        const shown = lang.text(label);
        self.search.captureText(shown);
        const hover = try hoverOf(context, key);
        const cell_style = try context.arena().create(ui.Style);
        cell_style.* = style.switch_cell.with(.{ .background = hover.fill() });
        const cell = Rect{ .key = key, .style = cell_style };
        _ = try context.ui().openStyled(key, .{ .base = &Rect.base.root, .user = cell_style }, .{}, .{ .interactive = true });
        const is_clicked = hover.is_live and context.ui().leftClicked(key.hash(), .exact);
        const dot_style = try context.arena().create(ui.Style);
        dot_style.* = style.part_dot.with(.{ .background = .{ .color = dot_color } });
        try context.e(Rect{ .key = partKey(key, .dot), .style = dot_style });
        try context.e(Text{ .selectable = false, .key = partKey(key, .label), .content = shown, .style = &style.label });
        const previous_name = self.useControlName(shown);
        defer _ = self.useControlName(previous_name);
        const is_flipped = try self.toggleSwitch(context, key.indexed(4), is_checked);
        try cell.close(context);
        if (is_flipped or !is_clicked) return is_flipped;
        is_checked.* = !is_checked.*;
        context.requestRedraw();
        return true;
    }

    /// Counts the card row drawn next: the section's first has no divider above it.
    pub fn nextRowHasDivider(self: *Widgets) bool {
        defer self.open.section_row_count += 1;
        return self.open.section != null and self.open.section_row_count > 0;
    }

    /// Call when the page turns to another item, whose confirm buttons share the last one's keys.
    pub fn disarmConfirm(self: *Widgets) void {
        self.pending.confirm_key = null;
    }

    fn styledDeleteButton(self: *Widgets, context: *ui.Frame, key: ui.Key, name: []const u8, look: DeleteLook) !bool {
        const button_key = partKey(key, .wrapped);
        const is_armed = self.isConfirmArmed(context, button_key);
        const shown = if (is_armed) try joinedName(context, name, lang.text("Confirm")) else name;
        const tip = Tooltip{ .key = key, .content = if (is_armed) lang.text("Click again to confirm.") else name };
        _ = try tip.open(context);
        const is_clicked = try tintedGlyphButton(context, button_key, .delete, shown, "", if (is_armed) look.armed else look.unarmed, false, if (is_armed) style.WHITE else look.color);
        try tip.close(context);
        return is_clicked and self.takeConfirmClick(context, button_key);
    }

    fn openSizedColumns(self: *Widgets, context: *ui.Frame, key: ui.Key, are_side_by_side: bool) !Columns {
        const left_key = key.indexed(1);
        const is_left_hidden = !self.search.columnHasMatches(left_key.hash());
        const columns: Columns = .{
            .widgets = self,
            .row = .{ .key = key, .style = if (are_side_by_side) &style.page_columns else &style.page_columns_stacked },
            .column = .{ .key = left_key, .style = if (is_left_hidden) &style.page_column_hidden else &style.page_column },
            .is_left_hidden = is_left_hidden,
        };
        self.open.are_columns_stacked = !are_side_by_side;
        self.search.captureColumn(left_key.hash());
        _ = try columns.row.open(context);
        _ = try columns.column.open(context);
        return columns;
    }

    /// A slider's track beside other controls.
    fn fixedSlider(self: *const Widgets) *const ui.Style {
        return if (self.open.has_short_sliders) &style.slider_box_narrow else &style.slider_box;
    }

    /// Whether the confirm button keyed `key` was clicked once and still waits for the second.
    fn isConfirmArmed(self: *Widgets, context: *ui.Frame, key: ui.Key) bool {
        if (self.pending.confirm_key != key.hash()) return false;
        // Nothing else redraws the window when the wait runs out.
        context.requestRedraw();
        if (context.ui().input.now_ms < self.pending.confirm_until_ms) return true;
        self.pending.confirm_key = null;
        return false;
    }

    /// For a click on a confirm button: true for the second, which confirms; the first arms it.
    fn takeConfirmClick(self: *Widgets, context: *ui.Frame, key: ui.Key) bool {
        const id = key.hash();
        if (self.pending.confirm_key == id) {
            self.pending.confirm_key = null;
            return true;
        }
        self.pending.confirm_key = id;
        self.pending.confirm_until_ms = context.ui().input.now_ms + CONFIRM_TIMEOUT_MS;
        // This frame already drew it unarmed.
        context.requestRedraw();
        return false;
    }

    /// Keeps a notice in line with the rows or cards around it, where the page or settings column itself leaves no margin; the caller closes it.
    fn openNoticeInset(self: *const Widgets, context: *ui.Frame, key: ui.Key) !?Rect {
        const inset_style = if (self.open.is_in_inspector) &style.inspector_notice_inset else if (self.open.is_in_filling_tab) &style.fill_tab_inset else return null;
        const inset = Rect{ .key = key.indexed(3), .style = inset_style };
        _ = try inset.open(context);
        return inset;
    }

    /// Measures the row for reorderFinish; `is_pressed` picks it up.
    fn trackReorderRow(self: *Widgets, context: *ui.Frame, base: ui.Key, index: usize, is_pressed: bool) !void {
        const ui_state = context.ui();
        const key = base.indexed(index);
        _ = try ui_state.state.getOrCreate(.measured, ui_state.allocator, key.hash());
        if (!is_pressed) return;
        const box = measuredBox(ui_state, key);
        const mouse_y = ui_state.input.mouse_pos[1];
        self.pending.reorder = .{
            .list = base.hash(),
            .from_index = index,
            .start_y = mouse_y,
            .grab_y = @as(f32, @floatCast(mouse_y)) - box.y(),
            .row_height = box.h(),
            .insert_index = index,
            .drawn_slot_index = index,
            .measured_slot_index = index,
        };
    }

    /// For CardOptions.fills_column; the card still grows with its rows past the list's end.
    fn fillingCardStyle(self: *const Widgets, context: *ui.Frame, key: ui.Key) !*const ui.Style {
        const pane = self.open.detail_pane orelse return &style.card;
        if (self.open.are_columns_stacked) return &style.card;
        const height = try heightBelow(context, pane, key);
        // Not laid out yet, or hidden by the search until now.
        if (measuredBox(context.ui(), key).w() == 0) {
            context.requestRedraw();
            return &style.card;
        }
        const filling = try context.arena().create(ui.Style);
        filling.* = style.card.with(.{ .height = .{ .kind = .fit, .min = @max(0, height) } });
        return filling;
    }

    /// Adds a section to the search's index; true where the search doesn't match it, so it's laid out of sight.
    fn captureSection(self: *Widgets, context: *ui.Frame, key: ui.Key, shown_title: []const u8, hint: []const u8) !bool {
        const id = key.hash();
        const ui_state = context.ui();
        _ = try ui_state.state.getOrCreate(.measured, ui_state.allocator, id);
        self.search.captureSection(id);
        self.search.captureText(shown_title);
        self.search.captureText(lang.text(hint));
        return !self.search.sectionMatches(id);
    }

    /// A card's heading with its tag and hint, ready for the controls at its end.
    fn openTitle(self: *Widgets, context: *ui.Frame, comptime name: []const u8, comptime title: []const u8, hint: []const u8, scope: SectionScope) !TitleLine {
        const key = sectionKey(name);
        const shown_title = lang.text(title);
        const is_hidden = try self.captureSection(context, key, shown_title, hint);
        const block = Rect{ .key = key, .style = if (is_hidden) &style.section_hidden else &style.section_block };
        _ = try block.open(context);
        const line = Rect{ .key = .str("knots.title_row:" ++ name), .style = &style.section_title_row };
        _ = try line.open(context);
        try context.e(Text{ .selectable = false, .key = .str("knots.title:" ++ name), .content = shown_title, .style = try self.headingStyle(context, key.hash()) });
        try scopeTag(context, name, scope);
        if (hint.len > 0) {
            try boxedText(context, .str("knots.hint:" ++ name), hint, &style.card_hint_box, &style.hint);
        } else {
            try context.e(Rect{ .key = .str("knots.title_spacer:" ++ name), .style = &style.spacer });
        }
        return .{ .key = key, .block = block, .line = line, .is_hidden = is_hidden };
    }

    /// Ends the heading and opens the card under it.
    fn openUnderTitle(self: *Widgets, context: *ui.Frame, card_key: ui.Key, title: TitleLine, fills_column: bool) !Section {
        try title.line.close(context);
        const card = Rect{ .key = card_key, .style = if (fills_column and !title.is_hidden) try self.fillingCardStyle(context, card_key) else &style.card };
        _ = try card.open(context);
        self.startSection(title.key.hash());
        return .{ .widgets = self, .block = title.block, .card = card };
    }

    /// The card of section `id` is open, its rows still to come.
    fn startSection(self: *Widgets, id: u64) void {
        self.open.section = id;
        self.open.section_row_count = 0;
    }

    /// The picker at the right of the heading of the section opened by `name`; returns the option clicked.
    fn headingPicker(self: *Widgets, context: *ui.Frame, comptime name: []const u8, picker: HeadingPicker, holder_base: *const ui.Style) !?usize {
        const holder = try headingHolder(context, name, holder_base);
        const key: ui.Key = .str("knots.title_picker:" ++ name);
        const label = lang.text(picker.label);
        if (label.len > 0) {
            self.search.captureText(label);
            const text = Rect{ .key = partKey(key, .column), .style = &style.heading_picker };
            _ = try text.open(context);
            try context.e(Text{ .selectable = false, .key = partKey(key, .label), .content = label, .style = &style.heading_picker_label });
            if (picker.hint.len > 0) try context.e(Text{ .selectable = false, .key = partKey(key, .detail), .content = lang.text(picker.hint), .style = &style.hint_plain });
            try text.close(context);
        }
        const picked = try self.segmented(context, key, picker.options, picker.selected);
        try holder.close(context);
        return picked;
    }

    /// The button at the right of the heading of the card opened by `name`; returns whether it was clicked.
    fn headingButton(self: *Widgets, context: *ui.Frame, comptime name: []const u8, button: HeadingButton) !bool {
        const holder = try headingHolder(context, name, &style.card_picker_holder);
        self.search.captureText(lang.text(button.label));
        const key: ui.Key = .str("knots.title_button:" ++ name);
        const is_clicked = (try context.interact(Button{ .key = key, .label = lang.text(button.label), .disabled = button.is_disabled, .style = if (button.is_disabled) try disabledLook(context, &style.heading_button) else &style.heading_button })).clicked;
        try holder.close(context);
        return is_clicked;
    }

    /// Around a control at the right of the heading opened by `name`; the caller closes it.
    fn headingHolder(context: *ui.Frame, comptime name: []const u8, holder_base: *const ui.Style) !Rect {
        // Held to the heading's height and hanging over it, so the control doesn't push the heading away from its hint.
        const title_key: ui.Key = .str("knots.title:" ++ name);
        const ui_state = context.ui();
        _ = try ui_state.state.getOrCreate(.measured, ui_state.allocator, title_key.hash());
        const title_height = measuredBox(ui_state, title_key).h();
        if (title_height == 0) context.requestRedraw();
        const holder_style = try context.arena().create(ui.Style);
        holder_style.* = holder_base.with(.{ .height = if (title_height > 0) .fixed(title_height) else .fit() });
        const holder = Rect{ .key = .str("knots.title_picker_holder:" ++ name), .style = holder_style };
        _ = try holder.open(context);
        return holder;
    }

    /// style.heading, or while section `id` flashes, the accent fading back to its colour.
    fn headingStyle(self: *Widgets, context: *ui.Frame, id: u64) !*const ui.Style {
        if (self.pending.flash_section != id) return &style.heading;
        const elapsed = context.ui().input.now_ms - self.pending.flash_start_ms;
        if (elapsed >= SECTION_FLASH_HOLD_MS + SECTION_FLASH_FADE_MS) {
            self.pending.flash_section = null;
            return &style.heading;
        }
        // Nothing else redraws the window while the colour fades.
        context.requestRedraw();
        const fade_fraction: f32 = @as(f32, @floatFromInt(@max(0, elapsed - SECTION_FLASH_HOLD_MS))) / SECTION_FLASH_FADE_MS;
        const accent = context.ui().theme.primary;
        const own = style.heading.foreground.?.color;
        var color: ui.Color = undefined;
        for (&color.value, accent.value, own.value) |*channel, from, to| channel.* = std.math.lerp(from, to, fade_fraction);
        const flashing = try context.arena().create(ui.Style);
        flashing.* = style.heading.with(.{ .foreground = .{ .color = color } });
        return flashing;
    }

    /// `shown_link`: already translated, null for none.
    fn linkedSwitchRow(self: *Widgets, context: *ui.Frame, key: ui.Key, label: []const u8, shown_link: ?[]const u8, is_checked: *bool) !LinkedSwitch {
        const row = try self.openBinding(context, key, label);
        const is_link_clicked = if (shown_link) |text| try link(context, key.indexed(5), text) else false;
        if (shown_link) |text| try context.ui().setAccessibilityName(key.indexed(5).hash(), try self.rowAction(context, text));
        const is_flipped = try self.toggleSwitch(context, key.indexed(4), is_checked);
        try row.close(context);
        if (is_flipped or is_link_clicked or !row.is_clicked) return .{ .is_flipped = is_flipped, .is_link_clicked = is_link_clicked };
        is_checked.* = !is_checked.*;
        return .{ .is_flipped = true, .is_link_clicked = false };
    }

    fn sizedSegmented(self: *Widgets, context: *ui.Frame, key: ui.Key, options: []const []const u8, selected: usize, sizing: SegmentSizing) !?usize {
        const group = Rect{ .key = key, .style = switch (sizing) {
            .natural => &style.segmented,
            .filling => &style.segmented_filling,
        } };
        _ = try group.open(context);
        var clicked_index: ?usize = null;
        for (options, 0..) |option, index| {
            const is_selected = index == selected;
            if (try self.segment(context, key.indexed(index + 1), option, is_selected, sizing) and !is_selected) clicked_index = index;
        }
        try group.close(context);
        return clicked_index;
    }

    /// One of segmented's buttons; returns whether it was clicked.
    fn segment(self: *Widgets, context: *ui.Frame, key: ui.Key, option: []const u8, is_selected: bool, sizing: SegmentSizing) !bool {
        const shown = lang.text(option);
        self.search.captureText(shown);
        return (try context.interact(Button{
            .key = key,
            .label = shown,
            .style = switch (sizing) {
                .natural => if (is_selected) &style.segment_selected else &style.segment,
                .filling => try fillingSegmentStyle(context, shown, is_selected),
            },
            .parts = .{ .label = if (is_selected) &style.segment_label_selected else &style.segment_label },
        })).clicked;
    }

    /// The settings row's label, then the part of the row being drawn; null outside a labelled row.
    fn controlName(self: *const Widgets, context: *ui.Frame) !?[]const u8 {
        const label = self.open.row_label orelse return null;
        const part = self.open.row_part orelse return label;
        return try joinedName(context, label, part);
    }

    fn reorderLifted(self: *const Widgets, context: *ui.Frame, base: ui.Key) ?Lifted {
        const drag = self.pending.reorder orelse return null;
        if (drag.list != base.hash() or !drag.has_moved) return null;
        const mouse_y: f32 = @floatCast(context.ui().input.mouse_pos[1]);
        return .{
            .from_index = drag.from_index,
            .slot = reorder_math.landingIndex(drag.from_index, drag.insert_index),
            .top = mouse_y - drag.grab_y,
            .row_height = drag.row_height,
        };
    }

    /// markRow's glyph, then the label over describeRow's hint.
    fn rowLabel(self: *Widgets, context: *ui.Frame, row_key: ui.Key, shown: []const u8, label_style: *const ui.Style) !void {
        self.open.row_label = shown;
        const label = Text{ .selectable = false, .key = row_key.indexed(1), .content = shown, .style = label_style };
        if (self.open.row_glyph) |mark| {
            const box = Rect{ .key = partKey(row_key, .badge), .style = &style.row_glyph_box };
            _ = try box.open(context);
            try context.e(Canvas{ .key = partKey(row_key, .glyph), .commands = try glyphs.commands(context.arena(), mark.glyph, glyphs.ICON_SIZE, mark.color.value), .style = &style.row_glyph });
            try box.close(context);
            self.open.row_glyph = null;
        }
        const hint = self.open.row_hint;
        const hint_link = self.open.row_hint_link;
        if (hint.len == 0 and hint_link == null) return context.e(label);
        self.open.row_hint = "";
        self.open.row_hint_link = null;
        // Sized like the label, so it still pushes the row's controls to the end.
        const column_style = try context.arena().create(ui.Style);
        column_style.* = style.row_text.with(.{ .width = label_style.width });
        const column = Rect{ .key = partKey(row_key, .column), .style = column_style };
        _ = try column.open(context);
        try context.e(label);
        const hint_style: *const ui.Style = if (self.open.is_row_hint_warning) &style.row_hint_warning else &style.row_hint;
        if (hint_link) |target| {
            try self.linkedHint(context, row_key, hint, hint_style, target);
        } else {
            try context.e(Text{ .selectable = false, .key = partKey(row_key, .detail), .content = hint, .style = hint_style });
        }
        try column.close(context);
    }

    /// A row's hint with its link on the same line, or under it where the two don't fit beside the row's controls.
    fn linkedHint(self: *Widgets, context: *ui.Frame, row_key: ui.Key, hint: []const u8, hint_style: *const ui.Style, target: NoteLink) !void {
        const arena = context.arena();
        const ui_state = context.ui();
        const column_key = partKey(row_key, .column);
        _ = try ui_state.state.getOrCreate(.measured, ui_state.allocator, column_key.hash());
        const room = measuredBox(ui_state, column_key).w();
        if (room == 0) context.requestRedraw();
        const label = try arena.print("{s} \u{203A}", .{lang.text(target.label)});
        const hint_width = @ceil(try textWidth(context, hint, hint_style));
        const is_one_line = hint_width + style.row_hint_line.gap.? + try textWidth(context, label, &style.link) <= room;
        const line = Rect{ .key = partKey(row_key, .line), .style = if (is_one_line) &style.row_hint_line else &style.row_hint_lines };
        _ = try line.open(context);
        if (hint.len > 0) {
            const text_style = try arena.create(ui.Style);
            text_style.* = if (is_one_line) hint_style.with(.{ .width = .fixed(hint_width) }) else hint_style.*;
            try context.e(Text{ .selectable = false, .key = partKey(row_key, .detail), .content = hint, .style = text_style });
        }
        const link_key = partKey(row_key, .wrapped);
        if (try link(context, link_key, label)) self.requestPlace(context, target.place);
        try ui_state.setAccessibilityName(link_key.hash(), try self.rowAction(context, label));
        try line.close(context);
    }

    /// Widens every list, from the next frame, to fit `footer`'s buttons.
    fn fitRoster(self: *Widgets, context: *ui.Frame, footer: RosterFooter) !void {
        const card_padding = comptime style.roster.padding.?;
        var needed = card_padding.left() + try glyphButtonWidth(context, if (footer.has_open_clients) ADD_OPEN_CLIENTS else footer.add_label) + card_padding.right();
        if (footer.has_open_clients) needed += style.roster_buttons.gap.? + style.CONTROL_HEIGHT;
        self.widenRosters(context, needed);
    }

    /// Every master list takes this frame's widest `needed` from the next frame, up to style.ROSTER_MAX_WIDTH.
    fn widenRosters(self: *Widgets, context: *ui.Frame, needed: f32) void {
        const width = @min(@ceil(needed), style.ROSTER_MAX_WIDTH);
        self.carried.roster_width_next = @max(self.carried.roster_width_next, width);
        if (width > self.carried.roster_width) context.requestRedraw();
    }

    /// Grows against the row's controls but never below `shown`'s longest word, so a crowded row wraps its label between words rather than inside one.
    fn rowLabelStyle(context: *ui.Frame, shown: []const u8) !*const ui.Style {
        const base = &style.label;
        var widest: f32 = 0;
        var words = std.mem.tokenizeScalar(u8, shown, ' ');
        while (words.next()) |word| widest = @max(widest, try textWidth(context, word, base));
        const fitted = try context.arena().create(ui.Style);
        fitted.* = base.with(.{ .width = .{ .kind = .grow, .min = @ceil(widest) } });
        return fitted;
    }

    fn reportMisuse(self: *Widgets, problem: []const u8) void {
        if (self.has_reported_misuse) return;
        self.has_reported_misuse = true;
        slog.err("Failed to keep the configuration window's layout in order: {s}", .{problem});
    }

    fn openSettingsRow(self: *Widgets, context: *ui.Frame, key: ui.Key, row_style: *const ui.Style, look: RowLook) !Row {
        if (self.open.row_depth > 0) self.reportMisuse("a settings row was opened inside another");
        self.open.row_depth += 1;
        const has_divider = self.nextRowHasDivider();
        const ui_state = context.ui();
        const hover = try hoverOf(context, key);
        self.open.is_row_lit = hover.is_lit;
        const lit_style = try context.arena().create(ui.Style);
        lit_style.* = switch (look) {
            .card => row_style.with(style.card_row).with(.{ .background = hover.fill(), .border_width = .edges(if (has_divider) 1 else 0, 0, 0, 0) }),
            .flush => row_style.*,
        };
        // Interactive, so the cursor moving onto another row redraws, and a click on the label lands on the row.
        _ = try ui_state.openStyled(key, .{ .base = &Rect.base.root, .user = lit_style }, .{}, .{ .interactive = true });
        const is_clicked = hover.is_live and ui_state.leftClicked(key.hash(), .exact);
        self.open.is_row_click_pending = is_clicked;
        // The control that takes the click changes after it has drawn, e.g. a dropdown opening.
        if (is_clicked) context.requestRedraw();
        return .{ .widgets = self, .rect = .{ .key = key, .style = lit_style }, .is_clicked = is_clicked };
    }
};

/// The key of the card opened by `name`, its title unless opened with openNamedCard.
pub fn sectionKey(comptime name: []const u8) ui.Key {
    return .str("knots.section:" ++ name);
}

/// Inside the component keyed `key`, apart from what knots keys that component's own parts with.
pub fn partKey(key: ui.Key, part: Part) ui.Key {
    return key.indexed(PART_NAMESPACE).indexed(@backingInt(part));
}

/// rowDeleteButton's in the row keyed `row_key`.
pub fn rowDeleteKey(row_key: ui.Key) ui.Key {
    return partKey(row_key, .delete);
}

/// optionalColorBox's picker in `key`'s row.
pub fn optionalPickerKey(key: ui.Key) ui.Key {
    return key.indexed(3);
}

/// Opened with `title` as its heading, the rest of the dialog dimmed and blurred behind it; the caller fills and closes it.
pub fn openModal(context: *ui.Frame, key: ui.Key, is_open: *bool, panel_style: *const ui.Style, title: []const u8) !Dialog {
    const dialog = Dialog{ .is_open = is_open, .key = key, .style = panel_style, .parts = .{ .backdrop = &style.modal_backdrop } };
    _ = try dialog.open(context);
    try context.e(Text{ .selectable = false, .key = partKey(key, .heading), .content = title, .style = &style.heading });
    return dialog;
}

/// Rising from `anchor`'s top edge, aligned to its left edge, or its right where there's no room; the caller fills and closes it.
pub fn openMenu(context: *ui.Frame, key: ui.Key, is_open: *bool, anchor: Box, width: f32) !Dialog {
    const extent = context.input().logical_extent;
    const max_x = @max(POPOVER_MARGIN, @as(f32, @floatFromInt(extent.width)) - width - POPOVER_MARGIN);
    // The profile button sits closer to the window's edge than the margin.
    const min_x = @min(POPOVER_MARGIN, anchor.x());
    const x = std.math.clamp(if (anchor.x() <= max_x) anchor.x() else anchor.x() + anchor.w() - width, min_x, max_x);
    const bottom = @max(POPOVER_MARGIN, @as(f32, @floatFromInt(extent.height)) - anchor.y() + MENU_GAP);
    // The backdrop's padding is how far the panel sits from the window's bottom-left corner.
    const backdrop = try context.arena().create(ui.Style);
    backdrop.* = .{
        .@"align" = .end,
        .justify = .start,
        .padding = .init(POPOVER_MARGIN, POPOVER_MARGIN, bottom, x),
        .background = .transparent,
    };
    const dialog = Dialog{ .is_open = is_open, .key = key, .style = try withWidth(context, &style.menu, width), .parts = .{ .backdrop = backdrop } };
    _ = try dialog.open(context);
    return dialog;
}

/// Zero until `key` has been laid out with a measured state.
pub fn measuredBox(ui_state: *ui.UI, key: ui.Key) Box {
    const measured = ui_state.state.get(.measured, key.hash()) orelse return .zero;
    return measured.box;
}

/// Over the open element's edge, `size` big; `padding` is the element's, which absolute children start inside.
pub fn dashedOutline(context: *ui.Frame, key: ui.Key, size: [2]f32, padding: [2]f32) !void {
    const arena = context.arena();
    var commands: std.ArrayList(Canvas.DrawCmd) = .empty;
    try addDashes(arena, &commands, .{ 0, 0, size[0], size[1] }, style.MUTED.value);
    const outline_style = try arena.create(ui.Style);
    outline_style.* = .{ .position = .absolute, .offset = .{ -padding[0], -padding[1] }, .width = .fixed(size[0]), .height = .fixed(size[1]) };
    try context.e(Canvas{ .key = key, .commands = commands.items, .style = outline_style });
}

/// Draws the dashes one by one, since knots' borders can't be dashed; `box` is x, y, width and height on the canvas.
pub fn addDashes(arena: std.mem.Allocator, commands: *std.ArrayList(Canvas.DrawCmd), box: [4]f32, color: [4]f32) !void {
    const left, const top, const width, const height = box;
    const dash = style.CHIP_DASH_LENGTH;
    var x: f32 = 0;
    while (x < width) : (x += dash * 2) {
        const length = @min(dash, width - x);
        try commands.append(arena, .{ .fill_rect = .{ .x = left + x, .y = top, .w = length, .h = 1, .color = color } });
        try commands.append(arena, .{ .fill_rect = .{ .x = left + x, .y = top + height - 1, .w = length, .h = 1, .color = color } });
    }
    var y: f32 = 0;
    while (y < height) : (y += dash * 2) {
        const length = @min(dash, height - y);
        try commands.append(arena, .{ .fill_rect = .{ .x = left, .y = top + y, .w = 1, .h = length, .color = color } });
        try commands.append(arena, .{ .fill_rect = .{ .x = left + width - 1, .y = top + y, .w = 1, .h = length, .color = color } });
    }
}

/// style.select as wide as the longest of `labels`, with SelectInput's padding, arrow and border around it.
pub fn fittedSelect(context: *ui.Frame, labels: []const []const u8) !*const ui.Style {
    return selectStyle(context, labels, 0, SELECT_MAX_WIDTH);
}

/// fittedSelect no wider than `max_width`, cutting a longer label short, e.g. a font beside its size and weight.
pub fn cappedSelect(context: *ui.Frame, labels: []const []const u8, max_width: f32) !*const ui.Style {
    return selectStyle(context, labels, 0, max_width);
}

/// fittedSelect for a row's only control, at least SELECT_MIN_WIDTH so a section's dropdowns line up.
pub fn rowSelect(context: *ui.Frame, labels: []const []const u8) !*const ui.Style {
    return selectStyle(context, labels, SELECT_MIN_WIDTH, SELECT_MAX_WIDTH);
}

/// Shows option `selected_index` in the closed dropdown keyed `key`, which otherwise keeps its own choice; call before drawing it.
pub fn syncSelect(context: *ui.Frame, key: ui.Key, selected_index: u32) void {
    const state = context.ui().state.get(.select_input, key.hash()) orelse return;
    if (!state.open) state.selected = selected_index;
}

/// How wide `text` draws in `text_style`'s font and size, in the window's logical pixels.
pub fn textWidth(context: *ui.Frame, text: []const u8, text_style: *const ui.Style) !f32 {
    const ui_state = context.ui();
    const layout = try ui_state.textLayout(text, fontSize(ui_state, text_style), text_style.font, 0);
    return layout.width / ui_state.content_scale;
}

/// How tall a line of `text_style`'s text is, in the window's logical pixels.
pub fn lineHeight(context: *ui.Frame, text_style: *const ui.Style) !f32 {
    const ui_state = context.ui();
    return ui_state.lineHeight(fontSize(ui_state, text_style), text_style.font);
}

/// How wide fillingSegmented needs to be to show each option in full.
pub fn fillingSegmentedWidth(context: *ui.Frame, options: []const []const u8) !f32 {
    const group = comptime style.segmented_filling;
    // Top, right, bottom, left.
    const border = comptime group.border_width.?.value;
    var width = group.padding.?.left() + group.padding.?.right() + border[3] + border[1] + group.gap.? * @as(f32, @floatFromInt(options.len -| 1));
    for (options) |option| width += try fillingSegmentWidth(context, lang.text(option));
    return width;
}

/// How wide segmented draws `options`, in English.
pub fn segmentedWidth(context: *ui.Frame, options: []const []const u8) !f32 {
    const group = comptime style.segmented;
    // Top, right, bottom, left.
    const border = comptime group.border_width.?.value;
    const padding = comptime style.segment.padding.?;
    var width = group.padding.?.left() + group.padding.?.right() + border[3] + border[1] + group.gap.? * @as(f32, @floatFromInt(options.len -| 1));
    for (options) |option| {
        const shown = lang.text(option);
        // Whichever is picked, the control keeps to the width.
        const label_width = @max(try textWidth(context, shown, &style.segment_label), try textWidth(context, shown, &style.segment_label_selected));
        width += padding.left() + @ceil(label_width) + padding.right();
    }
    return width;
}

/// Ends in "..." to fit `max_width`, as knots only clips; `text` itself if it fits or the width's unknown, else in the frame's arena.
pub fn fittedText(context: *ui.Frame, text: []const u8, text_style: *const ui.Style, max_width: f32) ![]const u8 {
    if (max_width <= 0 or try textWidth(context, text, text_style) <= max_width) return text;
    const ellipsis = "...";
    var end = text.len;
    while (end > 0) {
        end -= 1;
        // Back to the start of a UTF-8 character, so none is cut in half.
        while (end > 0 and text[end] & 0xC0 == 0x80) end -= 1;
        const candidate = try context.arena().print("{s}{s}", .{ std.mem.trimEnd(u8, text[0..end], " "), ellipsis });
        if (try textWidth(context, candidate, text_style) <= max_width) return candidate;
    }
    return ellipsis;
}

/// `base` at a fixed `width`, made in the frame's arena.
pub fn withWidth(context: *ui.Frame, base: *const ui.Style, width: f32) !*const ui.Style {
    const sized = try context.arena().create(ui.Style);
    sized.* = base.with(.{ .width = .fixed(width) });
    return sized;
}

/// `base` fitting its content up to `max_height`, made in the frame's arena.
pub fn withMaxHeight(context: *ui.Frame, base: *const ui.Style, max_height: f32) !*const ui.Style {
    const sized = try context.arena().create(ui.Style);
    sized.* = base.with(.{ .height = .{ .kind = .fit, .max = max_height } });
    return sized;
}

/// A master list's row, showing the hand cursor while hovered; the caller closes it.
pub fn openRosterRow(context: *ui.Frame, row: Button) !Button.Response {
    const response = try row.openResponse(context);
    if (response.hovered) context.ui().requestCursor(.pointer);
    return response;
}

/// The widest badge that leaves `name` on `lines` in the widest master list, below 0 when the name alone overruns it; `lead` as in fitRosterRow.
pub fn rosterBadgeRoom(context: *ui.Frame, name: []const u8, lines: NameLines, lead: f32) !f32 {
    const name_width = switch (lines) {
        .one => try textWidth(context, name, &style.roster_name_selected),
        .two => try twoLineWidth(context, name, &style.roster_name_selected),
    };
    return style.ROSTER_MAX_WIDTH - rosterRowWidth(name_width, lead) - comptime style.roster_row.gap.?;
}

/// Focuses the text input `key` with its `text_length` bytes selected, so typing replaces them; call before drawing it, once as its modal opens.
pub fn focusTextInput(context: *ui.Frame, key: ui.Key, text_length: usize) !void {
    const ui_state = context.ui();
    const id = key.hash();
    ui_state.state.focused = id;
    const edit_state = try ui_state.state.getOrCreate(.text_input, ui_state.allocator, id);
    edit_state.selection = .{ .anchor = 0, .caret = @intCast(text_length) };
}

/// style.ACCENT_PRESETS and a rainbow picker; `is_custom` rings the picker even when `color` matches a preset.
pub fn accentChoices(context: *ui.Frame, key: ui.Key, color: *ui.Color, is_custom: *bool) !void {
    const row = Rect{ .key = key, .style = &style.accent_choices };
    _ = try row.open(context);
    const chosen_preset = if (is_custom.*) null else presetIndex(color_convert.toArgb(color.*));
    for (style.ACCENT_PRESETS, 0..) |accent, index| {
        const is_chosen = if (chosen_preset) |preset| preset == index else false;
        const preset_key = key.indexed(ACCENT_PRESET_INDEX + index);
        const ring = Rect{ .key = preset_key, .style = if (is_chosen) &style.accent_ring_chosen else &style.accent_ring };
        _ = try ring.open(context);
        const swatch_style = try context.arena().create(ui.Style);
        swatch_style.* = style.accent_preset.with(.{ .background = color_convert.solid(accent) });
        const is_clicked = (try context.interact(Button{ .key = preset_key.indexed(1), .style = swatch_style })).clicked;
        try describeColor(context, preset_key.indexed(1), lang.text("Accent Color"), accent, is_chosen);
        if (is_clicked) {
            color.* = color_convert.fromArgb(accent);
            is_custom.* = false;
            context.requestRedraw();
        }
        try ring.close(context);
    }
    const custom_ring = Rect{ .key = key.indexed(1), .style = if (chosen_preset == null) &style.accent_ring_chosen else &style.accent_ring };
    _ = try custom_ring.open(context);
    const tip = Tooltip{ .key = key.indexed(2), .content = lang.text("Any other color") };
    _ = try tip.open(context);
    const picker_key = key.indexed(3);
    _ = try context.interact(ColorPicker{
        .key = picker_key,
        .value = color,
        .style = &style.accent_custom,
        .parts = .{ .swatch = &style.accent_custom_fill, .popup = &style.color_popup },
        .show_hex = false,
        .show_alpha = false,
        .show_rainbow = true,
    });
    try describeColor(context, picker_key, lang.text("Any other color"), color_convert.toArgb(color.*), chosen_preset == null);
    try tip.close(context);
    try custom_ring.close(context);
    try row.close(context);
    // Opening the picker chooses it, though its colour may still be a preset's.
    const picker = context.ui().state.get(.color_picker, picker_key.hash()) orelse return;
    if (picker.open and !is_custom.*) {
        is_custom.* = true;
        context.requestRedraw();
    }
}

pub fn isPresetAccent(argb: u32) bool {
    return presetIndex(argb) != null;
}

/// A run of a card's rows that dims, and takes no clicks or keyboard focus, while `is_enabled` is false.
pub fn openGroup(context: *ui.Frame, key: ui.Key, is_enabled: bool) !Group {
    return openAnyGroup(context, key, &style.group, is_enabled);
}

/// Like openGroup, for controls side by side inside one row.
pub fn openInlineGroup(context: *ui.Frame, key: ui.Key, is_enabled: bool) !Group {
    return openAnyGroup(context, key, &style.group_inline, is_enabled);
}

/// openInlineGroup taking the room the rest of its row leaves.
pub fn openFillingInlineGroup(context: *ui.Frame, key: ui.Key, is_enabled: bool) !Group {
    return openAnyGroup(context, key, &style.group_inline_fill, is_enabled);
}

/// A button whose label starts with a drawn glyph, for symbols Geist lacks; iconButton is for a glyph alone.
pub fn glyphButton(context: *ui.Frame, key: ui.Key, glyph: glyphs.Glyph, label: []const u8, button_style: *const ui.Style, is_disabled: bool) !bool {
    const shown = lang.text(label);
    return tintedGlyphButton(context, key, glyph, shown, shown, button_style, is_disabled, if (is_disabled) style.MUTED else style.TEXT);
}

/// How wide glyphButton draws in style.add_button; `label` is in English.
pub fn glyphButtonWidth(context: *ui.Frame, label: []const u8) !f32 {
    const padding = comptime style.add_button.padding.?;
    return padding.left() + glyphs.TAB_SIZE + style.add_button.gap.? + try textWidth(context, lang.text(label), &style.button_text) + padding.right();
}

/// A drawn glyph alone; `name`, already translated, says what it does to a screen reader.
pub fn iconButton(context: *ui.Frame, key: ui.Key, glyph: glyphs.Glyph, name: []const u8, button_style: *const ui.Style) !bool {
    return tintedGlyphButton(context, key, glyph, name, "", button_style, false, style.TEXT);
}

/// iconButton with a tooltip, for one whose glyph doesn't say enough by itself; `name` is in English.
pub fn namedIconButton(context: *ui.Frame, key: ui.Key, glyph: glyphs.Glyph, name: []const u8, button_style: *const ui.Style) !bool {
    const shown = lang.text(name);
    const tip = Tooltip{ .key = key, .content = shown };
    _ = try tip.open(context);
    const is_clicked = try iconButton(context, partKey(key, .wrapped), glyph, shown, button_style);
    try tip.close(context);
    return is_clicked;
}

/// iconButton drawn borderless and muted until `is_lit`, e.g. while its row is hovered, so a column of them doesn't crowd what's beside them.
pub fn quietIconButton(context: *ui.Frame, key: ui.Key, glyph: glyphs.Glyph, name: []const u8, is_lit: bool) !bool {
    return tintedGlyphButton(context, key, glyph, name, "", if (is_lit) &style.icon_button else &style.icon_button_quiet, false, if (is_lit) style.TEXT else style.MUTED);
}

/// A × that clears or removes something, red under the pointer; `name`, already translated, says what to a screen reader.
pub fn crossButton(context: *ui.Frame, key: ui.Key, name: []const u8) !bool {
    const color = if (context.ui().isHoveredWithin(key.hash())) style.DESTRUCTIVE else style.MUTED;
    return tintedGlyphButton(context, key, .window_close, name, "", &style.icon_button_danger, false, color);
}

/// Accent text with a hand cursor on hover; true when clicked.
pub fn link(context: *ui.Frame, key: ui.Key, label: []const u8) !bool {
    const response = try context.interact(Button{ .key = key, .label = label, .style = &style.link });
    if (response.hovered) context.ui().requestCursor(.pointer);
    return response.clicked;
}

/// openCard's heading, over a card that isn't a section of the search; `hint`, in English like the title, may be empty.
pub fn cardHeading(context: *ui.Frame, key: ui.Key, title: []const u8, hint: []const u8) !void {
    return shownCardHeading(context, key, lang.text(title), &style.heading, hint);
}

/// knots lays out a Text without padding, border or background, so they go on a surrounding Rect.
pub fn boxedText(context: *ui.Frame, key: ui.Key, content: []const u8, box_style: *const ui.Style, text_style: *const ui.Style) !void {
    return boxedShownText(context, key, lang.text(content), box_style, text_style);
}

/// boxedText with `shown` already translated, or as a panel draws it.
pub fn boxedShownText(context: *ui.Frame, key: ui.Key, shown: []const u8, box_style: *const ui.Style, text_style: *const ui.Style) !void {
    const box = Rect{ .key = key, .style = box_style };
    _ = try box.open(context);
    try context.e(Text{ .selectable = false, .key = key.indexed(1), .content = shown, .style = text_style });
    try box.close(context);
}

/// A card's plain text in place of rows, a paragraph to each of `paragraphs`.
pub fn cardText(context: *ui.Frame, key: ui.Key, paragraphs: []const []const u8) !void {
    const box = Rect{ .key = key, .style = &style.card_text_box };
    _ = try box.open(context);
    for (paragraphs, 1..) |content, index| try context.e(Text{ .selectable = false, .key = key.indexed(index), .content = lang.text(content), .style = &style.card_text });
    try box.close(context);
}

/// A preview's text at `size` px in `color`, made in `arena`.
pub fn textStyle(arena: std.mem.Allocator, color: u32, size: f32, options: TextOptions) !*const ui.Style {
    const text_style = try arena.create(ui.Style);
    text_style.* = .{
        .foreground = color_convert.solid(color),
        .font = if (options.is_bold) style.FONT_SEMIBOLD else null,
        .font_size = .{ .px = size },
    };
    if (options.is_grown) text_style.width = .grow();
    return text_style;
}

/// cardHeading with `shown_title` already translated.
fn shownCardHeading(context: *ui.Frame, key: ui.Key, shown_title: []const u8, title_style: *const ui.Style, hint: []const u8) !void {
    const line = Rect{ .key = key, .style = &style.section_title_row };
    _ = try line.open(context);
    try context.e(Text{ .selectable = false, .key = key.indexed(1), .content = shown_title, .style = title_style });
    if (hint.len > 0) try boxedText(context, key.indexed(2), hint, &style.card_hint_box, &style.hint);
    try line.close(context);
}

/// The scrolling page's height left from the top of `key` down, at least `least`, for a list that scrolls by itself.
fn remainingHeight(context: *ui.Frame, key: ui.Key, least: f32) !f32 {
    return @max(least, @floor(try heightBelow(context, TAB_CONTENT_KEY, key) - style.PAGE_BOTTOM_MARGIN));
}

/// From the top of `key` to the bottom of openScrollPane's `pane`, as last frame laid them out.
fn heightBelow(context: *ui.Frame, pane: ui.Key, key: ui.Key) !f32 {
    const ui_state = context.ui();
    const pane_height = measuredBox(ui_state, pane).h();
    if (ui_state.state.get(.measured, key.hash()) == null or pane_height == 0) context.requestRedraw();
    _ = try ui_state.state.getOrCreate(.measured, ui_state.allocator, key.hash());
    // From the scrolled content's top, so scrolling the pane doesn't change it.
    const top = measuredBox(ui_state, key).y() - measuredBox(ui_state, pane.indexed(1)).y();
    return pane_height - top;
}

/// The least a fillingSegmented option takes, bold as it is while selected so picking it doesn't move the others.
fn fillingSegmentWidth(context: *ui.Frame, shown: []const u8) !f32 {
    const padding = comptime style.segment_filling.padding.?;
    return @ceil(padding.left() + try textWidth(context, shown, &style.segment_label_selected) + padding.right());
}

/// Shares the control's width equally, bar an option too long for its share.
fn fillingSegmentStyle(context: *ui.Frame, shown: []const u8, is_selected: bool) !*const ui.Style {
    const fitted = try context.arena().create(ui.Style);
    const base = if (is_selected) &style.segment_filling_selected else &style.segment_filling;
    fitted.* = base.with(.{ .width = .{ .kind = .grow, .min = try fillingSegmentWidth(context, shown) } });
    return fitted;
}

/// Beside the heading of the section opened by `name` when every profile shares its settings.
fn scopeTag(context: *ui.Frame, comptime name: []const u8, scope: SectionScope) !void {
    switch (scope) {
        .profile => {},
        .all_profiles => {
            const tag = Rect{ .key = .str("knots.scope:" ++ name), .style = &style.outline_tag };
            _ = try tag.open(context);
            try context.e(Text{ .selectable = false, .key = .str("knots.scope_text:" ++ name), .content = lang.text("All Profiles"), .style = &style.hint_plain });
            try tag.close(context);
        },
    }
}

/// `name` and `label` are already translated; an empty `label` leaves the glyph alone.
fn tintedGlyphButton(context: *ui.Frame, key: ui.Key, glyph: glyphs.Glyph, name: []const u8, label: []const u8, button_style: *const ui.Style, is_disabled: bool, color: ui.Color) !bool {
    const button = Button{ .key = key, .disabled = is_disabled, .style = if (is_disabled) try disabledLook(context, button_style) else button_style };
    const response = try button.openResponse(context);
    try context.ui().setAccessibilityName(response.id, name);
    const glyph_key = partKey(key, .glyph);
    try context.e(Canvas{
        .key = glyph_key,
        .commands = try glyphs.commands(context.arena(), glyph, glyphs.TAB_SIZE, color.value),
        .style = &style.tab_glyph,
    });
    if (label.len > 0) try context.e(Text{ .selectable = false, .key = partKey(key, .label), .content = label, .style = if (is_disabled) &style.muted_text else &style.button_text });
    try button.close(context);
    return response.clicked and !is_disabled;
}

/// A comma reads as a pause in every language, where a phrase built from the two would need its own grammar.
fn joinedName(context: *ui.Frame, name: []const u8, detail: []const u8) ![]const u8 {
    return context.arena().print("{s}, {s}", .{ name, detail });
}

/// The narrowest `text` can be over two lines, breaking between words; its own width when it's one word.
fn twoLineWidth(context: *ui.Frame, text: []const u8, text_style: *const ui.Style) !f32 {
    var narrowest = try textWidth(context, text, text_style);
    var start: usize = 0;
    while (std.mem.findScalarPos(u8, text, start, ' ')) |space| : (start = space + 1) {
        const first = try textWidth(context, text[0..space], text_style);
        const second = try textWidth(context, text[space + 1 ..], text_style);
        narrowest = @min(narrowest, @max(first, second));
    }
    return narrowest;
}

/// How wide a master list must be to show a name `name_width` wide after `lead`, with only the row's delete button after it.
fn rosterRowWidth(name_width: f32, lead: f32) f32 {
    const card_padding = comptime style.roster.padding.?;
    const row_padding = comptime style.roster_row.padding.?;
    const row_gap = comptime style.roster_row.gap.?;
    const width = card_padding.left() + card_padding.right() + style.ROW_SCROLLBAR_GUTTER + row_padding.left() + row_padding.right() + name_width + row_gap + style.ROW_DELETE_SIZE;
    return if (lead > 0) width + lead + row_gap else width;
}

/// Which of style.ACCENT_PRESETS `argb` is, alpha aside since the window draws the accent opaque.
fn presetIndex(argb: u32) ?usize {
    for (style.ACCENT_PRESETS, 0..) |accent, index| {
        if (accent & 0x00FFFFFF == argb & 0x00FFFFFF) return index;
    }
    return null;
}

/// A swatch named `name` with its colour's hex as the value; `is_chosen` makes it one of a set of radio buttons.
fn describeColor(context: *ui.Frame, key: ui.Key, name: []const u8, argb: u32, is_chosen: ?bool) !void {
    var hex_buffer: [7]u8 = undefined;
    const hex = std.mem.print(&hex_buffer, "#{X:0>6}", .{argb & 0x00FFFFFF}) catch unreachable;
    try context.ui().setAccessibility(key.hash(), .{
        .role = if (is_chosen == null) .button else .radio,
        .name = name,
        .state = .{ .checked = is_chosen, .value_text = hex },
    });
}

/// The theme's base size while `text_style` sets none, as knots' own style resolution does.
fn fontSize(ui_state: *const ui.UI, text_style: *const ui.Style) f32 {
    return if (text_style.font_size) |size| size.resolve(&ui_state.theme) else ui_state.theme.font_size[1];
}

fn selectStyle(context: *ui.Frame, labels: []const []const u8, min_width: f32, max_width: f32) !*const ui.Style {
    const ui_state = context.ui();
    const font_size = (style.select.font_size orelse .sm).resolve(&ui_state.theme);
    var widest: f32 = 0;
    for (labels) |label| widest = @max(widest, try textWidth(context, label, &style.select));
    const padding = comptime style.select.padding.?;
    // SelectInput's own arrow sizing.
    const arrow = @max(10, font_size * 0.55);
    const border = 2;
    const width = padding.left() + widest + SELECT_ARROW_GAP + arrow + padding.right() + border;
    const fitted = try context.arena().create(ui.Style);
    fitted.* = style.select.with(.{ .width = .fixed(std.math.clamp(@ceil(width), min_width, max_width)), .overflow = .hidden });
    return fitted;
}

/// Keeps `button_style`'s width and alignment, so a disabled full-width button doesn't shrink.
fn disabledLook(context: *ui.Frame, button_style: *const ui.Style) !*const ui.Style {
    const look = try context.arena().create(ui.Style);
    look.* = style.disabled_button.with(.{ .width = button_style.width, .justify = button_style.justify, .gap = button_style.gap });
    return look;
}

/// Each row's measured middle in window pixels, null for one not measured yet; lives as long as the frame.
fn rowMiddles(context: *ui.Frame, base: ui.Key, count: usize) ![]const ?f32 {
    const middles = try context.arena().alloc(?f32, count);
    const ui_state = context.ui();
    for (middles, 0..) |*middle, index| {
        const measured = ui_state.state.get(.measured, base.indexed(index).hash()) orelse {
            middle.* = null;
            continue;
        };
        middle.* = measured.box.y() + measured.box.h() / 2;
    }
    return middles;
}

/// Goes by last frame's box, since knots only hovers the innermost element.
fn hoverOf(context: *ui.Frame, key: ui.Key) !RowHover {
    const ui_state = context.ui();
    _ = try ui_state.state.getOrCreate(.measured, ui_state.allocator, key.hash());
    // Rows in a disabled group are inert, so they don't light up or take label clicks.
    const is_live = ui_state.inert_depth == 0 and ui_state.acceptsInput(key.hash());
    const mouse = ui_state.input.mouse_pos;
    return .{ .is_live = is_live, .is_lit = is_live and measuredBox(ui_state, key).contains(.{ @floatCast(mouse[0]), @floatCast(mouse[1]) }) };
}

fn openAnyGroup(context: *ui.Frame, key: ui.Key, group_style: *const ui.Style, is_enabled: bool) !Group {
    const ui_state = context.ui();
    _ = try ui_state.state.getOrCreate(.measured, ui_state.allocator, key.hash());
    const rect = Rect{ .key = key, .style = group_style };
    _ = try rect.open(context);
    if (!is_enabled) ui_state.inert_depth += 1;
    return .{ .key = key, .rect = rect, .is_enabled = is_enabled };
}

/// The label column's fixed width if it has one, else the width of `shown` on one line.
fn labelWidth(context: *ui.Frame, shown: []const u8, label_style: *const ui.Style) !f32 {
    if (label_style.width) |width| {
        if (width.kind == .fixed) return width.value;
    }
    return textWidth(context, shown, label_style);
}
