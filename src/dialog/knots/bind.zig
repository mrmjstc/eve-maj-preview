//! Form controls bound to one setting each, whose `ref` is always a session.Ref: they read it every frame and write it through `Ref.set`; main thread only.
const std = @import("std");
const ui = @import("ui");
const fonts = @import("../../platform/fonts.zig");
const style = @import("style.zig");
const widgets_mod = @import("widgets.zig");
const color_convert = @import("color_convert.zig");
const labels = @import("labels.zig");
const lang = @import("../../lang/lang.zig");
const log = @import("../../log.zig");

const Rect = ui.component.Rect;
const Text = ui.component.Text;
const TextInput = ui.component.TextInput;
const ColorPicker = ui.component.ColorPicker;
const SelectInput = ui.component.SelectInput;
const Button = ui.component.Button;
const Tooltip = ui.component.Tooltip;
const slog = log.Scoped("dialog_knots");

/// Leaves room on the font's row for its size and weight.
const FONT_SELECT_MAX_WIDTH: f32 = 140;
/// The font dropdowns offer these: the bundled faces, then distinct ones every Windows 10 and 11 ships; a font set by hand in the profile is offered too.
const FONT_OPTIONS = [_][]const u8{
    fonts.UI_FACE,
    "Cascadia Code",
    "Cascadia Mono",
    "Segoe UI",
    "Arial",
    "Verdana",
    "Tahoma",
    "Trebuchet MS",
    "Calibri",
    "Candara",
    "Bahnschrift",
    "Franklin Gothic Medium",
    "Georgia",
    "Times New Roman",
    "Cambria",
    "Constantia",
    "Palatino Linotype",
    "Consolas",
    "Courier New",
    "Lucida Console",
    "Impact",
    "Comic Sans MS",
};
/// sizeBoxes keys its × as the width field's key indexed by this, clear of the boxes' own parts.
const SIZE_TIMES_INDEX = 7;

/// A text or number box's own copy of its text, which follows the setting until the user starts typing.
const TextState = struct {
    /// Owned; freed in Bind.deinit.
    text: std.ArrayList(u8) = .empty,
    /// Set while the box has focus, so leaving it applies what was typed.
    is_editing: bool = false,
};

/// One frame of a text or number box: apply `left_holding`, then `follow` the value and `draw` the box.
const Edit = struct {
    /// Borrows the Bind drawing the box.
    bind: *Bind,
    key: ui.Key,
    state: *TextState,
    is_focused: bool,
    /// What was typed, on the frame the box lost focus; borrows the box's text, valid until `follow`.
    left_holding: ?[]const u8,

    fn begin(bind: *Bind, context: *ui.Frame, key: ui.Key) !Edit {
        const state = try bind.textState(key);
        const is_focused = context.ui().focused(key.hash());
        const was_editing = state.is_editing;
        state.is_editing = is_focused;
        return .{ .bind = bind, .key = key, .state = state, .is_focused = is_focused, .left_holding = if (was_editing and !is_focused) state.text.items else null };
    }

    /// Typing stays while the box has focus.
    fn follow(self: *const Edit, current: []const u8) !void {
        if (!self.is_focused) try self.bind.syncText(self.state, current);
    }

    fn draw(self: *const Edit, context: *ui.Frame, box_style: *const ui.Style, placeholder: []const u8) !void {
        try self.bind.claimRowClick(context, self.key, self.state.text.items.len);
        try context.e(TextInput{ .key = self.key, .buf = &self.state.text, .allocator = self.bind.allocator, .style = box_style, .placeholder = placeholder });
        try self.bind.widgets.nameControl(context, self.key);
    }
};

/// A colour swatch's pick: a colour, or the setting's default after Reset.
const Pick = struct { argb: u32, is_reset: bool };

pub const NumberOptions = struct {
    /// Shown after the box, e.g. "ms".
    unit: ?[]const u8 = null,
    /// Shown instead of `unit` while the setting is 1, e.g. "row".
    singular_unit: ?[]const u8 = null,
    /// The setting is in milliseconds but shown, and typed, in seconds.
    shows_seconds: bool = false,
    /// Shown in an empty box: an optional setting that's unset, e.g. "auto".
    placeholder: []const u8 = "",
};

pub const SliderOptions = struct {
    /// Defaults to the field's `ranges` entry.
    min: ?f32 = null,
    /// Defaults to the field's `ranges` entry.
    max: ?f32 = null,
    step: f32 = 1,
    display: Display = .value,
};

pub const Display = enum {
    value,
    /// A 0-100 value with a % after it.
    percent,
    /// A 0-255 alpha shown as 0-100%.
    percent_of_255,
};

/// What an optional number control changed: nothing, unset, or a new value.
pub const Typed = union(enum) { unchanged, cleared, value: f64 };

pub const Bind = struct {
    allocator: std.mem.Allocator,
    /// Keyed by the box's element id; owned, freed in deinit.
    text_states: std.AutoHashMapUnmanaged(u64, TextState) = .empty,
    /// Borrows the window's.
    widgets: *widgets_mod.Widgets,
    /// Set by dropTyping until the next frame, which alone can take a box's focus.
    should_drop_typing: bool = false,

    /// Forgets every box's text.
    pub fn deinit(self: *Bind) void {
        var it = self.text_states.valueIterator();
        while (it.next()) |state| state.text.deinit(self.allocator);
        self.text_states.deinit(self.allocator);
    }

    /// Before each frame's boxes.
    pub fn beginFrame(self: *Bind, context: *ui.Frame) void {
        if (!self.should_drop_typing) return;
        self.should_drop_typing = false;
        var it = self.text_states.valueIterator();
        while (it.next()) |state| {
            if (!state.is_editing) continue;
            state.is_editing = false;
            context.ui().state.focused = ui.UI.INVALID_ID;
        }
    }

    /// What's typed in a box and not applied yet is for a value since replaced, so the box shows the new one.
    pub fn dropTyping(self: *Bind) void {
        self.should_drop_typing = true;
    }

    pub fn toggle(self: *Bind, context: *ui.Frame, ref: anytype, comptime field: []const u8, label: []const u8) !void {
        var is_checked: bool = ref.get(field);
        if (try self.widgets.checkbox(context, fieldKey(ref, field), label, &is_checked)) ref.set(field, is_checked);
    }

    /// For a setting named for what it turns off, e.g. disable_update_checks: on while the setting is false.
    pub fn invertedToggle(self: *Bind, context: *ui.Frame, ref: anytype, comptime field: []const u8, label: []const u8) !void {
        var is_checked: bool = !ref.get(field);
        if (try self.widgets.checkbox(context, fieldKey(ref, field), label, &is_checked)) ref.set(field, !is_checked);
    }

    /// In aligned rows the unit sits inside the box.
    pub fn number(self: *Bind, context: *ui.Frame, ref: anytype, comptime field: []const u8, label: []const u8, options: NumberOptions) !void {
        const key = fieldKey(ref, field);
        const row = try self.widgets.openBinding(context, key, label);
        if (options.unit) |unit| {
            if (self.widgets.isAligned()) {
                try self.unitNumberBox(context, ref, field, unit, options);
            } else {
                try self.numberBox(context, ref, field, options);
                try context.e(Text{ .selectable = false, .key = key.indexed(3), .content = shownUnit(ref, field, unit, options), .style = &style.muted_text });
            }
        } else {
            try self.numberBox(context, ref, field, options);
        }
        try row.close(context);
    }

    /// Just the box, with `unit` inside it, e.g. a border's width in "px"; a word unit like "rows" is translated.
    pub fn unitNumberBox(self: *Bind, context: *ui.Frame, ref: anytype, comptime field: []const u8, unit: []const u8, options: NumberOptions) !void {
        const key = fieldKey(ref, field);
        const shown_unit = shownUnit(ref, field, unit, options);
        const box = try openUnitField(context, key.indexed(6), key.indexed(2), shown_unit, try numberRoom(context, ref, field, options));
        try self.styledNumberBox(context, ref, field, options, &style.unit_field_input);
        try context.e(Text{ .selectable = false, .key = key.indexed(3), .content = shown_unit, .style = &style.muted_text });
        try box.close(context);
    }

    /// Width × height boxes in px, for a row the caller opens.
    pub fn sizeBoxes(self: *Bind, context: *ui.Frame, ref: anytype, comptime width_field: []const u8, comptime height_field: []const u8) !void {
        try self.unitNumberBox(context, ref, width_field, "px", .{});
        try context.e(Text{ .selectable = false, .key = fieldKey(ref, width_field).indexed(SIZE_TIMES_INDEX), .content = "\u{00D7}", .style = &style.muted_text });
        try self.unitNumberBox(context, ref, height_field, "px", .{});
    }

    /// Font, size in px and weight boxes, for a row the caller opens; narrow enough to share a row beside a preview's parts list.
    pub fn fontBoxes(self: *Bind, context: *ui.Frame, ref: anytype, comptime name_field: []const u8, comptime size_field: []const u8, comptime weight_field: []const u8) !void {
        try self.fontBox(context, ref, name_field);
        try self.unitNumberBox(context, ref, size_field, "px", .{});
        try self.choiceBox(context, ref, weight_field);
    }

    /// An optional text field is unset when left empty; its box drops under the label where it doesn't fit beside it.
    pub fn text(self: *Bind, context: *ui.Frame, ref: anytype, comptime field: []const u8, label: []const u8, placeholder: []const u8) !void {
        const row = try self.widgets.openWrappingBinding(context, fieldKey(ref, field), label);
        try self.styledTextBox(context, ref, field, placeholder, if (self.widgets.isAligned()) &style.text_input_aligned else &style.text_input);
        try row.close(context);
    }

    /// `text` with its own box style, e.g. to share a left edge with the rows around it.
    pub fn styledText(self: *Bind, context: *ui.Frame, ref: anytype, comptime field: []const u8, label: []const u8, placeholder: []const u8, box_style: *const ui.Style) !void {
        const row = try self.widgets.openBinding(context, fieldKey(ref, field), label);
        try self.styledTextBox(context, ref, field, placeholder, box_style);
        try row.close(context);
    }

    /// A list item's name with its Remove button, together as wide as `text`'s box; returns whether Remove was confirmed.
    pub fn textWithRemove(self: *Bind, context: *ui.Frame, ref: anytype, comptime field: []const u8, label: []const u8, placeholder: []const u8) !bool {
        const key = fieldKey(ref, field);
        const row = try self.widgets.openBinding(context, key, label);
        const controls = Rect{ .key = key.indexed(7), .style = &style.text_input_with_button };
        _ = try controls.open(context);
        try self.textBox(context, ref, field, placeholder);
        const is_removed = try self.widgets.removeButton(context, key.indexed(8));
        try controls.close(context);
        try row.close(context);
        return is_removed;
    }

    /// Just the box, for a row with more in it, e.g. a Browse button.
    pub fn textBox(self: *Bind, context: *ui.Frame, ref: anytype, comptime field: []const u8, placeholder: []const u8) !void {
        try self.styledTextBox(context, ref, field, placeholder, &style.text_input);
    }

    /// textBox with its own box style, e.g. a fixed width in an aligned row.
    pub fn styledTextBox(self: *Bind, context: *ui.Frame, ref: anytype, comptime field: []const u8, placeholder: []const u8, box_style: *const ui.Style) !void {
        const F = FieldOf(@TypeOf(ref), field);
        const edit: Edit = try .begin(self, context, fieldKey(ref, field).indexed(2));
        if (edit.left_holding) |left| {
            if (F == ?[]const u8) {
                ref.set(field, if (left.len == 0) null else left);
            } else {
                ref.set(field, left);
            }
        }
        const current: []const u8 = if (F == ?[]const u8) ref.get(field) orelse "" else ref.get(field);
        try edit.follow(current);
        const typed_hash = std.hash.Wyhash.hash(0, edit.state.text.items);
        try edit.draw(context, box_style, lang.text(placeholder));
        // What shows the typed text above the box, e.g. liveText's list row, catches up on the next frame.
        if (std.hash.Wyhash.hash(0, edit.state.text.items) != typed_hash) context.requestRedraw();
    }

    /// Typed text while the box has focus, else saved; copied to the frame arena, since the box can change it mid-frame.
    pub fn liveText(self: *Bind, context: *ui.Frame, ref: anytype, comptime field: []const u8) ![]const u8 {
        const key = boxKey(ref, field);
        const shown = if (context.ui().focused(key.hash())) self.typedText(key) else ref.get(field);
        return context.arena().dupe(u8, shown);
    }

    /// For a string that isn't one setting; returns the text once the box loses focus with it changed, borrowed from the frame's arena.
    pub fn stringBox(self: *Bind, context: *ui.Frame, key: ui.Key, current: []const u8, placeholder: []const u8, box_style: *const ui.Style) !?[]const u8 {
        const edit: Edit = try .begin(self, context, key);
        var committed: ?[]const u8 = null;
        if (edit.left_holding) |left| {
            if (!std.mem.eql(u8, left, current)) committed = try context.arena().dupe(u8, left);
        }
        try edit.follow(committed orelse current);
        try edit.draw(context, box_style, lang.text(placeholder));
        return committed;
    }

    /// optionalValueBox with `unit` inside the box, e.g. "px"; draws its frame and unit with `key` indices 5 and 6.
    pub fn optionalUnitValueBox(self: *Bind, context: *ui.Frame, key: ui.Key, value: ?f64, placeholder: []const u8, unit: []const u8) !Typed {
        const shown_unit = lang.text(unit);
        const field_rect = try openUnitField(context, key.indexed(6), key, shown_unit, style.UNIT_FIELD_NUMBER_ROOM);
        const typed = try self.optionalValueBox(context, key, value, placeholder, &style.unit_field_input);
        try context.e(Text{ .selectable = false, .key = key.indexed(5), .content = shown_unit, .style = &style.muted_text });
        try field_rect.close(context);
        return typed;
    }

    /// For a number that isn't one setting, e.g. an ore price; returns what was typed once the box loses focus.
    pub fn valueBox(self: *Bind, context: *ui.Frame, key: ui.Key, value: f64, box_style: *const ui.Style) !?f64 {
        const edit: Edit = try .begin(self, context, key);
        var committed: ?f64 = null;
        if (edit.left_holding) |left| {
            const trimmed = std.mem.trim(u8, left, " ");
            // Not a number: following the value below puts it back.
            committed = std.fmt.parseFloat(f64, trimmed) catch |err| blk: {
                logNotANumber(trimmed, err);
                break :blk null;
            };
        }
        try edit.follow(try context.arena().print("{d}", .{committed orelse value}));
        try edit.draw(context, box_style, "");
        return committed;
    }

    /// A string list typed as comma-separated text; empty entries are dropped.
    pub fn csvBox(self: *Bind, context: *ui.Frame, ref: anytype, comptime field: []const u8, placeholder: []const u8) !void {
        const edit: Edit = try .begin(self, context, fieldKey(ref, field).indexed(2));
        const arena = context.arena();
        if (edit.left_holding) |left| {
            var values: std.ArrayList([]const u8) = .empty;
            var parts = std.mem.splitScalar(u8, left, ',');
            while (parts.next()) |part| {
                const trimmed = std.mem.trim(u8, part, " \t");
                if (trimmed.len > 0) try values.append(arena, trimmed);
            }
            ref.setStrings(field, values.items);
        }
        const items: []const []const u8 = ref.get(field).items;
        try edit.follow(try std.mem.join(arena, ", ", items));
        try edit.draw(context, &style.text_input, lang.text(placeholder));
    }

    pub fn slider(self: *Bind, context: *ui.Frame, ref: anytype, comptime field: []const u8, label: []const u8, options: SliderOptions) !void {
        const Ref = @TypeOf(ref);
        const F = FieldOf(Ref, field);
        const bounds = comptime rangeOf(@typeInfo(@FieldType(Ref, "target")).pointer.child, field);
        const min = options.min orelse if (bounds) |b| b[0] else 0;
        const max = options.max orelse if (bounds) |b| b[1] else 100;
        const key = fieldKey(ref, field);
        const row = try self.widgets.openSliderBinding(context, key, label);
        if (try self.sliderControls(context, key, @floatCast(numberTo(F, ref.get(field))), .{ .min = min, .max = max, .step = options.step }, options.display, null, &style.unit_field_input)) |value| {
            ref.set(field, numberFrom(F, value));
        }
        try row.close(context);
    }

    /// Reset restores the default; aligned, it's a bare swatch saving RGB only, so alpha comes out opaque.
    pub fn colorBox(self: *Bind, context: *ui.Frame, ref: anytype, comptime field: []const u8) !void {
        const opaque_mask: u32 = if (self.widgets.isAligned()) 0xFF000000 else 0;
        const pick = try self.pickColor(context, ref, field, ref.get(field) | opaque_mask, !self.widgets.isAligned()) orelse return;
        ref.set(field, if (pick.is_reset) pick.argb else pick.argb | opaque_mask);
    }

    /// An optional colour setting, shown as `fallback` while unset; resetting it clears it.
    pub fn optionalColor(self: *Bind, context: *ui.Frame, ref: anytype, comptime field: []const u8, label: []const u8, fallback: u32) !void {
        const row = try self.widgets.openBinding(context, fieldKey(ref, field), label);
        try self.optionalColorBox(context, ref, field, fallback);
        try row.close(context);
    }

    /// Just optionalColor's picker, for a row with more in it.
    pub fn optionalColorBox(self: *Bind, context: *ui.Frame, ref: anytype, comptime field: []const u8, fallback: u32) !void {
        const change = try self.widgets.optionalColorBox(context, fieldKey(ref, field), ref.get(field), fallback) orelse return;
        ref.set(field, switch (change) {
            .cleared => null,
            .set => |argb| argb,
        });
    }

    /// The RGB of an ARGB setting, keeping its alpha, which alphaSlider sets; its Reset restores the default's RGB.
    pub fn rgb(self: *Bind, context: *ui.Frame, ref: anytype, comptime field: []const u8, label: []const u8) !void {
        const row = try self.widgets.openBinding(context, fieldKey(ref, field), label);
        try self.rgbBox(context, ref, field);
        try row.close(context);
    }

    /// Just rgb's picker, for a row with more in it, e.g. a font.
    pub fn rgbBox(self: *Bind, context: *ui.Frame, ref: anytype, comptime field: []const u8) !void {
        const argb: u32 = ref.get(field);
        const pick = try self.pickColor(context, ref, field, argb | 0xFF000000, false) orelse return;
        ref.set(field, (pick.argb & 0x00FFFFFF) | (argb & 0xFF000000));
    }

    /// The alpha of an ARGB setting as a slider row with its % box, keeping its RGB.
    pub fn alphaSlider(self: *Bind, context: *ui.Frame, ref: anytype, comptime field: []const u8, label: []const u8) !void {
        const key = fieldKey(ref, field).indexed(11);
        const row = try self.widgets.openBinding(context, key, label);
        try self.alphaControls(context, ref, field, key, null);
        try row.close(context);
    }

    /// alphaSlider with rgb's picker after its % box, on one row; they drop under the label where they don't fit beside it.
    pub fn rgbAlpha(self: *Bind, context: *ui.Frame, ref: anytype, comptime field: []const u8, label: []const u8) !void {
        const key = fieldKey(ref, field).indexed(11);
        const row = try self.widgets.openWrappingBinding(context, key, label);
        // Fixed even in a field group, to leave room for the swatch.
        try self.alphaControls(context, ref, field, key, &style.slider_box_aligned);
        try self.rgbBox(context, ref, field);
        try row.close(context);
    }

    /// An override's 0-255 slider and %, in `key`'s row: unset shows `inherited` grayed; × unsets it, with `reset_tip` as its tooltip.
    pub fn optionalPercentSlider(self: *Bind, context: *ui.Frame, key: ui.Key, value: ?u8, inherited: u8, range: widgets_mod.SliderRange, reset_tip: []const u8) !Typed {
        const box_style = if (value == null) &style.unit_field_input_inherited else &style.unit_field_input;
        var typed: Typed = .unchanged;
        if (try self.sliderControls(context, key, @floatFromInt(value orelse inherited), range, .percent_of_255, null, box_style)) |changed| typed = .{ .value = @round(changed) };
        const tip = Tooltip{ .key = key.indexed(7), .content = lang.text(reset_tip) };
        _ = try tip.open(context);
        const reset_key = widgets_mod.partKey(key, .wrapped);
        const reset = Button{ .key = reset_key, .label = "\u{00D7}", .disabled = value == null, .style = if (value == null) &style.icon_button_disabled_text else &style.icon_button_danger_text };
        if ((try context.interact(reset)).clicked and value != null) typed = .cleared;
        try context.ui().setAccessibilityName(reset_key.hash(), lang.text(reset_tip));
        try tip.close(context);
        return typed;
    }

    /// An enum setting, offered by its tags spelled as words ("TopLeft" reads "Top Left").
    pub fn choice(self: *Bind, context: *ui.Frame, ref: anytype, comptime field: []const u8, label: []const u8) !void {
        const row = try self.widgets.openBinding(context, fieldKey(ref, field), label);
        try self.dropdown(context, ref, field, true);
        try row.close(context);
    }

    /// An enum setting with few options, as a row of buttons; `option_labels` names each tag in declaration order.
    pub fn segmented(self: *Bind, context: *ui.Frame, ref: anytype, comptime field: []const u8, label: []const u8, comptime option_labels: []const []const u8) !void {
        const F = FieldOf(@TypeOf(ref), field);
        const values = comptime std.enums.values(F);
        comptime std.debug.assert(option_labels.len == values.len);
        const key = fieldKey(ref, field);
        const row = try self.widgets.openBinding(context, key, label);
        const current = std.mem.findScalar(F, values, ref.get(field)) orelse 0;
        if (try self.widgets.segmented(context, key.indexed(2), option_labels, current)) |picked| ref.set(field, values[picked]);
        try row.close(context);
    }

    /// Several bool settings as one row of buttons, each on or off by itself; `option_labels` names each of `fields` in order.
    pub fn toggleSegments(self: *Bind, context: *ui.Frame, ref: anytype, comptime fields: []const []const u8, label: []const u8, comptime option_labels: []const []const u8) !void {
        comptime std.debug.assert(option_labels.len == fields.len);
        const key = fieldKey(ref, fields[0]);
        const row = try self.widgets.openBinding(context, key, label);
        var selected: [fields.len]bool = undefined;
        inline for (fields, 0..) |field, index| selected[index] = ref.get(field);
        if (try self.widgets.toggleSegments(context, key.indexed(2), option_labels, &selected)) |clicked| {
            inline for (fields, 0..) |field, index| {
                if (index == clicked) ref.set(field, !selected[index]);
            }
        }
        try row.close(context);
    }

    /// Just the dropdown, for a row or grid of several.
    pub fn choiceBox(self: *Bind, context: *ui.Frame, ref: anytype, comptime field: []const u8) !void {
        try self.dropdown(context, ref, field, false);
    }

    /// Includes text not yet applied; borrows the box's text, valid until it next changes.
    pub fn typedText(self: *Bind, key: ui.Key) []const u8 {
        const state = self.text_states.getPtr(key.hash()) orelse return "";
        return state.text.items;
    }

    /// Just the box, for a row holding several (e.g. width × height); clearing it unsets an optional setting.
    fn numberBox(self: *Bind, context: *ui.Frame, ref: anytype, comptime field: []const u8, options: NumberOptions) !void {
        try self.styledNumberBox(context, ref, field, options, &style.number_input);
    }

    /// FONT_OPTIONS, plus the current font if set by hand; size and weight sit beside it.
    fn fontBox(self: *Bind, context: *ui.Frame, ref: anytype, comptime field: []const u8) !void {
        const current: []const u8 = ref.get(field);
        const arena = context.arena();
        const is_listed = for (FONT_OPTIONS) |name| {
            if (std.mem.eql(u8, name, current)) break true;
        } else false;
        const names: []const []const u8 = if (is_listed) &FONT_OPTIONS else try std.mem.concat(arena, []const u8, &.{ &.{current}, &FONT_OPTIONS });
        const values = try arena.alloc(u32, names.len);
        var selected_index: u32 = 0;
        for (names, values, 0..) |name, *value, index| {
            value.* = @intCast(index);
            if (std.mem.eql(u8, name, current)) selected_index = @intCast(index);
        }
        const box_key = fieldKey(ref, field).indexed(2);
        self.claimRowClickForSelect(context, box_key);
        if (context.ui().state.get(.select_input, box_key.hash())) |state| {
            if (!state.open) state.selected = selected_index;
        }
        const response = try context.interact(SelectInput(u32){
            .key = box_key,
            .labels = names,
            .values = values,
            .initial_selected = selected_index,
            .style = try widgets_mod.cappedSelect(context, names, FONT_SELECT_MAX_WIDTH),
            .parts = .{ .popup = &style.select_popup },
        });
        try self.widgets.nameSelect(context, box_key, names[selected_index]);
        if (response.selected) |selected| {
            if (selected.value != selected_index) ref.set(field, names[selected.value]);
        }
    }

    /// For an optional number that isn't one setting, e.g. half a size override; empty is unset.
    fn optionalValueBox(self: *Bind, context: *ui.Frame, key: ui.Key, value: ?f64, placeholder: []const u8, box_style: *const ui.Style) !Typed {
        const edit: Edit = try .begin(self, context, key);
        var typed: Typed = .unchanged;
        if (edit.left_holding) |left| {
            const trimmed = std.mem.trim(u8, left, " ");
            if (trimmed.len == 0) {
                typed = .cleared;
            } else if (std.fmt.parseFloat(f64, trimmed)) |parsed| {
                typed = .{ .value = parsed };
            } else |err| {
                logNotANumber(trimmed, err);
            }
        }
        const shown: ?f64 = switch (typed) {
            .unchanged => value,
            .cleared => null,
            .value => |parsed| parsed,
        };
        try edit.follow(if (shown) |figure| try context.arena().print("{d}", .{figure}) else "");
        try edit.draw(context, box_style, lang.text(placeholder));
        return typed;
    }

    fn styledNumberBox(self: *Bind, context: *ui.Frame, ref: anytype, comptime field: []const u8, options: NumberOptions, box_style: *const ui.Style) !void {
        const F = FieldOf(@TypeOf(ref), field);
        const is_optional = @typeInfo(F) == .optional;
        const N = if (is_optional) @typeInfo(F).optional.child else F;
        const scale: f64 = if (options.shows_seconds) 1000 else 1;
        const edit: Edit = try .begin(self, context, fieldKey(ref, field).indexed(2));
        if (edit.left_holding) |left| {
            const trimmed = std.mem.trim(u8, left, " ");
            if (comptime is_optional) {
                if (trimmed.len == 0) ref.set(field, null);
            }
            // Not a number: following the setting below puts it back.
            if (std.fmt.parseFloat(f64, trimmed)) |parsed| {
                ref.set(field, numberFrom(N, parsed * scale));
            } else |err| {
                // Empty clears an optional setting above, so only text is worth a log.
                if (trimmed.len > 0) logNotANumber(trimmed, err);
            }
        }
        const current: ?N = ref.get(field);
        try edit.follow(if (current) |value| try context.arena().print("{d}", .{numberTo(N, value) / scale}) else "");
        try edit.draw(context, box_style, options.placeholder);
    }

    /// For a value that isn't one setting, e.g. a slider's "85 %"; returns it on blur, using `key` indices 4 to 6.
    fn unitValueBox(self: *Bind, context: *ui.Frame, key: ui.Key, value: f64, unit: []const u8, box_style: *const ui.Style) !?f64 {
        const box_key = key.indexed(4);
        const field_rect = try openUnitField(context, key.indexed(6), box_key, unit, style.UNIT_FIELD_NUMBER_ROOM);
        const typed = try self.valueBox(context, box_key, value, box_style);
        if (unit.len > 0) try context.e(Text{ .selectable = false, .key = key.indexed(5), .content = unit, .style = &style.muted_text });
        try field_rect.close(context);
        return typed;
    }

    /// A 0-255 value's slider and %, `track_style` wide or the row's usual width when null; returns the new value if either changed it.
    fn percentSliderSized(self: *Bind, context: *ui.Frame, key: ui.Key, value: u8, min: f32, max: f32, track_style: ?*const ui.Style) !?u8 {
        const changed = try self.sliderControls(context, key, @floatFromInt(value), .{ .min = min, .max = max }, .percent_of_255, track_style, &style.unit_field_input) orelse return null;
        return @intFromFloat(@round(changed));
    }

    /// The swatch for an ARGB setting showing `shown`; offers Reset only when `field` has a default.
    fn pickColor(self: *Bind, context: *ui.Frame, ref: anytype, comptime field: []const u8, shown: u32, shows_alpha: bool) !?Pick {
        const is_aligned = self.widgets.isAligned();
        const default = defaultOf(@TypeOf(ref), field);
        var value = color_convert.fromArgb(shown);
        var is_reset = false;
        const picker_key = fieldKey(ref, field).indexed(2);
        const is_changed = (try context.interact(ColorPicker{
            .key = picker_key,
            .value = &value,
            .style = if (is_aligned) &style.color_picker_swatch else &style.color_picker,
            .parts = widgets_mod.colorParts(is_aligned),
            .show_hex = !is_aligned,
            .show_alpha = shows_alpha,
            .reset = if (default != null) &is_reset else null,
        })).changed;
        try self.widgets.nameColor(context, picker_key, shown);
        if (is_reset) if (default) |reset_argb| return .{ .argb = reset_argb, .is_reset = true };
        if (is_changed) return .{ .argb = color_convert.toArgb(value), .is_reset = false };
        return null;
    }

    /// An ARGB setting's alpha slider and % box, keeping its RGB, in a row the caller opened with `key`.
    fn alphaControls(self: *Bind, context: *ui.Frame, ref: anytype, comptime field: []const u8, key: ui.Key, track_style: ?*const ui.Style) !void {
        const argb: u32 = ref.get(field);
        if (try self.percentSliderSized(context, key, @intCast(argb >> 24), 0, 255, track_style)) |alpha| {
            ref.set(field, (argb & 0x00FFFFFF) | (@as(u32, alpha) << 24));
        }
    }

    /// The box takes `display`'s units and `box_style`'s look, in the caller's row; returns the new value if either changed it.
    fn sliderControls(self: *Bind, context: *ui.Frame, key: ui.Key, value: f32, range: widgets_mod.SliderRange, display: Display, track_style: ?*const ui.Style, box_style: *const ui.Style) !?f64 {
        var slider_value = value;
        var changed: ?f64 = null;
        const moved = if (track_style) |track| try self.widgets.sizedSlider(context, key.indexed(2), &slider_value, range, track) else try self.widgets.slider(context, key.indexed(2), &slider_value, range);
        if (moved) changed = @round(slider_value);
        const shown: f64 = switch (display) {
            .value, .percent => @round(slider_value),
            .percent_of_255 => @round(slider_value / 255.0 * 100.0),
        };
        const unit = switch (display) {
            .value => "",
            .percent, .percent_of_255 => "%",
        };
        const value_typed = try self.unitValueBox(context, key, shown, unit, box_style) orelse return changed;
        const raw: f64 = switch (display) {
            .value, .percent => value_typed,
            .percent_of_255 => value_typed / 100.0 * 255.0,
        };
        return std.math.clamp(raw, range.min, range.max);
    }

    /// A dropdown for a choice that isn't a setting by itself, returning the index picked this frame; `option_labels` isn't empty.
    pub fn indexSelect(self: *Bind, context: *ui.Frame, key: ui.Key, option_labels: []const []const u8, selected_index: usize) !?usize {
        const values = try context.arena().alloc(u32, option_labels.len);
        for (values, 0..) |*value, index| value.* = @intCast(index);
        self.claimRowClickForSelect(context, key);
        // As in dropdown: while closed it follows the caller, whose list may have changed.
        if (context.ui().state.get(.select_input, key.hash())) |state| {
            if (!state.open) state.selected = @intCast(selected_index);
        }
        const response = try context.interact(SelectInput(u32){
            .key = key,
            .labels = option_labels,
            .values = values,
            .initial_selected = @intCast(selected_index),
            .style = try widgets_mod.fittedSelect(context, option_labels),
            .parts = .{ .popup = &style.select_popup },
        });
        try self.widgets.nameSelect(context, key, option_labels[selected_index]);
        const picked = response.selected orelse return null;
        return if (picked.value == selected_index) null else picked.value;
    }

    /// `is_row_only` widens it to widgets.rowSelect's floor.
    fn dropdown(self: *Bind, context: *ui.Frame, ref: anytype, comptime field: []const u8, is_row_only: bool) !void {
        const F = FieldOf(@TypeOf(ref), field);
        const values = comptime std.enums.values(F);
        const english_labels = comptime labels.enumLabels(F);
        const option_labels = try context.arena().alloc([]const u8, english_labels.len);
        for (english_labels, option_labels) |english, *shown| shown.* = lang.text(english);
        const box_key = fieldKey(ref, field).indexed(2);
        self.claimRowClickForSelect(context, box_key);
        const current: u32 = @intCast(std.mem.findScalar(F, values, ref.get(field)) orelse 0);
        // The dropdown keeps its own selection; while closed it follows the setting, which may have changed elsewhere.
        if (context.ui().state.get(.select_input, box_key.hash())) |state| {
            if (!state.open) state.selected = current;
        }
        const response = try context.interact(SelectInput(F){
            .key = box_key,
            .labels = option_labels,
            .values = values,
            .initial_selected = current,
            .style = if (is_row_only) try widgets_mod.rowSelect(context, option_labels) else try widgets_mod.fittedSelect(context, option_labels),
            .parts = .{ .popup = &style.select_popup },
        });
        try self.widgets.nameSelect(context, box_key, option_labels[current]);
        if (response.selected) |selected| ref.set(field, selected.value);
    }

    /// Focuses the box keyed `key` with its `text_length` bytes selected when its row's label was clicked; call before drawing it.
    fn claimRowClick(self: *Bind, context: *ui.Frame, key: ui.Key, text_length: usize) !void {
        if (self.widgets.takeRowClick()) try widgets_mod.focusTextInput(context, key, text_length);
    }

    /// Opens the dropdown keyed `key` when its row's label was clicked; call before drawing it.
    fn claimRowClickForSelect(self: *Bind, context: *ui.Frame, key: ui.Key) void {
        if (!self.widgets.takeRowClick()) return;
        // Drawn every frame, so it has a state by the time its label can be clicked; making one here would skip its initial selection.
        const state = context.ui().state.get(.select_input, key.hash()) orelse return;
        state.open = true;
    }

    fn textState(self: *Bind, key: ui.Key) !*TextState {
        const entry = try self.text_states.getOrPut(self.allocator, key.hash());
        if (!entry.found_existing) entry.value_ptr.* = .{};
        return entry.value_ptr;
    }

    fn syncText(self: *const Bind, state: *TextState, current: []const u8) !void {
        if (std.mem.eql(u8, state.text.items, current)) return;
        state.text.clearRetainingCapacity();
        try state.text.appendSlice(self.allocator, current);
    }
};

/// The key a field's text or number box is drawn with, e.g. to read its caret.
pub fn boxKey(ref: anytype, comptime field: []const u8) ui.Key {
    return fieldKey(ref, field).indexed(2);
}

pub fn rangeOf(comptime T: type, comptime field: []const u8) ?[2]f32 {
    if (!@hasDecl(T, "ranges") or !@hasField(@TypeOf(T.ranges), field)) return null;
    const bounds = @field(T.ranges, field);
    return .{ @as(f32, bounds[0]), @as(f32, bounds[1]) };
}

/// A number input and its unit in one box, outlined while `input_key` has focus; the caller adds both and closes it.
fn openUnitField(context: *ui.Frame, key: ui.Key, input_key: ui.Key, shown_unit: []const u8, number_room: f32) !Rect {
    const is_focused = context.ui().focused(input_key.hash());
    const unit_width = try widgets_mod.textWidth(context, shown_unit, &style.muted_text);
    const width = @max(style.NUMBER_WIDTH, @ceil(number_room + unit_width));
    const field_rect = Rect{ .key = key, .style = try widgets_mod.withWidth(context, if (is_focused) &style.unit_field_focused else &style.unit_field, width) };
    _ = try field_rect.open(context);
    return field_rect;
}

/// A whole-number setting's room fits its widest bound, so a small count's box stays narrow; never more than the usual room.
fn numberRoom(context: *ui.Frame, ref: anytype, comptime field: []const u8, options: NumberOptions) !f32 {
    const F = FieldOf(@TypeOf(ref), field);
    const N = if (@typeInfo(F) == .optional) @typeInfo(F).optional.child else F;
    const T = @typeInfo(@FieldType(@TypeOf(ref), "target")).pointer.child;
    const bounds = comptime rangeOf(T, field) orelse return style.UNIT_FIELD_NUMBER_ROOM;
    if (@typeInfo(N) != .int or options.shows_seconds) return style.UNIT_FIELD_NUMBER_ROOM;
    var widest: f32 = 0;
    for (bounds) |bound| widest = @max(widest, try widgets_mod.textWidth(context, try context.arena().print("{d}", .{bound}), &style.unit_field_input));
    return @min(style.UNIT_FIELD_NUMBER_ROOM, style.UNIT_FIELD_EDGES + widest);
}

/// `unit` translated, or `options.singular_unit` while the setting is 1.
fn shownUnit(ref: anytype, comptime field: []const u8, unit: []const u8, options: NumberOptions) []const u8 {
    const singular = options.singular_unit orelse return lang.text(unit);
    const F = FieldOf(@TypeOf(ref), field);
    const N = if (@typeInfo(F) == .optional) @typeInfo(F).optional.child else F;
    const current: ?N = ref.get(field);
    const value = current orelse return lang.text(unit);
    return lang.text(if (numberTo(N, value) == 1) singular else unit);
}

fn FieldOf(comptime Ref: type, comptime field: []const u8) type {
    return @FieldType(@typeInfo(@FieldType(Ref, "target")).pointer.child, field);
}

/// Null when `field` has no default, so its swatch offers no Reset.
fn defaultOf(comptime Ref: type, comptime field: []const u8) ?@FieldType(@typeInfo(@FieldType(Ref, "target")).pointer.child, field) {
    const T = @typeInfo(@FieldType(Ref, "target")).pointer.child;
    return comptime @typeInfo(T).@"struct".field_attrs[std.meta.fieldIndex(T, field).?].defaultValue(@FieldType(T, field));
}

/// Unique per setting, and per item when the setting is in a list.
fn fieldKey(ref: anytype, comptime field: []const u8) ui.Key {
    const T = @typeInfo(@FieldType(@TypeOf(ref), "target")).pointer.child;
    return ui.Key.str("knots.bind:" ++ @typeName(T) ++ "." ++ field).indexed(ref.index);
}

/// Debug only: the user already sees the mistake, as the box goes back to the old value.
fn logNotANumber(typed: []const u8, err: std.fmt.ParseFloatError) void {
    slog.debug("Kept the previous value: '{s}' isn't a number: {}", .{ typed, err });
}

fn numberTo(comptime F: type, value: F) f64 {
    return switch (@typeInfo(F)) {
        .int => @floatFromInt(value),
        .float => @floatCast(value),
        else => @compileError("not a number setting: " ++ @typeName(F)),
    };
}

/// Saturates at F's bounds; the document's validate clamps to the setting's own range.
fn numberFrom(comptime F: type, value: f64) F {
    return switch (@typeInfo(F)) {
        .int => std.math.lossyCast(F, @round(value)),
        .float => @floatCast(value),
        else => @compileError("not a number setting: " ++ @typeName(F)),
    };
}
