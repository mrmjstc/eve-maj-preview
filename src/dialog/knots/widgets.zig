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

/// Most row tooltips a frame holds; past this a row's hint is dropped.
const MAX_ROW_HINTS = 128;
/// A row's tooltip around its label is keyed as the row's own key indexed by this.
const ROW_TOOLTIP_INDEX = 12;
/// Kept between a menu and the window's edges.
const POPOVER_MARGIN: f32 = 8;
/// Between a menu and the button it opens from.
const MENU_GAP: f32 = 4;
/// accentChoices keys each preset as its own key indexed past this, clear of its other parts.
const ACCENT_PRESET_INDEX = 10;
/// Movement under this is a click, not a drag; matches knots' own click slop (press_drag_threshold_sq).
pub const DRAG_THRESHOLD = 8;
/// The label of crossButton, and of a hotkey combo's own remove badge.
pub const CROSS = "\u{00D7}";
const ADD_OPEN_CLIENTS = "Add Open Clients";
/// How long a confirm button waits for its second click.
const CONFIRM_TIMEOUT_MS = 2000;
/// A row's divider wrapper is keyed as the row's own key indexed by this.
const ROW_DIVIDER_INDEX = 10;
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
/// The least a hint under a card row's label wraps to, before the row's controls drop under it.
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
pub const Part = enum { glyph, label, detail, badge, heading, dot, column, knob, spacer, swatch, chevron, outline, trend_mark, keycap, wrapped, line, grip };

/// Where a link leads.
pub const Place = struct {
    page: tab.Page,
    /// A sectionKey to scroll to; null, or a section that isn't shown, stays at the page's top.
    section: ?ui.Key = null,
};

/// What cardNote's link reads, in English, and where it leads.
pub const NoteLink = struct {
    label: []const u8,
    place: Place,

    /// Named after `page`'s tab.
    pub fn toPage(page: tab.Page) NoteLink {
        return .{ .label = page.tab().label(), .place = .{ .page = page } };
    }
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
};

/// At the right of a card's heading, for what's done to the whole card, e.g. filling its list.
pub const HeadingButton = struct {
    /// English.
    label: []const u8,
    glyph: ?glyphs.Glyph = null,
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
};

const BindingRow = struct {
    /// Last frame's width inside the row's insets.
    room: f32,
    /// Borrows from the frame; null once the controls have wrapped under it.
    label: ?[]const u8,
    label_style: *const ui.Style,
};

/// Hints by the hash of the row they explain; searched linearly, since a tab has only a few dozen.
const RowHints = struct {
    rows: [MAX_ROW_HINTS]u64 = undefined,
    /// English, translated when drawn; borrows the caller's string literal.
    contents: [MAX_ROW_HINTS][]const u8 = undefined,
    count: usize = 0,

    /// False once full.
    fn append(self: *RowHints, row: u64, content: []const u8) bool {
        if (self.count == MAX_ROW_HINTS) return false;
        self.rows[self.count] = row;
        self.contents[self.count] = content;
        self.count += 1;
        return true;
    }

    fn find(self: *const RowHints, row: u64) ?[]const u8 {
        const index = std.mem.findScalar(u64, self.rows[0..self.count], row) orelse return null;
        return self.contents[index];
    }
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
            // Not a button, so hovering still reaches the labels' tooltips under it.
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
    /// Holds the divider above the row, so the row's highlight doesn't take in the gap.
    divider: ?Rect,
    /// The row's own space, e.g. its label, was clicked rather than a control in it.
    is_clicked: bool,
    /// openWrappingBinding's box around the controls, measured to choose their line.
    controls: ?Rect = null,
    /// openField's hint, already translated, drawn under the controls.
    hint_below: []const u8 = "",

    pub fn close(self: Row, context: *ui.Frame) !void {
        const open = &self.widgets.open;
        open.row_depth -|= 1;
        open.was_row_lit = open.is_row_lit;
        open.is_row_lit = false;
        open.is_row_click_pending = false;
        open.binding_row = null;
        open.row_label = null;
        open.row_part = null;
        if (self.controls) |controls| try controls.close(context);
        if (self.hint_below.len > 0) try context.e(Text{ .selectable = false, .key = partKey(self.rect.key, .detail), .content = self.hint_below, .style = &style.row_hint });
        try self.rect.close(context);
        if (self.divider) |divider| try divider.close(context);
    }
};

pub const LinkedSwitch = struct { is_flipped: bool, is_action_clicked: bool };

/// What a switch row shows before its switch, its text already translated.
const SwitchAction = union(enum) { none, link: []const u8, button: struct { label: []const u8, is_enabled: bool } };

/// What openSection returns; the caller closes it.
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
        self.widgets.open.is_in_card = false;
        self.widgets.open.last_labelled_row = null;
        try self.card.close(context);
        try self.block.close(context);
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
        // The right column keeps its width.
        if (self.is_left_hidden) try context.e(Rect{ .key = self.row.key.indexed(3), .style = &style.page_column });
        try self.row.close(context);
    }
};

/// What openSubsection returns; closing it leaves the section it's in open.
pub const Subsection = struct {
    /// Borrows the Widgets that opened it.
    widgets: *Widgets,
    block: Rect,
    card: Rect,

    pub fn close(self: Subsection, context: *ui.Frame) !void {
        self.widgets.open.last_labelled_row = null;
        try self.card.close(context);
        try self.block.close(context);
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

/// What openEmptyState returns; closing it ends its button row and itself.
pub const EmptyState = struct {
    state: Rect,
    actions: Rect,

    pub fn close(self: EmptyState, context: *ui.Frame) !void {
        try self.actions.close(context);
        try self.state.close(context);
    }
};

/// What openFieldGroup returns; closing it puts back the row settings it replaced.
pub const FieldGroup = struct {
    /// Borrows the Widgets that opened it.
    widgets: *Widgets,
    row: Rect,
    column: Rect,
    was_aligned: bool,
    was_in_field_group: bool,

    pub fn close(self: FieldGroup, context: *ui.Frame) !void {
        self.widgets.modes.is_aligned = self.was_aligned;
        self.widgets.modes.is_in_field_group = self.was_in_field_group;
        try self.column.close(context);
        try self.row.close(context);
    }
};

/// What openBench returns, with the list's side open.
pub const Bench = struct {
    /// Borrows the Widgets that opened it.
    widgets: *Widgets,
    row: Rect,
    detail: ?ScrollPane = null,

    /// Once the list is drawn: the selected item's details, which scroll apart from it.
    pub fn openDetail(self: *Bench, context: *ui.Frame) !void {
        self.detail = try self.widgets.openScrollPane(context, self.row.key.indexed(1), style.list_bench_detail);
    }

    pub fn close(self: Bench, context: *ui.Frame) !void {
        if (self.detail) |detail| try detail.close(context);
        try self.row.close(context);
    }
};

/// What openInspector returns, with the head open for the part's switch.
pub const Inspector = struct {
    /// Borrows the Widgets that opened it.
    widgets: *Widgets,
    card: Rect,
    head: Rect,
    rows: ?ScrollPane = null,

    /// Ends the head and starts the part's rows, which scroll under it.
    pub fn openRows(self: *Inspector, context: *ui.Frame) !void {
        try self.head.close(context);
        self.rows = try self.widgets.openScrollPane(context, inspectorRowsKey(self.card.key), style.inspector_scroll);
        self.widgets.startSection(self.card.key.hash());
        self.widgets.open.is_in_card = true;
        self.widgets.open.is_in_inspector = true;
    }

    pub fn close(self: Inspector, context: *ui.Frame) !void {
        const open = &self.widgets.open;
        open.section = null;
        open.is_in_card = false;
        open.is_in_inspector = false;
        open.last_labelled_row = null;
        if (self.rows) |rows| try rows.close(context);
        try self.card.close(context);
    }
};

/// What openRoster returns: the caller draws its rows, then close draws the footer.
pub const Roster = struct {
    /// Borrows the Widgets that opened it.
    widgets: *Widgets,
    key: ui.Key,
    card: Rect,
    /// Null once openShared has closed them.
    rows: ?ScrollPane,

    /// The column holding the rows inside their scroll pane, for ReorderList.liftedStyle.
    pub fn rowsKey(self: Roster) ui.Key {
        return self.paneKey().indexed(1);
    }

    /// Under the rows, settings every one of them shares, as card rows after `label`, which is English; the caller closes it before the list.
    pub fn openShared(self: *Roster, context: *ui.Frame, label: []const u8) !RosterShared {
        if (self.rows) |rows| try rows.close(context);
        self.rows = null;
        const block = Rect{ .key = self.key.indexed(7), .style = &style.roster_shared };
        _ = try block.open(context);
        const shown = lang.text(label);
        self.widgets.search.captureText(shown);
        try boxedText(context, block.key.indexed(1), label, &style.roster_shared_label, &style.row_hint);
        self.widgets.open.is_in_card = true;
        return .{ .widgets = self.widgets, .block = block };
    }

    /// Closes the rows, then draws the footer every list shares; returns which of its buttons was clicked.
    pub fn close(self: Roster, context: *ui.Frame, footer: RosterFooter) !RosterAction {
        if (self.rows) |rows| try rows.close(context);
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

pub const RosterShared = struct {
    /// Borrows the Widgets that opened it.
    widgets: *Widgets,
    block: Rect,

    pub fn close(self: RosterShared, context: *ui.Frame) !void {
        self.widgets.open.is_in_card = false;
        try self.block.close(context);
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

/// What useDetailRows replaced.
pub const RowSettings = struct { is_aligned: bool, label_style: *const ui.Style };

pub const TextOptions = struct {
    is_grown: bool = false,
    /// False fades the text rather than hiding it, so a preview's text that's turned off can still be clicked to turn it back on.
    is_shown: bool = true,
    is_bold: bool = false,
    /// Overrides is_shown's, e.g. for a preview part's text, which the part's own opacity doesn't reach.
    opacity: ?f32 = null,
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

/// A slider's ends, and the step it moves by.
pub const SliderRange = struct { min: f32, max: f32, step: f32 = 1 };

/// A finished drag: the item at `from_index` now goes before the one that was at `before_index`.
pub const Move = struct { from_index: usize, before_index: usize };

/// A settings row is inset for its hover highlight; a modal's or a field sits flush with what's around it.
const RowLook = enum { settings, flush };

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

/// How the rows drawn next look, set by the use*Rows calls and openFieldGroup, each of which the caller puts back.
const Modes = struct {
    /// Set by useAlignedRows: rows put their label left and their control at the right edge.
    is_aligned: bool = false,
    /// Set by useDetailRows: the label column of unaligned rows.
    label_style: *const ui.Style = &style.label,
    /// Set by openFieldGroup: its rows go undivided, with softer labels.
    is_in_field_group: bool = false,
    /// Set by useUndividedRows: rows that belong with the one above go without a divider.
    is_undivided: bool = false,
    /// Set by useRowGroup: what rows put before their label in their controls' names; borrowed for the frame.
    row_group: ?[]const u8 = null,
};

/// What the frame being drawn has open.
const Open = struct {
    /// Set by openFillingTab, whose content leaves its right margin to each section and notice.
    is_in_filling_tab: bool = false,
    section: ?u64 = null,
    /// The open section is one of openCard's, whose rows touch and show their hints under their labels.
    is_in_card: bool = false,
    /// The open section is one of openInspector's, whose narrower rows take shorter sliders.
    is_in_inspector: bool = false,
    /// Aligned rows drawn so far in the open section; every one after the first gets a divider above it.
    section_row_count: usize = 0,
    /// The row just drawn, if it has a label, for a hintText after it to explain; else null.
    last_labelled_row: ?ui.Key = null,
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
    /// The settings row's shown label, after any row_group, which nameControl gives its controls; borrowed for the frame, null outside a labelled row.
    row_label: ?[]const u8 = null,
    /// Set by useRowPart: which of the row's controls are being drawn; borrowed for the frame.
    row_part: ?[]const u8 = null,
    /// Set by describeRow for the card row opened next; already translated and borrowed for the frame, empty for none.
    row_hint: []const u8 = "",
    /// Set by markRow for the card row opened next.
    row_glyph: ?glyphs.Glyph = null,
    /// Set by usePageWidth, for openColumns.
    page_width: f32 = 0,
};

/// Measured by one frame for the next, which beginFrame hands over.
const Carried = struct {
    /// This frame's row hints, registered after their rows are drawn.
    row_hints: RowHints = .{},
    /// Last frame's row hints, which this frame's rows show as tooltips on their labels.
    row_hints_before: RowHints = .{},
    /// Fits last frame's longest label word, so a long translated word doesn't break.
    detail_column: f32 = style.DETAIL_LABEL_WIDTH,
    /// What this frame's labels need, taking over at the next beginFrame.
    detail_column_next: f32 = style.DETAIL_LABEL_WIDTH,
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
    /// Reset as each frame begins, so a frame that failed partway can't leave a mode set.
    modes: Modes = .{},
    /// Reset as each frame begins, like modes.
    open: Open = .{},
    carried: Carried = .{},
    pending: Pending = .{},
    /// Logged once per opening of the window, since a frame draws many times a second.
    has_reported_misuse: bool = false,
    /// Borrows the window's; widgets add their text to its index.
    search: *search_mod.Search,

    pub fn beginFrame(self: *Widgets) void {
        self.modes = .{};
        self.open = .{};
        // Copied first: the literal is built in self.carried itself, so its defaults could land before these reads.
        const previous = self.carried;
        self.carried = .{
            .row_hints_before = previous.row_hints,
            .detail_column = previous.detail_column_next,
            .roster_width = previous.roster_width_next,
        };
    }

    /// How wide the open tab is inside its margins; call before drawing it.
    pub fn usePageWidth(self: *Widgets, width: f32) void {
        self.open.page_width = width;
    }

    pub fn pageWidth(self: *const Widgets) f32 {
        return self.open.page_width;
    }

    /// After the frame has drawn: logs a mode a caller didn't put back, or a section or row it didn't close.
    pub fn endFrame(self: *Widgets) void {
        if (!std.meta.eql(self.modes, Modes{})) self.reportMisuse("a row mode wasn't put back");
        if (self.open.section != null) self.reportMisuse("a section wasn't closed");
        if (self.open.row_depth > 0) self.reportMisuse("a settings row wasn't closed");
        if (self.open.row_hint.len > 0 or self.open.row_glyph != null) self.reportMisuse("a row was described but not drawn");
    }

    /// The content of a tab that fills it itself; the caller closes it.
    pub fn openFillingTab(self: *Widgets, context: *ui.Frame, key: ui.Key) !Rect {
        self.open.is_in_filling_tab = true;
        const fill = Rect{ .key = key, .style = &style.content_fill };
        _ = try fill.open(context);
        return fill;
    }

    /// Two columns of cards, the left one open, or one under the other where a column would be too narrow; the caller closes it.
    pub fn openColumns(self: *Widgets, context: *ui.Frame, key: ui.Key) !Columns {
        const column_width = (self.open.page_width - style.COLUMN_GAP) / 2;
        const left_key = key.indexed(1);
        const is_left_hidden = !self.search.columnHasMatches(left_key.hash());
        const columns: Columns = .{
            .widgets = self,
            .row = .{ .key = key, .style = if (column_width < style.MIN_COLUMN_WIDTH) &style.page_columns_stacked else &style.page_columns },
            .column = .{ .key = left_key, .style = if (is_left_hidden) &style.page_column_hidden else &style.page_column },
            .is_left_hidden = is_left_hidden,
        };
        self.search.captureColumn(left_key.hash());
        _ = try columns.row.open(context);
        _ = try columns.column.open(context);
        return columns;
    }

    /// A card whose rows each say what they do under their label, through describeRow; the caller closes it.
    pub fn openCard(self: *Widgets, context: *ui.Frame, comptime title: []const u8, options: CardOptions) !Section {
        return self.openNamedCard(context, title, title, options);
    }

    /// openCard for a title another card shares, on any tab since the search draws them all in one frame, keyed by `name`.
    pub fn openNamedCard(self: *Widgets, context: *ui.Frame, comptime name: []const u8, comptime title: []const u8, options: CardOptions) !Section {
        const key = sectionKey(name);
        const shown_title = lang.text(title);
        const is_hidden = try self.captureSection(context, key, shown_title, options.hint);
        const block = Rect{ .key = key, .style = if (is_hidden) &style.section_hidden else &style.section_block };
        _ = try block.open(context);

        const line = Rect{ .key = .str("knots.title_row:" ++ name), .style = &style.section_title_row };
        _ = try line.open(context);
        try context.e(Text{ .selectable = false, .key = .str("knots.title:" ++ name), .content = shown_title, .style = try self.headingStyle(context, key.hash()) });
        try scopeTag(context, name, options.scope);
        if (options.hint.len > 0) {
            try boxedText(context, .str("knots.hint:" ++ name), options.hint, &style.card_hint_box, &style.hint);
        } else {
            try context.e(Rect{ .key = .str("knots.title_spacer:" ++ name), .style = &style.spacer });
        }
        const picked = if (options.picker) |picker| try self.headingPicker(context, name, picker, &style.card_picker_holder) else null;
        const is_button_clicked = if (options.button) |button| try self.headingButton(context, name, button) else false;
        if (options.link) |place| {
            const label = try context.arena().print("{s} \u{203A}", .{lang.text(place.page.tab().label())});
            if (try link(context, .str("knots.title_link:" ++ name), label)) self.requestPlace(context, place);
        }
        try line.close(context);

        const card = Rect{ .key = .str("knots.card:" ++ name), .style = &style.card };
        _ = try card.open(context);
        self.startSection(key.hash());
        self.open.is_in_card = true;
        return .{ .widgets = self, .block = block, .card = card, .picked = picked, .is_button_clicked = is_button_clicked };
    }

    /// A preview part's settings in their own card, `width` wide, as one section of the search; `title` and `description` are English.
    pub fn openInspector(self: *Widgets, context: *ui.Frame, key: ui.Key, title: []const u8, description: []const u8, width: f32) !Inspector {
        const shown_title = lang.text(title);
        _ = try self.captureSection(context, key, shown_title, description);
        const card = Rect{ .key = key, .style = try withWidth(context, &style.inspector, width) };
        _ = try card.open(context);
        const head = Rect{ .key = key.indexed(1), .style = &style.inspector_head };
        _ = try head.open(context);
        const text = Rect{ .key = key.indexed(2), .style = &style.inspector_head_text };
        _ = try text.open(context);
        try context.e(Text{ .selectable = false, .key = key.indexed(3), .content = shown_title, .style = try self.headingStyle(context, key.hash()) });
        try context.e(Text{ .selectable = false, .key = key.indexed(4), .content = lang.text(description), .style = &style.hint });
        try text.close(context);
        return .{ .widgets = self, .card = card, .head = head };
    }

    /// Under a card's rows, in English: what none of their hints has room for, then a link to where that's set.
    pub fn cardNote(self: *Widgets, context: *ui.Frame, key: ui.Key, content: []const u8, target: ?NoteLink) !void {
        const shown = lang.text(content);
        self.search.captureText(shown);
        const box = Rect{ .key = key, .style = &style.card_note };
        _ = try box.open(context);
        try context.e(Text{ .selectable = false, .key = key.indexed(1), .content = shown, .style = &style.hint });
        if (target) |to| {
            const label = try context.arena().print("{s} \u{203A}", .{lang.text(to.label)});
            if (try link(context, key.indexed(2), label)) self.requestPlace(context, to.place);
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
        self.search.captureText(shown);
    }

    /// Puts `glyph` before the label of the card row opened next.
    pub fn markRow(self: *Widgets, glyph: glyphs.Glyph) void {
        self.open.row_glyph = glyph;
    }

    /// A card under its heading and intro hint; the caller closes it.
    pub fn openSection(self: *Widgets, context: *ui.Frame, comptime title: []const u8, comptime hint: []const u8, section_style: *const ui.Style) !Section {
        return self.openScopedSection(context, title, title, hint, section_style, .profile, null);
    }

    /// openSection for a title another section shares, keyed by `name`.
    pub fn openNamedSection(self: *Widgets, context: *ui.Frame, comptime name: []const u8, comptime title: []const u8, comptime hint: []const u8, section_style: *const ui.Style) !Section {
        return self.openScopedSection(context, name, title, hint, section_style, .profile, null);
    }

    /// openSection for settings of `scope`, with `picker` beside its heading when it has one.
    pub fn openPickerSection(self: *Widgets, context: *ui.Frame, comptime title: []const u8, comptime hint: []const u8, section_style: *const ui.Style, scope: SectionScope, picker: ?HeadingPicker) !Section {
        return self.openScopedSection(context, title, title, hint, section_style, scope, picker);
    }

    /// A label-then-controls row; the caller adds the controls and closes it.
    pub fn openBinding(self: *Widgets, context: *ui.Frame, key: ui.Key, label: []const u8) !Row {
        const row = try self.openSettingsRow(context, key, if (self.modes.is_aligned) &style.aligned_row else &style.binding_row, .settings);
        const shown = lang.text(label);
        self.search.captureText(shown);
        const label_style = try self.rowLabelStyle(context, shown);
        const room = measuredBox(context.ui(), key).w() - 2 * style.ROW_INSET;
        self.open.binding_row = if (room > 0) .{ .room = room, .label = shown, .label_style = label_style } else null;
        try self.rowLabel(context, key, key.indexed(1), shown, label_style);
        return row;
    }

    /// openBinding whose controls drop under the label when they don't fit beside it; aligned rows only, elsewhere it's openBinding.
    pub fn openWrappingBinding(self: *Widgets, context: *ui.Frame, key: ui.Key, label: []const u8) !Row {
        if (!self.modes.is_aligned) return self.openBinding(context, key, label);
        const ui_state = context.ui();
        const controls_key = key.indexed(ROW_CONTROLS_INDEX);
        // Unmeasured, the controls stay beside the label for a frame, then move if they don't fit.
        if (ui_state.state.get(.measured, controls_key.hash()) == null) context.requestRedraw();
        _ = try ui_state.state.getOrCreate(.measured, ui_state.allocator, controls_key.hash());
        const shown = lang.text(label);
        const label_style = try self.alignedLabelStyle(context, shown);
        // The controls fit their content on either line, so last frame's width can't flip the choice back.
        const controls_width = measuredBox(ui_state, controls_key).w();
        const room = measuredBox(ui_state, key).w() - 2 * style.ROW_INSET;
        const word_width = if (label_style.width) |width| width.min else 0;
        const label_width = if (self.open.row_hint.len > 0) @max(word_width, ROW_HINT_MIN_WIDTH) else word_width;
        const wraps = controls_width > 0 and room > 0 and label_width + style.aligned_row.gap.? + controls_width > room;
        var row = try self.openSettingsRow(context, key, if (wraps) &style.aligned_row_wrapped else &style.aligned_row, .settings);
        // Wrapped, the controls have the row to themselves.
        self.open.binding_row = if (room > 0) .{ .room = room, .label = if (wraps) null else shown, .label_style = label_style } else null;
        self.search.captureText(shown);
        try self.rowLabel(context, key, key.indexed(1), shown, label_style);
        const controls = Rect{ .key = controls_key, .style = &style.row_controls };
        _ = try controls.open(context);
        row.controls = controls;
        return row;
    }

    /// openBinding whose controls are always under the label, sharing the row's whole width, e.g. a folder's path and its Browse button.
    pub fn openStackedBinding(self: *Widgets, context: *ui.Frame, key: ui.Key, label: []const u8) !Row {
        var row = try self.openSettingsRow(context, key, &style.stacked_row, .settings);
        const shown = lang.text(label);
        self.search.captureText(shown);
        try self.rowLabel(context, key, key.indexed(1), shown, &style.label_aligned);
        const controls = Rect{ .key = key.indexed(ROW_CONTROLS_INDEX), .style = &style.stacked_controls };
        _ = try controls.open(context);
        row.controls = controls;
        return row;
    }

    /// openBinding for a slider; in a field group its label only fits its text, leaving the spare width to the slider.
    pub fn openSliderBinding(self: *Widgets, context: *ui.Frame, key: ui.Key, label: []const u8) !Row {
        if (!self.modes.is_in_field_group) return self.openBinding(context, key, label);
        const row = try self.openSettingsRow(context, key, &style.aligned_row, .settings);
        const shown = lang.text(label);
        self.search.captureText(shown);
        const fitted = try context.arena().create(ui.Style);
        fitted.* = style.label_aligned_grouped.with(.{ .width = .fixed(@ceil(try textWidth(context, shown, &style.label_aligned_grouped))) });
        try self.rowLabel(context, key, key.indexed(1), shown, fitted);
        return row;
    }

    /// A label beside a column of aligned rows without dividers, e.g. a set of switches; the caller closes it.
    pub fn openFieldGroup(self: *Widgets, context: *ui.Frame, key: ui.Key, label: []const u8) !FieldGroup {
        // Among aligned rows it's divided and labelled like a row; detail panes divide their groups and share their label column themselves.
        const is_among_rows = self.modes.is_aligned;
        if (is_among_rows and self.nextRowHasDivider()) try self.separator(context, key.indexed(3));
        self.open.last_labelled_row = null;
        const row = Rect{ .key = key, .style = &style.field_group };
        _ = try row.open(context);
        const shown = lang.text(label);
        self.search.captureText(shown);
        // The group's label sits a row's inset in, so its column is that much narrower.
        const label_width = if (is_among_rows) style.LABEL_WIDTH else blk: {
            try self.fitDetailColumn(context, shown, style.ROW_INSET);
            break :blk self.carried.detail_column;
        };
        const label_style = try withWidth(context, &style.field_group_label_text, label_width - style.ROW_INSET);
        try boxedText(context, key.indexed(1), label, &style.field_group_label, label_style);
        const column = Rect{ .key = key.indexed(2), .style = &style.field_group_column };
        _ = try column.open(context);
        const group: FieldGroup = .{ .widgets = self, .row = row, .column = column, .was_aligned = self.modes.is_aligned, .was_in_field_group = self.modes.is_in_field_group };
        self.modes.is_aligned = true;
        self.modes.is_in_field_group = true;
        return group;
    }

    /// A rule where no row divider falls, e.g. between unaligned rows or before a subheading.
    pub fn separator(self: *Widgets, context: *ui.Frame, key: ui.Key) !void {
        self.open.last_labelled_row = null;
        try context.e(Rect{ .key = key, .style = &style.separator });
    }

    /// A master-detail pane's rows: a narrow label column, controls straight after; returns what it replaced, for restoreRows.
    pub fn useDetailRows(self: *Widgets) RowSettings {
        const previous: RowSettings = .{ .is_aligned = self.modes.is_aligned, .label_style = self.modes.label_style };
        self.modes.is_aligned = false;
        self.modes.label_style = &style.detail_label;
        return previous;
    }

    pub fn restoreRows(self: *Widgets, previous: RowSettings) void {
        self.modes.is_aligned = previous.is_aligned;
        self.modes.label_style = previous.label_style;
    }

    /// Widens every master list, from the next frame, to fit `name` on one line with `lead` before it and `badge` after it, each a width or 0 for none.
    pub fn fitRosterRow(self: *Widgets, context: *ui.Frame, name: []const u8, lead: f32, badge: f32) !void {
        const gap = comptime style.roster_row.gap.?;
        const needed = try rosterRowWidth(context, name, lead);
        self.widenRosters(context, if (badge > 0) needed + gap + badge else needed);
    }

    /// A list beside the selected item's details, filling the tab; the search finds both, bar the details' cards, under `title`.
    pub fn openBench(self: *Widgets, context: *ui.Frame, comptime title: []const u8) !Bench {
        const key = sectionKey(title);
        // Shown even where the search doesn't match it, since the list picks whose cards are searched.
        _ = try self.captureSection(context, key, lang.text(title), "");
        const row = Rect{ .key = key, .style = &style.list_bench };
        _ = try row.open(context);
        self.open.page_width -= self.carried.roster_width + style.LIST_BENCH_GAP;
        return .{ .widgets = self, .row = row };
    }

    /// The row at the top of openBench's details holding the item's fields, stacked where they'd be too narrow side by side; the caller closes it.
    pub fn openHeadFields(self: *const Widgets, context: *ui.Frame, key: ui.Key) !Rect {
        const is_stacked = self.open.page_width < style.MIN_HEAD_FIELDS_WIDTH;
        const fields = Rect{ .key = key, .style = if (is_stacked) &style.bench_head_fields_stacked else &style.bench_head_fields };
        _ = try fields.open(context);
        return fields;
    }

    /// A label over its control over `hint`, e.g. a name among the fields over a list item's cards; the caller adds the control and closes it.
    pub fn openField(self: *Widgets, context: *ui.Frame, key: ui.Key, label: []const u8, hint: []const u8) !Row {
        var row = try self.openSettingsRow(context, key, &style.field, .flush);
        const shown = lang.text(label);
        self.search.captureText(shown);
        const room = measuredBox(context.ui(), key).w();
        self.open.binding_row = if (room > 0) .{ .room = room, .label = null, .label_style = &style.field_label } else null;
        try self.rowLabel(context, key, key.indexed(1), shown, &style.field_label);
        row.hint_below = lang.text(hint);
        self.search.captureText(row.hint_below);
        return row;
    }

    /// A list in its own card, whose rows scroll above its add buttons.
    pub fn openRoster(self: *Widgets, context: *ui.Frame, key: ui.Key) !Roster {
        const card = Rect{ .key = key, .style = try withWidth(context, &style.roster, self.carried.roster_width) };
        _ = try card.open(context);
        return .{ .widgets = self, .key = key, .card = card, .rows = try self.openScrollPane(context, key.indexed(1), style.roster_scroll) };
    }

    /// Centred where the list and details would be: `title`, `message`, then the caller's buttons; the caller closes it.
    pub fn openEmptyState(self: *Widgets, context: *ui.Frame, key: ui.Key, title: []const u8, message: []const u8) !EmptyState {
        return self.openCentred(context, key, &style.empty_state, title, message);
    }

    fn openCentred(self: *Widgets, context: *ui.Frame, key: ui.Key, state_style: *const ui.Style, title: []const u8, message: []const u8) !EmptyState {
        const state = Rect{ .key = key, .style = state_style };
        _ = try state.open(context);
        const shown_title = lang.text(title);
        const shown_message = lang.text(message);
        self.search.captureText(shown_title);
        self.search.captureText(shown_message);
        try context.e(Text{ .selectable = false, .key = key.indexed(1), .content = shown_title, .style = &style.heading });
        try context.e(Text{ .selectable = false, .key = key.indexed(2), .content = shown_message, .style = &style.muted_text });
        const actions = Rect{ .key = key.indexed(3), .style = &style.empty_state_actions };
        _ = try actions.open(context);
        return .{ .state = state, .actions = actions };
    }

    /// openEmptyState in place of openBench, before its list has anything in it; the caller closes it.
    pub fn openEmptyBench(self: *Widgets, context: *ui.Frame, comptime tab_title: []const u8, title: []const u8, message: []const u8) !EmptyState {
        const key = sectionKey(tab_title);
        _ = try self.captureSection(context, key, lang.text(tab_title), "");
        return self.openCentred(context, key, &style.empty_bench, title, message);
    }

    /// Adds every open EVE client, for a row with no room for its name.
    pub fn addOpenClientsButton(self: *Widgets, context: *ui.Frame, key: ui.Key, button_style: *const ui.Style) !bool {
        self.search.captureText(lang.text(ADD_OPEN_CLIENTS));
        return namedIconButton(context, key, .import, ADD_OPEN_CLIENTS, button_style);
    }

    /// A card with its own heading inside an open section, which settings search counts it under; an empty `title` shows no heading.
    pub fn openSubsection(self: *Widgets, context: *ui.Frame, key: ui.Key, title: []const u8, hint: []const u8) !Subsection {
        const block = Rect{ .key = key, .style = &style.section_block };
        _ = try block.open(context);
        if (title.len > 0) {
            const intro = Rect{ .key = key.indexed(1), .style = &style.section_intro };
            _ = try intro.open(context);
            const shown_title = lang.text(title);
            self.search.captureText(shown_title);
            try context.e(Text{ .selectable = false, .key = key.indexed(2), .content = shown_title, .style = &style.heading });
            if (hint.len > 0) {
                self.search.captureText(lang.text(hint));
                try boxedText(context, key.indexed(3), hint, &style.section_hint_box, &style.hint);
            }
            try intro.close(context);
        }
        const card = Rect{ .key = key.indexed(4), .style = &style.section };
        _ = try card.open(context);
        self.open.section_row_count = 0;
        self.open.last_labelled_row = null;
        return .{ .widgets = self, .block = block, .card = card };
    }

    /// Puts row labels left and controls at the right edge; returns the previous setting, for putting back.
    pub fn useAlignedRows(self: *Widgets, is_aligned: bool) bool {
        const previous = self.modes.is_aligned;
        self.modes.is_aligned = is_aligned;
        return previous;
    }

    pub fn isAligned(self: *const Widgets) bool {
        return self.modes.is_aligned;
    }

    /// Drops the dividers above the rows drawn next, e.g. a hotkey's own switches under it; returns the previous setting, for putting back.
    pub fn useUndividedRows(self: *Widgets, is_undivided: bool) bool {
        const previous = self.modes.is_undivided;
        self.modes.is_undivided = is_undivided;
        return previous;
    }

    /// Leaves the next row without a divider above it, e.g. at the top of a pane with no heading.
    pub fn restartRows(self: *Widgets) void {
        self.open.section_row_count = 0;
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

    /// Puts `name`, already translated, before the row labels in the names of the controls drawn next; returns the previous one, for putting back.
    pub fn useRowGroup(self: *Widgets, name: ?[]const u8) ?[]const u8 {
        const previous = self.modes.row_group;
        self.modes.row_group = name;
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

    /// The width laid over a hotkey box in these rows, like slider's track; null keeps it growing.
    pub fn hotkeyWidth(self: *const Widgets) ?*const ui.Style {
        if (self.modes.is_in_field_group) return &style.hotkey_width_grouped;
        if (self.modes.is_aligned) return &style.hotkey_width_aligned;
        return null;
    }

    /// The width the open binding row's controls have beside its label on one line, or under it once wrapped; null outside one or before it's measured.
    pub fn controlsRoom(self: *const Widgets, context: *ui.Frame) !?f32 {
        const row = self.open.binding_row orelse return null;
        const label = row.label orelse return row.room;
        return row.room - try labelWidth(context, label, row.label_style) - style.aligned_row.gap.?;
    }

    /// The caller's own cells, spaced and divided like aligned rows; the caller closes it.
    pub fn openRow(self: *Widgets, context: *ui.Frame, key: ui.Key) !Row {
        return self.openSettingsRow(context, key, &style.aligned_row, .settings);
    }

    /// openRow for a modal, flush with its text and buttons; the caller closes it.
    pub fn openModalFieldRow(self: *Widgets, context: *ui.Frame, key: ui.Key) !Row {
        return self.openSettingsRow(context, key, &style.aligned_row, .flush);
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
        try self.rowLabel(context, key, key.indexed(1), lang.text(label), &style.label_aligned);
        return row;
    }

    /// Unset inherits `fallback`, shown struck through; Reset unsets it.
    pub fn optionalColor(self: *Widgets, context: *ui.Frame, key: ui.Key, label: []const u8, current: ?u32, fallback: u32) !?ColorChange {
        const row = try self.openBinding(context, key, label);
        const change = try self.optionalColorBox(context, key, current, fallback);
        try row.close(context);
        return change;
    }

    /// Just optionalColor's picker, for a row with more in it.
    pub fn optionalColorBox(self: *const Widgets, context: *ui.Frame, key: ui.Key, current: ?u32, fallback: u32) !?ColorChange {
        const picker_key = optionalPickerKey(key);
        var change: ?ColorChange = null;
        var value = color_convert.fromArgb(current orelse fallback);
        var is_reset = false;
        if ((try context.interact(ColorPicker{
            .key = picker_key,
            .value = &value,
            .style = if (self.modes.is_aligned) &style.color_picker_swatch else &style.color_picker,
            .parts = colorParts(self.modes.is_aligned),
            .show_hex = !self.modes.is_aligned,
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
        const is_unset = current != null and try quietIconButton(context, partKey(key, .glyph), .reset, try self.rowAction(context, lang.text("Reset")), false);
        const change = try self.optionalColorBox(context, key, current, fallback);
        try cell.close(context);
        return if (is_unset) .cleared else change;
    }

    /// Call for each row, keyed `base.indexed(index)`, before drawing it: a press on it starts dragging it.
    pub fn reorderRow(self: *Widgets, context: *ui.Frame, base: ui.Key, index: usize) !void {
        try self.reorderRowByHandle(context, base, index, base.indexed(index));
    }

    /// Only a press on `handle` starts the drag, for rows whose controls take the press.
    pub fn reorderRowByHandle(self: *Widgets, context: *ui.Frame, base: ui.Key, index: usize, handle: ui.Key) !void {
        const ui_state = context.ui();
        const id = base.indexed(index).hash();
        _ = try ui_state.state.getOrCreate(.measured, ui_state.allocator, id);
        if (ui_state.leftPressed(handle.hash(), .within)) {
            const box = measuredBox(ui_state, base.indexed(index));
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

    /// A run of settings that dims, and takes no clicks or keyboard focus, while `is_enabled` is false.
    pub fn openGroup(self: *Widgets, context: *ui.Frame, key: ui.Key, is_enabled: bool) !Group {
        self.open.last_labelled_row = null;
        return openAnyGroup(context, key, if (self.open.is_in_card) &style.card_group else &style.group, is_enabled);
    }

    /// openGroup around a run of subsections, spaced like them and veiled in the background's colour between their cards.
    pub fn openSubsectionGroup(self: *Widgets, context: *ui.Frame, key: ui.Key, is_enabled: bool) !Group {
        self.open.last_labelled_row = null;
        var group = try openAnyGroup(context, key, &style.subsection_group, is_enabled);
        group.veil = &style.group_veil_background;
        return group;
    }

    /// Like openGroup, filling the rest of a filling tab's section.
    pub fn openFillGroup(self: *Widgets, context: *ui.Frame, key: ui.Key, is_enabled: bool) !Group {
        self.open.last_labelled_row = null;
        return openAnyGroup(context, key, &style.group_fill, is_enabled);
    }

    /// The first click arms it and shows `confirm_label`; a second within two seconds returns true.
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
        const button_key = partKey(key, .wrapped);
        const is_armed = self.isConfirmArmed(context, button_key);
        const shown = if (is_armed) try joinedName(context, name, lang.text("Confirm")) else name;
        const tip = Tooltip{ .key = key, .content = if (is_armed) lang.text("Click again to confirm.") else name };
        _ = try tip.open(context);
        const is_clicked = try tintedGlyphButton(context, button_key, .delete, shown, "", if (is_armed) &style.icon_button_confirm else &style.icon_button_danger, false, if (is_armed) style.WHITE else style.TEXT);
        try tip.close(context);
        return is_clicked and self.takeConfirmClick(context, button_key);
    }

    /// crossButton that asks for a second click, showing OK meanwhile; it can't be clicked while `is_enabled` is false.
    pub fn confirmCrossButton(self: *Widgets, context: *ui.Frame, key: ui.Key, name: []const u8, is_enabled: bool) !bool {
        const is_confirmed = if (is_enabled) try self.confirmButton(context, key, CROSS, "OK", &style.icon_button_danger_text, &style.icon_button_confirm) else blk: {
            _ = try context.interact(Button{ .key = key, .label = CROSS, .disabled = true, .style = &style.icon_button_disabled_text });
            break :blk false;
        };
        const is_armed = self.pending.confirm_key == key.hash();
        try context.ui().setAccessibilityName(key.hash(), if (is_armed) try joinedName(context, name, lang.text("OK")) else name);
        return is_confirmed;
    }

    /// A list item's Remove button, which asks for a second click.
    pub fn removeButton(self: *Widgets, context: *ui.Frame, key: ui.Key) !bool {
        return self.confirmButton(context, key, "Remove", "Confirm", &style.plain_button, &style.confirm_button);
    }

    /// Text in the hint style that always shows, inset to start where rows' labels do.
    pub fn paragraph(self: *Widgets, context: *ui.Frame, key: ui.Key, content: []const u8) !void {
        self.open.last_labelled_row = null;
        self.search.captureText(lang.text(content));
        try boxedText(context, key, content, &style.hint_box, &style.hint);
    }

    /// On the previous row's label, else a paragraph; `content` must outlive the frame.
    pub fn hintText(self: *Widgets, context: *ui.Frame, key: ui.Key, content: []const u8) !void {
        const row = self.open.last_labelled_row orelse return self.paragraph(context, key, content);
        self.search.captureText(lang.text(content));
        const row_id = row.hash();
        if (!self.carried.row_hints.append(row_id, content)) return;
        // Registered after its row was drawn, so the tooltip shows from the next frame.
        if (self.carried.row_hints_before.find(row_id) == null) context.requestRedraw();
    }

    /// A warning above a tab's sections, e.g. that it needs another setting turned on.
    pub fn notice(self: *Widgets, context: *ui.Frame, key: ui.Key, content: []const u8) !void {
        const inset = try self.openNoticeInset(context, key);
        try boxedText(context, key, content, &style.notice, &style.notice_text);
        if (inset) |opened| try opened.close(context);
    }

    /// notice for what's as it should be but still holds something back, without the caution colour.
    pub fn note(self: *Widgets, context: *ui.Frame, key: ui.Key, content: []const u8) !void {
        const inset = try self.openNoticeInset(context, key);
        try boxedText(context, key, content, &style.note, &style.note_text);
        if (inset) |opened| try opened.close(context);
    }

    /// notice with a button that opens `target`, which turns on what the notice says is off.
    pub fn noticeWithButton(self: *Widgets, context: *ui.Frame, key: ui.Key, content: []const u8, button_label: []const u8, target: Place) !void {
        const inset = try self.openNoticeInset(context, key);
        const box = Rect{ .key = key, .style = &style.notice_with_button };
        _ = try box.open(context);
        try context.e(Text{ .selectable = false, .key = key.indexed(1), .content = lang.text(content), .style = &style.notice_text });
        const is_clicked = (try context.interact(Button{ .key = key.indexed(2), .label = lang.text(button_label), .style = &style.notice_button })).clicked;
        try box.close(context);
        if (inset) |opened| try opened.close(context);
        if (is_clicked) self.requestPlace(context, target);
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

    pub fn subheading(self: *Widgets, context: *ui.Frame, key: ui.Key, content: []const u8) !void {
        self.search.captureText(lang.text(content));
        try boxedText(context, key, content, if (self.open.is_in_card) &style.card_subheading_box else &style.subheading_box, &style.subheading);
        self.open.section_row_count = 0;
        self.open.last_labelled_row = null;
    }

    /// Returns whether the user moved it this frame.
    pub fn slider(self: *const Widgets, context: *ui.Frame, key: ui.Key, value: *f32, range: SliderRange) !bool {
        const track_style = if (self.modes.is_in_field_group) &style.slider_box_grouped else if (self.modes.is_aligned) self.fixedSlider() else &style.slider_box;
        return self.sizedSlider(context, key, value, range, track_style);
    }

    /// A slider's track beside other controls in an aligned row.
    pub fn fixedSlider(self: *const Widgets) *const ui.Style {
        return if (self.open.is_in_inspector) &style.slider_box_inspector else &style.slider_box_aligned;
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

    /// Returns whether the user toggled it this frame.
    pub fn checkbox(self: *Widgets, context: *ui.Frame, key: ui.Key, label: []const u8, is_checked: *bool) !bool {
        const shown = lang.text(label);
        self.search.captureText(shown);
        if (!self.modes.is_aligned) return (try context.interact(Checkbox{
            .key = key,
            .checked = is_checked,
            .label = shown,
            .style = &style.checkbox,
            .parts = .{ .box = &style.checkbox_box, .label = &style.checkbox_label },
        })).changed;
        if (shown.len == 0) return self.toggleSwitch(context, key, is_checked);

        const row = try self.openRow(context, key.indexed(9));
        try self.rowLabel(context, key.indexed(9), key.indexed(8), shown, try self.alignedLabelStyle(context, shown));
        const is_flipped = try self.toggleSwitch(context, key, is_checked);
        try row.close(context);
        if (is_flipped) return true;
        if (!row.is_clicked) return false;
        is_checked.* = !is_checked.*;
        return true;
    }

    /// A click anywhere on the row flips the switch; returns whether it flipped.
    pub fn switchRow(self: *Widgets, context: *ui.Frame, key: ui.Key, label: []const u8, is_checked: *bool) !bool {
        return (try self.linkedSwitchRow(context, key, label, .none, is_checked)).is_flipped;
    }

    /// switchRow with a link before the switch, since a hint's tooltip can't hold one.
    pub fn switchRowWithLink(self: *Widgets, context: *ui.Frame, key: ui.Key, label: []const u8, link_label: []const u8, is_checked: *bool) !LinkedSwitch {
        return self.linkedSwitchRow(context, key, label, .{ .link = lang.text(link_label) }, is_checked);
    }

    /// switchRow with a button before the switch, e.g. an alert's Test, greyed while `is_button_enabled` is false.
    pub fn switchRowWithButton(self: *Widgets, context: *ui.Frame, key: ui.Key, label: []const u8, button_label: []const u8, is_button_enabled: bool, is_checked: *bool) !LinkedSwitch {
        return self.linkedSwitchRow(context, key, label, .{ .button = .{ .label = lang.text(button_label), .is_enabled = is_button_enabled } }, is_checked);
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
    fn openNoticeInset(self: *Widgets, context: *ui.Frame, key: ui.Key) !?Rect {
        self.open.last_labelled_row = null;
        const inset_style = if (self.open.is_in_inspector) &style.inspector_notice_inset else if (self.open.is_in_filling_tab) &style.fill_tab_inset else return null;
        const inset = Rect{ .key = key.indexed(3), .style = inset_style };
        _ = try inset.open(context);
        return inset;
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

    /// The card of section `id` is open, its rows still to come.
    fn startSection(self: *Widgets, id: u64) void {
        self.open.section = id;
        self.open.section_row_count = 0;
        self.open.last_labelled_row = null;
    }

    fn openScopedSection(self: *Widgets, context: *ui.Frame, comptime name: []const u8, comptime title: []const u8, comptime hint: []const u8, section_style: *const ui.Style, scope: SectionScope, picker: ?HeadingPicker) !Section {
        const key = sectionKey(name);
        const id = key.hash();
        const shown_title = lang.text(title);
        const is_hidden = try self.captureSection(context, key, shown_title, hint);
        // card_columns' detail pane keeps the filling tab's right margin itself, so only its heading needs keeping in.
        const is_edge_columns = self.open.is_in_filling_tab and section_style == &style.card_columns;
        const is_inset = self.open.is_in_filling_tab and !is_edge_columns;
        const block_style = try context.arena().create(ui.Style);
        block_style.* = style.section_block.with(.{ .height = section_style.height, .padding = if (is_inset) style.fill_tab_inset.padding else null });
        const block = Rect{ .key = key, .style = if (is_hidden) &style.section_hidden else block_style };
        _ = try block.open(context);

        const intro = Rect{ .key = .str("knots.intro:" ++ name), .style = if (is_edge_columns) &style.section_intro_inset else &style.section_intro };
        _ = try intro.open(context);
        const title_row = Rect{ .key = .str("knots.title_row:" ++ name), .style = &style.section_title_row };
        _ = try title_row.open(context);
        try context.e(Text{ .selectable = false, .key = .str("knots.title:" ++ name), .content = shown_title, .style = try self.headingStyle(context, id) });
        try scopeTag(context, name, scope);
        var picked: ?usize = null;
        if (picker) |shown_picker| {
            try context.e(Rect{ .key = .str("knots.title_spacer:" ++ name), .style = &style.spacer });
            picked = try self.headingPicker(context, name, shown_picker, &style.heading_picker_holder);
        }
        try title_row.close(context);
        if (hint.len > 0) try boxedText(context, .str("knots.hint:" ++ name), hint, &style.section_hint_box, &style.hint);
        try intro.close(context);

        const card = Rect{ .key = .str("knots.card:" ++ name), .style = section_style };
        _ = try card.open(context);
        self.startSection(id);
        return .{ .widgets = self, .block = block, .card = card, .picked = picked };
    }

    /// The picker at the right of the heading of the section opened by `name`; returns the option clicked.
    fn headingPicker(self: *Widgets, context: *ui.Frame, comptime name: []const u8, picker: HeadingPicker, holder_base: *const ui.Style) !?usize {
        const holder = try headingHolder(context, name, holder_base);
        const picked = try self.segmented(context, .str("knots.title_picker:" ++ name), picker.options, picker.selected);
        try holder.close(context);
        return picked;
    }

    /// The button at the right of the heading of the card opened by `name`; returns whether it was clicked.
    fn headingButton(self: *Widgets, context: *ui.Frame, comptime name: []const u8, button: HeadingButton) !bool {
        const holder = try headingHolder(context, name, &style.card_picker_holder);
        self.search.captureText(lang.text(button.label));
        const key: ui.Key = .str("knots.title_button:" ++ name);
        const is_clicked = if (button.glyph) |glyph|
            try glyphButton(context, key, glyph, button.label, &style.heading_button, button.is_disabled)
        else
            (try context.interact(Button{ .key = key, .label = lang.text(button.label), .disabled = button.is_disabled, .style = if (button.is_disabled) try disabledLook(context, &style.heading_button) else &style.heading_button })).clicked;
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

    fn linkedSwitchRow(self: *Widgets, context: *ui.Frame, key: ui.Key, label: []const u8, action: SwitchAction, is_checked: *bool) !LinkedSwitch {
        const row = try self.openBinding(context, key, label);
        // An aligned row's label already takes the spare width, which the two would share.
        if (!self.modes.is_aligned) try context.e(Rect{ .key = key.indexed(3), .style = &style.spacer });
        const is_action_clicked = switch (action) {
            .none => false,
            .link => |text| blk: {
                const is_clicked = try link(context, key.indexed(5), text);
                try context.ui().setAccessibilityName(key.indexed(5).hash(), try self.rowAction(context, text));
                break :blk is_clicked;
            },
            .button => |button| (try context.interact(Button{ .key = key.indexed(5), .label = button.label, .disabled = !button.is_enabled, .style = &style.plain_button })).clicked,
        };
        const is_flipped = try self.toggleSwitch(context, key.indexed(4), is_checked);
        try row.close(context);
        if (is_flipped or is_action_clicked or !row.is_clicked) return .{ .is_flipped = is_flipped, .is_action_clicked = is_action_clicked };
        is_checked.* = !is_checked.*;
        return .{ .is_flipped = true, .is_action_clicked = false };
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

    /// knots has no switch: a pill button with a sliding knob; returns whether it flipped.
    fn toggleSwitch(self: *const Widgets, context: *ui.Frame, key: ui.Key, is_checked: *bool) !bool {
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

    /// Inside a tooltip when last frame gave the row a hint.
    fn rowLabel(self: *Widgets, context: *ui.Frame, row_key: ui.Key, label_key: ui.Key, shown: []const u8, label_style: *const ui.Style) !void {
        self.open.last_labelled_row = row_key;
        self.open.row_label = if (self.modes.row_group) |group| try joinedName(context, group, shown) else shown;
        const label = Text{ .selectable = false, .key = label_key, .content = shown, .style = label_style };
        if (self.open.is_in_card) return self.cardRowLabel(context, row_key, label);
        const hint = self.carried.row_hints_before.find(row_key.hash()) orelse return context.e(label);
        // Sized like the label, so a label that grows still pushes the row's controls to its end.
        const trigger = try context.arena().create(ui.Style);
        trigger.* = .{ .width = label_style.width };
        const tip = Tooltip{ .key = row_key.indexed(ROW_TOOLTIP_INDEX), .content = lang.text(hint), .style = trigger, .align_start = true, .parts = .{ .popup = &style.row_tooltip } };
        // A disabled row still explains itself, so its label takes hover though the rest of the row is inert.
        const ui_state = context.ui();
        const inert_depth = ui_state.inert_depth;
        ui_state.inert_depth = 0;
        _ = try tip.open(context);
        ui_state.inert_depth = inert_depth;
        try context.e(label);
        try tip.close(context);
    }

    /// markRow's glyph, then `label` over describeRow's hint.
    fn cardRowLabel(self: *Widgets, context: *ui.Frame, row_key: ui.Key, label: Text) !void {
        if (self.open.row_glyph) |glyph| {
            const box = Rect{ .key = partKey(row_key, .badge), .style = &style.row_glyph_box };
            _ = try box.open(context);
            try context.e(Canvas{ .key = partKey(row_key, .glyph), .commands = try glyphs.commands(context.arena(), glyph, glyphs.ICON_SIZE, style.MUTED.value), .style = &style.row_glyph });
            try box.close(context);
            self.open.row_glyph = null;
        }
        const hint = self.open.row_hint;
        if (hint.len == 0) return context.e(label);
        self.open.row_hint = "";
        // Sized like the label, so it still pushes the row's controls to the end.
        const column_style = try context.arena().create(ui.Style);
        column_style.* = style.row_text.with(.{ .width = label.style.width });
        const column = Rect{ .key = partKey(row_key, .column), .style = column_style };
        _ = try column.open(context);
        try context.e(label);
        try context.e(Text{ .selectable = false, .key = partKey(row_key, .detail), .content = hint, .style = &style.row_hint });
        try column.close(context);
    }

    /// Against the controls when aligned, else in the label column, which a detail pane widens.
    fn rowLabelStyle(self: *Widgets, context: *ui.Frame, shown: []const u8) !*const ui.Style {
        if (self.modes.is_aligned) return self.alignedLabelStyle(context, shown);
        if (self.modes.label_style == &style.detail_label) return self.detailLabelStyle(context, shown);
        return self.modes.label_style;
    }

    /// In the label column every detail row shares, widened to fit `shown`.
    fn detailLabelStyle(self: *Widgets, context: *ui.Frame, shown: []const u8) !*const ui.Style {
        try self.fitDetailColumn(context, shown, 0);
        return withWidth(context, &style.detail_label, self.carried.detail_column);
    }

    /// Widens the detail label column, from the next frame, to `shown`'s longest word plus `inset`.
    fn fitDetailColumn(self: *Widgets, context: *ui.Frame, shown: []const u8, inset: f32) !void {
        var widest: f32 = 0;
        var words = std.mem.tokenizeScalar(u8, shown, ' ');
        while (words.next()) |word| widest = @max(widest, try textWidth(context, word, &style.detail_label));
        const needed = @min(@ceil(widest) + inset, style.DETAIL_LABEL_MAX_WIDTH);
        self.carried.detail_column_next = @max(self.carried.detail_column_next, needed);
        if (needed > self.carried.detail_column) context.requestRedraw();
    }

    /// Widens every list, from the next frame, to fit `footer`'s buttons.
    fn fitRoster(self: *Widgets, context: *ui.Frame, footer: RosterFooter) !void {
        const add_padding = comptime style.roster_add.padding.?;
        const card_padding = comptime style.roster.padding.?;
        const button_border = 2;
        const label_width = try textWidth(context, lang.text(if (footer.has_open_clients) ADD_OPEN_CLIENTS else footer.add_label), &style.button_text);
        var needed = card_padding.left() + add_padding.left() + glyphs.TAB_SIZE + style.roster_add.gap.? + label_width + add_padding.right() + button_border + card_padding.right();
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
    fn alignedLabelStyle(self: *const Widgets, context: *ui.Frame, shown: []const u8) !*const ui.Style {
        const base = if (self.modes.is_in_field_group) &style.label_aligned_grouped else &style.label_aligned;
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

    /// Counts the row: the section's first has no divider above it.
    fn nextRowHasDivider(self: *Widgets) bool {
        defer self.open.section_row_count += 1;
        return !self.modes.is_in_field_group and !self.modes.is_undivided and self.open.section != null and self.open.section_row_count > 0;
    }

    /// A settings row is lit anywhere in last frame's box, since knots only hovers the innermost element.
    fn openSettingsRow(self: *Widgets, context: *ui.Frame, key: ui.Key, row_style: *const ui.Style, look: RowLook) !Row {
        if (self.open.row_depth > 0) self.reportMisuse("a settings row was opened inside another");
        self.open.row_depth += 1;
        const is_card_row = self.open.is_in_card and look == .settings;
        const has_divider = self.modes.is_aligned and self.nextRowHasDivider();
        const divider: ?Rect = if (has_divider and !is_card_row) Rect{ .key = key.indexed(ROW_DIVIDER_INDEX), .style = &style.row_divider } else null;
        if (divider) |rect| _ = try rect.open(context);

        // A row without a label leaves nothing for a hint after it to sit on.
        self.open.last_labelled_row = null;
        const ui_state = context.ui();
        _ = try ui_state.state.getOrCreate(.measured, ui_state.allocator, key.hash());
        // Rows in a disabled group are inert, so they don't light up or take label clicks.
        const is_live = ui_state.inert_depth == 0 and ui_state.acceptsInput(key.hash());
        const mouse = ui_state.input.mouse_pos;
        const is_lit = is_live and measuredBox(ui_state, key).contains(.{ @floatCast(mouse[0]), @floatCast(mouse[1]) });
        self.open.is_row_lit = is_lit;
        const lit_style = try context.arena().create(ui.Style);
        const fill: ui.Color.Input = if (is_lit) .{ .color = style.ROW_HOVER } else .transparent;
        lit_style.* = switch (look) {
            .settings => if (is_card_row)
                row_style.with(style.card_row).with(.{ .background = fill, .border_width = .edges(if (has_divider) 1 else 0, 0, 0, 0) })
            else
                row_style.with(.{ .padding = .xy(style.ROW_INSET, 0), .radius = .sm, .background = fill }),
            .flush => row_style.*,
        };
        // Interactive, so the cursor moving onto another row redraws, and a click on the label lands on the row.
        _ = try ui_state.openStyled(key, .{ .base = &Rect.base.root, .user = lit_style }, .{}, .{ .interactive = true });
        const is_clicked = is_live and (ui_state.leftClicked(key.hash(), .exact) or ui_state.leftClicked(key.indexed(ROW_TOOLTIP_INDEX).hash(), .exact));
        self.open.is_row_click_pending = is_clicked;
        // The control that takes the click changes after it has drawn, e.g. a dropdown opening.
        if (is_clicked) context.requestRedraw();
        return .{ .widgets = self, .rect = .{ .key = key, .style = lit_style }, .divider = divider, .is_clicked = is_clicked };
    }
};

/// The scroll pane of the rows of the inspector keyed `key`, for scrollToEnd.
pub fn inspectorRowsKey(key: ui.Key) ui.Key {
    return key.indexed(5);
}

/// The key of the section opened by `name`, its title unless opened with openNamedSection.
pub fn sectionKey(comptime name: []const u8) ui.Key {
    return .str("knots.section:" ++ name);
}

/// Inside the component keyed `key`, apart from what knots keys that component's own parts with.
pub fn partKey(key: ui.Key, part: Part) ui.Key {
    return key.indexed(PART_NAMESPACE).indexed(@backingInt(part));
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

/// The scrolling page's height left from the top of `key` down, at least `least`, for a list that scrolls by itself.
pub fn remainingHeight(context: *ui.Frame, key: ui.Key, least: f32) !f32 {
    const ui_state = context.ui();
    const pane_height = measuredBox(ui_state, TAB_CONTENT_KEY).h();
    if (ui_state.state.get(.measured, key.hash()) == null or pane_height == 0) context.requestRedraw();
    _ = try ui_state.state.getOrCreate(.measured, ui_state.allocator, key.hash());
    // From the scrolled content's top, so scrolling the page doesn't resize the list.
    const top = measuredBox(ui_state, key).y() - measuredBox(ui_state, TAB_CONTENT_KEY.indexed(1)).y();
    return @max(least, @floor(pane_height - top - style.PAGE_BOTTOM_MARGIN));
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

/// The widest badge that leaves `name` on one line in the widest master list, below 0 when the name alone overruns it; `lead` as in fitRosterRow.
pub fn rosterBadgeRoom(context: *ui.Frame, name: []const u8, lead: f32) !f32 {
    return style.ROSTER_MAX_WIDTH - try rosterRowWidth(context, name, lead) - comptime style.roster_row.gap.?;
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

/// The swatch, its popup and the popup's Reset button, as every colour setting draws them.
pub fn colorParts(is_aligned: bool) ColorPicker.Parts {
    return .{
        .swatch = if (is_aligned) &style.color_swatch_fill else &style.color_swatch,
        .popup = &style.color_popup,
        .reset = &style.full_width_button,
        .reset_label = &style.button_text,
    };
}

/// Like openGroup, for controls side by side inside one row.
pub fn openInlineGroup(context: *ui.Frame, key: ui.Key, is_enabled: bool) !Group {
    return openAnyGroup(context, key, &style.group_inline, is_enabled);
}

/// openInlineGroup taking the room the rest of its row leaves.
pub fn openFillingInlineGroup(context: *ui.Frame, key: ui.Key, is_enabled: bool) !Group {
    return openAnyGroup(context, key, &style.group_inline_fill, is_enabled);
}

/// A grip that a row is dragged by, for reorderRowByHandle; `name`, already translated, is for screen readers.
pub fn dragHandle(context: *ui.Frame, key: ui.Key, name: []const u8) !void {
    const handle = Button{ .key = key, .style = &style.drag_handle };
    const response = try handle.openResponse(context);
    try context.ui().setAccessibilityName(response.id, name);
    if (response.hovered) context.ui().requestCursor(.move);
    const glyph_key = partKey(key, .glyph);
    try context.e(Canvas{
        .key = glyph_key,
        .commands = try glyphs.commands(context.arena(), .grip, style.DRAG_GRIP_SIZE, style.MUTED.value),
        .style = &style.drag_grip,
    });
    try handle.close(context);
}

/// A button whose label starts with a drawn glyph, for symbols Geist lacks; iconButton is for a glyph alone.
pub fn glyphButton(context: *ui.Frame, key: ui.Key, glyph: glyphs.Glyph, label: []const u8, button_style: *const ui.Style, is_disabled: bool) !bool {
    const shown = lang.text(label);
    return tintedGlyphButton(context, key, glyph, shown, shown, button_style, is_disabled, if (is_disabled) style.MUTED else style.TEXT);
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

/// A red × that clears or removes something; `name`, already translated, says what to a screen reader.
pub fn crossButton(context: *ui.Frame, key: ui.Key, name: []const u8) !bool {
    const is_clicked = (try context.interact(Button{ .key = key, .label = CROSS, .style = &style.icon_button_danger_text })).clicked;
    try context.ui().setAccessibilityName(key.hash(), name);
    return is_clicked;
}

/// Accent text with a hand cursor on hover; true when clicked.
pub fn link(context: *ui.Frame, key: ui.Key, label: []const u8) !bool {
    const response = try context.interact(Button{ .key = key, .label = label, .style = &style.link });
    if (response.hovered) context.ui().requestCursor(.pointer);
    return response.clicked;
}

/// knots lays out a Text without padding, border or background, so they go on a surrounding Rect.
pub fn boxedText(context: *ui.Frame, key: ui.Key, content: []const u8, box_style: *const ui.Style, text_style: *const ui.Style) !void {
    const box = Rect{ .key = key, .style = box_style };
    _ = try box.open(context);
    try context.e(Text{ .selectable = false, .key = key.indexed(1), .content = lang.text(content), .style = text_style });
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
        .opacity = options.opacity orelse if (options.is_shown) 1 else style.OFF_TEXT_OPACITY,
    };
    if (options.is_grown) text_style.width = .grow();
    return text_style;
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

/// How wide a master list must be to show `name` on one line after `lead`, with nothing after it.
fn rosterRowWidth(context: *ui.Frame, name: []const u8, lead: f32) !f32 {
    const card_padding = comptime style.roster.padding.?;
    const row_padding = comptime style.roster_row.padding.?;
    const name_width = try textWidth(context, name, &style.roster_name_selected);
    const width = card_padding.left() + card_padding.right() + style.ROW_SCROLLBAR_GUTTER + row_padding.left() + row_padding.right() + name_width;
    return if (lead > 0) width + lead + comptime style.roster_row.gap.? else width;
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
