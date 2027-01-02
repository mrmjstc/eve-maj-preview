//! The hotkey field: recording a key combo from the window's own input, showing combos as key caps, and typing them in directly; main thread only.
const std = @import("std");
const ui = @import("ui");
const vk = @import("../../platform/virtual_keys.zig");
const input_state = @import("../../platform/input_state.zig");
const key_capture = @import("../../platform/key_capture.zig");
const config = @import("../../config.zig");
const key_list = @import("../../config/key_list.zig");
const bindings = @import("../../hotkeys/bindings.zig");
const key_names = @import("../../hotkeys/key_names.zig");
const plan = @import("../../hotkeys/plan.zig");
const utf8 = @import("../../util/utf8.zig");
const session_mod = @import("session.zig");
const labels = @import("labels.zig");
const style = @import("style.zig");
const widgets_mod = @import("widgets.zig");
const lang = @import("../../lang/lang.zig");
const log = @import("../../log.zig");

const Rect = ui.component.Rect;
const Text = ui.component.Text;
const Button = ui.component.Button;
const TextInput = ui.component.TextInput;
const Tooltip = ui.component.Tooltip;
const CaptureInput = key_capture.CaptureInput;
const KeyList = key_list.KeyList;
const slog = log.Scoped("dialog_knots");

const SET_KEY = "Set key";
const ADD_KEY = "Add another key";
const RECORDING_PROMPT = "Press keys...";
/// On the badge that removes a combo.
const CROSS = "\u{00D7}";
/// Each combo, and the "or" before it, gets a key indexed from these, clear of the field's other parts.
const COMBO_KEY_BASE = 20;
const OR_KEY_BASE = 30;
/// showKeys draws keys this narrow even in less room, so a plain key like F1 is never left out.
const MIN_KEYS_WIDTH = 48;
/// The cap standing for the keys showKeys leaves out.
const LEFT_OUT_CAP = "\u{2026}";

/// What each combo is set for, named as the window shows it.
pub const Holders = std.array_hash_map.Auto(u32, std.ArrayList([]const u8));

/// A field waiting for a key; the window's input feeds it until something is captured or it's cancelled.
const Recording = struct {
    id: u64,
    /// The combo the capture replaces, or null to add one.
    slot: ?usize,
    /// Set by onInput or onHookCapture; the field applies it on its next frame.
    captured: ?u32 = null,
    /// MOD_* flags held so far, shown in the recording label before the key that completes the combo.
    held: u32 = 0,
    /// Set by the fake Shift release before a Shift+Numpad press.
    is_shift_faked: bool = false,
};

/// How showKeys draws a hotkey in the room it has.
const FittedCombos = struct {
    /// The first of the hotkey's combos, which it borrows; a … cap stands for the rest.
    shown: []const u32,
    keycaps: *const style.Keycaps,
    width: f32,
};

/// What a combo's caps or remove button asked for this frame.
const ComboAction = enum { none, replace, remove };

/// A field being typed into, e.g. "Ctrl+1, 1".
const ManualEdit = struct {
    id: u64,
    /// Owned; freed when the edit ends.
    text: std.ArrayList(u8),
    was_focused: bool = false,
    /// Typed in, and not applied until the box is left.
    is_changed: bool = false,
};

pub const Recorder = struct {
    allocator: std.mem.Allocator,
    /// Borrows the window's.
    session: *session_mod.Session,
    /// Borrows the window's.
    widgets: *widgets_mod.Widgets,
    /// Called when a recording changes outside a frame, so the window redraws to show it.
    on_capture: *const fn () void,
    recording: ?Recording = null,
    /// Combos bound more than once, found by beginFrame; borrows from that frame's arena, so only that frame may read it.
    conflicts: []const u32 = &.{},
    manual: ?ManualEdit = null,
    /// A field changed outside a frame; the frame drawing it asks for one more, since its row measures it a frame late.
    is_layout_stale: bool = false,

    /// Ends a recording or typing still under way.
    pub fn deinit(self: *Recorder) void {
        self.stopRecording();
        self.endManual();
    }

    pub fn isRecording(self: *const Recorder) bool {
        return self.recording != null;
    }

    /// A combo is being typed in, which applies once its box is left.
    pub fn hasUnappliedText(self: *const Recorder) bool {
        const edit = self.manual orelse return false;
        return edit.is_changed;
    }

    /// From the window while a field records; returns whether it consumed the input.
    pub fn onInput(self: *Recorder, input: CaptureInput) bool {
        const recording = if (self.recording) |*active| active else return false;
        switch (input) {
            .key_down => |down| {
                const virtual_key = down.key;
                if (virtual_key == vk.VK_ESCAPE or recording.captured != null) return true;
                if (recording.is_shift_faked and !down.is_extended) {
                    if (vk.numpadForNavigation(virtual_key)) |numpad| {
                        self.capture(numpad, input_state.heldModifiers() | vk.MOD_SHIFT);
                        return true;
                    }
                }
                if (modifierFlag(virtual_key)) |own| {
                    const held = input_state.heldModifiers() | own;
                    // Key repeat sends this again while the modifier is held.
                    if (held != recording.held) {
                        recording.held = held;
                        self.redraw();
                    }
                    return true;
                }
                // Modifier state at keyup only reflects modifiers still held, so the main key is taken here.
                if (vk.keyName(virtual_key) != null) self.capture(virtual_key, input_state.heldModifiers());
                return true;
            },
            .key_up => |up| {
                const virtual_key = up.key;
                if (virtual_key == vk.VK_ESCAPE) {
                    self.stopRecording();
                    self.redraw();
                    return true;
                }
                if (recording.captured == null) {
                    if (up.is_fake_shift) {
                        recording.is_shift_faked = true;
                        return true;
                    }
                    // A modifier released alone is the key itself; the others still held are its modifiers.
                    if (modifierFlag(virtual_key)) |own| self.capture(if (virtual_key == vk.VK_RWIN) vk.VK_LWIN else virtual_key, input_state.heldModifiers() & ~own);
                }
                return true;
            },
            .button_up => |button| {
                if (recording.captured == null) self.capture(button, input_state.heldModifiers());
                return true;
            },
            .wheel => |delta| {
                if (recording.captured == null) self.capture(if (delta > 0) vk.VK_WHEELUP else vk.VK_WHEELDOWN, input_state.heldModifiers());
                return true;
            },
        }
    }

    /// Explains the row opened next, whose fields hold `keys`: with `hint`, in English, or with what else one of them is set for.
    pub fn describeRow(self: *Recorder, context: *ui.Frame, keys: []const KeyList, hint: []const u8) !void {
        for (keys) |list| {
            for (list.slice()) |combo| {
                if (std.mem.findScalar(u32, self.conflicts, combo) != null) return self.widgets.warnRow(try conflictText(self.session, context.arena(), combo));
            }
        }
        if (hint.len > 0) self.widgets.describeRow(hint);
    }

    /// Each combo as key caps joined by "or", each removable on its own, then + to add one, plus a typing button in Advanced Mode.
    /// `ref`: session.Ref's get, set and index.
    pub fn field(self: *Recorder, context: *ui.Frame, ref: anytype, comptime field_name: []const u8) !void {
        // Typed by the setting's struct, so a character's and a group's hotkey at the same index differ.
        const key = ui.Key.str("knots.hotkey:" ++ @typeName(@TypeOf(ref)) ++ "." ++ field_name).indexed(ref.index);
        const id = key.hash();
        var current: KeyList = ref.get(field_name);

        if (self.recording) |recording| {
            if (recording.id == id) {
                if (recording.captured) |combo| {
                    applyCapture(&current, recording.slot, combo);
                    ref.set(field_name, current);
                    self.stopRecording();
                    context.requestRedraw();
                }
            }
        }

        // A click on the row's label does what the + does.
        if (self.widgets.takeRowClick() and !self.isRecordingField(id) and self.manualEditFor(id) == null and current.count < key_list.MAX_KEYS) self.startRecording(context, id, null);

        const is_row_lit = self.widgets.isRowLit();
        const keycaps = if (try self.needsCompact(context, current)) &style.keycaps_compact else &style.keycaps;
        const row = Rect{ .key = key.indexed(1), .style = try withGap(context, &style.hotkey_row, keycaps.size.combo_gap) };
        _ = try row.open(context);
        if (self.manualEditFor(id)) |edit| {
            try self.manualBox(context, edit, ref, field_name, key);
        } else {
            var removed: ?usize = null;
            const shows_remove = is_row_lit or hasComboFocus(context, key, current.count);
            for (current.slice(), 0..) |combo, index| {
                if (index > 0) try orText(context, key.indexed(OR_KEY_BASE + index), keycaps);
                const combo_key = key.indexed(COMBO_KEY_BASE + index);
                if (self.isRecordingSlot(id, index)) {
                    try self.recordingLabel(context, combo_key, keycaps);
                    continue;
                }
                switch (try self.comboControl(context, combo_key, combo, keycaps, shows_remove)) {
                    .none => {},
                    .replace => self.startRecording(context, id, index),
                    .remove => removed = index,
                }
            }
            if (self.isRecordingSlot(id, null)) {
                if (!current.isEmpty()) try orText(context, key.indexed(OR_KEY_BASE), keycaps);
                try self.recordingLabel(context, key.indexed(6), keycaps);
            }
            // The same + throughout, so the row doesn't change under the pointer; a second click cancels.
            if (current.count < key_list.MAX_KEYS) {
                if (try self.addKeyButton(context, key.indexed(7), if (current.isEmpty()) SET_KEY else ADD_KEY, is_row_lit or self.isRecordingField(id))) {
                    if (self.isRecordingField(id)) self.cancelRecording(context) else self.startRecording(context, id, null);
                }
            }
            if (removed) |index| {
                // A recording into a later slot would land on the wrong combo once the rest move up.
                if (self.isRecordingField(id)) self.stopRecording();
                current.remove(index);
                ref.set(field_name, current);
                context.requestRedraw();
            }
        }
        if (self.showsTypingButton()) {
            const is_editing = self.manualEditFor(id) != null;
            const name = try self.widgets.rowAction(context, lang.text("Type Keys"));
            const is_clicked = if (is_editing)
                try widgets_mod.iconButton(context, key.indexed(4), .pencil, name, &style.hotkey_edit_on)
            else
                try widgets_mod.quietIconButton(context, key.indexed(4), .pencil, name, is_row_lit);
            if (is_clicked) {
                if (is_editing) self.commitManual(ref, field_name) else try self.startManual(id, current);
                // The row was drawn before the click switched it, so the box or the keys show from the next frame.
                context.requestRedraw();
            }
        }
        try row.close(context);
    }

    pub fn beginFrame(self: *Recorder, context: *ui.Frame) !void {
        if (self.is_layout_stale) {
            self.is_layout_stale = false;
            context.requestRedraw();
        }
        self.conflicts = try findConflicts(self.session, context.arena());
    }

    /// A combo Windows acts on before the window sees it, like a bare Win press or Alt+Tab, as the keyboard hook reports it.
    pub fn onHookCapture(self: *Recorder, combo: u32) void {
        const recording = if (self.recording) |*active| active else return;
        if (recording.captured == null) self.capture(vk.extractVk(combo), vk.extractModifiers(combo));
    }

    /// Cancels a recording, which suspends every hotkey and, on Windows, takes Win and Alt+Tab from every app; a combo already captured is still applied.
    pub fn onFocusLost(self: *Recorder) void {
        const recording = self.recording orelse return;
        if (recording.captured != null) return;
        self.stopRecording();
        self.redraw();
    }

    /// How wide a field without keys gets while it records one.
    pub fn recordingWidth(self: *Recorder, context: *ui.Frame) !f32 {
        const size = style.keycaps.size;
        const prompt_width = try widgets_mod.textWidth(context, lang.text(RECORDING_PROMPT), &style.hotkey_prompt);
        return try self.fieldWidth(context, .empty, &style.keycaps) + prompt_width + 2 * size.combo_padding_x + size.combo_gap;
    }

    /// How wide the buttons that end a field are together, as it lays them out at full size.
    pub fn buttonsWidth(self: *const Recorder) f32 {
        return if (self.showsTypingButton()) 2 * style.CONTROL_HEIGHT + style.keycaps.size.combo_gap else style.CONTROL_HEIGHT;
    }

    /// Lit while hovered or focused, like a settings row; its remove badge shows then and whenever `shows_remove`, and Delete on its caps removes it too.
    fn comboControl(self: *Recorder, context: *ui.Frame, key: ui.Key, combo: u32, keycaps: *const style.Keycaps, shows_remove: bool) !ComboAction {
        const ui_state = context.ui();
        const caps_key = capsKey(key);
        const remove_key = removeKey(key);
        _ = try ui_state.state.getOrCreate(.measured, ui_state.allocator, key.hash());
        _ = try ui_state.state.getOrCreate(.measured, ui_state.allocator, remove_key.hash());
        const mouse: [2]f32 = .{ @floatCast(ui_state.input.mouse_pos[0]), @floatCast(ui_state.input.mouse_pos[1]) };
        const box = widgets_mod.measuredBox(ui_state, key);
        // The badge overhangs the combo, so the pointer on its overhang still counts.
        const is_hovered = box.contains(mouse) or widgets_mod.measuredBox(ui_state, remove_key).contains(mouse);
        const is_caps_focused = ui_state.focused(caps_key.hash());
        const is_lit = is_hovered or is_caps_focused or ui_state.focused(remove_key.hash());

        const holder = Rect{ .key = key, .style = if (is_lit) &keycaps.combo_lit else &keycaps.combo };
        _ = try holder.open(context);
        const caps = Button{ .key = caps_key, .style = &keycaps.caps };
        const response = try caps.openResponse(context);
        const combo_name = try comboName(context, combo);
        try ui_state.setAccessibilityName(caps_key.hash(), try self.widgets.rowAction(context, combo_name));
        try comboCaps(context, caps_key, combo, keycaps, std.mem.findScalar(u32, self.conflicts, combo) != null);
        try caps.close(context);
        var action: ComboAction = if (response.clicked) .replace else .none;
        // Laid over the combo's top-right corner rather than beside it, so lighting a combo doesn't shift the row.
        if ((is_lit or shows_remove) and box.w() > 0) {
            const badge = try context.arena().create(ui.Style);
            // knots places an absolute child from inside its parent's padding, which a combo has only at its sides.
            badge.* = style.hotkey_remove.with(.{
                .offset = .{ box.w() - keycaps.size.combo_padding_x - style.HOTKEY_REMOVE_SIZE + style.HOTKEY_REMOVE_OVERHANG, -style.HOTKEY_REMOVE_OVERHANG },
            });
            if ((try context.interact(Button{ .key = remove_key, .label = CROSS, .style = badge })).clicked) action = .remove;
            const remove_name = try lang.format(context.arena(), "Remove {name}", .{ .name = combo_name });
            try ui_state.setAccessibilityName(remove_key.hash(), try self.widgets.rowAction(context, remove_name));
        }
        try holder.close(context);
        if (is_caps_focused and ui_state.input.containsKey(.delete)) action = .remove;
        return action;
    }

    /// Whether the combos at full size would overrun the room beside the row's label, so they're drawn compact.
    fn needsCompact(self: *Recorder, context: *ui.Frame, keys: KeyList) !bool {
        const room = try self.widgets.controlsRoom(context) orelse return false;
        return try self.fieldWidth(context, keys, &style.keycaps) > room;
    }

    /// How wide field lays out `keys` with `keycaps`, with its + and, in Advanced Mode, its typing button.
    fn fieldWidth(self: *Recorder, context: *ui.Frame, keys: KeyList, keycaps: *const style.Keycaps) !f32 {
        var width = try combosWidth(context, keys.slice(), keycaps) + 2 * keycaps.size.combo_padding_x * @as(f32, @floatFromInt(keys.count));
        var part_count: usize = @intFromBool(!keys.isEmpty());
        if (keys.count < key_list.MAX_KEYS) {
            width += comptime style.hotkey_add_gap.padding.?.left() + style.CONTROL_HEIGHT;
            part_count += 1;
        }
        if (self.showsTypingButton()) {
            width += style.CONTROL_HEIGHT;
            part_count += 1;
        }
        return width + keycaps.size.combo_gap * @as(f32, @floatFromInt(part_count -| 1));
    }

    /// Simple Mode hides it even with Advanced Mode on.
    fn showsTypingButton(self: *const Recorder) bool {
        const global = self.session.global();
        return global.get("advanced_mode") and !global.get("simple_mode");
    }

    /// Where the combo being recorded will go: a prompt, then the modifiers held so far as they're pressed.
    fn recordingLabel(self: *const Recorder, context: *ui.Frame, key: ui.Key, keycaps: *const style.Keycaps) !void {
        const held = if (self.recording) |recording| recording.held else 0;
        const label = Rect{ .key = key, .style = &keycaps.combo };
        _ = try label.open(context);
        if (held == 0) {
            try context.e(Text{ .selectable = false, .key = key.indexed(1), .content = lang.text(RECORDING_PROMPT), .style = &style.hotkey_prompt });
        } else {
            const part_index = try modifierCaps(context, key, held, keycaps, &keycaps.cap, &keycaps.modifier_text);
            try context.e(Text{ .selectable = false, .key = widgets_mod.partKey(key, .keycap).indexed(part_index), .content = "\u{2026}", .style = &style.hotkey_prompt });
        }
        try label.close(context);
    }

    /// Returns whether the + was clicked; it's drawn quiet until `is_lit`.
    fn addKeyButton(self: *Recorder, context: *ui.Frame, key: ui.Key, tip_text: []const u8, is_lit: bool) !bool {
        const shown = lang.text(tip_text);
        const tip = Tooltip{ .key = key, .content = shown, .style = &style.hotkey_add_gap };
        _ = try tip.open(context);
        // Every hotkey's + has the same tooltip, so its name takes the row's label as well.
        const is_clicked = try widgets_mod.quietIconButton(context, widgets_mod.partKey(key, .wrapped), .add, try self.widgets.rowAction(context, shown), is_lit);
        try tip.close(context);
        return is_clicked;
    }

    /// `ref` has session.Ref's get and set for `field_name`.
    fn manualBox(self: *Recorder, context: *ui.Frame, edit: *ManualEdit, ref: anytype, comptime field_name: []const u8, key: ui.Key) !void {
        const box_key = key.indexed(5);
        const is_focused = context.ui().focused(box_key.hash());
        // Enter, or leaving the box, applies what was typed.
        if ((is_focused and context.ui().input.containsKey(.enter)) or (edit.was_focused and !is_focused)) {
            self.commitManual(ref, field_name);
            context.requestRedraw();
            return;
        }
        edit.was_focused = is_focused;
        const drawn_hash = std.hash.Wyhash.hash(0, edit.text.items);
        try context.e(TextInput{ .key = box_key, .buf = &edit.text, .allocator = self.allocator, .style = &style.hotkey_input });
        if (std.hash.Wyhash.hash(0, edit.text.items) != drawn_hash) edit.is_changed = true;
        try self.widgets.nameControl(context, box_key);
    }

    fn isRecordingField(self: *const Recorder, id: u64) bool {
        const recording = self.recording orelse return false;
        return recording.id == id;
    }

    /// Whether field `id` records into `slot`, null meaning a combo being added.
    fn isRecordingSlot(self: *const Recorder, id: u64, slot: ?usize) bool {
        const recording = self.recording orelse return false;
        if (recording.id != id) return false;
        const recorded = recording.slot orelse return slot == null;
        const asked = slot orelse return false;
        return recorded == asked;
    }

    fn manualEditFor(self: *Recorder, id: u64) ?*ManualEdit {
        const edit = if (self.manual) |*open| open else return null;
        return if (edit.id == id) edit else null;
    }

    fn startManual(self: *Recorder, id: u64, current: KeyList) !void {
        self.stopRecording();
        self.endManual();
        var text: std.Io.Writer.Allocating = .init(self.allocator);
        errdefer text.deinit();
        try writeKeys(&text.writer, current);
        self.manual = .{ .id = id, .text = text.toArrayList() };
    }

    /// Only names the app knows are kept; anything else, or more than a binding holds, leaves the field as it was.
    /// `ref`: as in manualBox.
    fn commitManual(self: *Recorder, ref: anytype, comptime field_name: []const u8) void {
        const edit = self.manual orelse return;
        defer self.endManual();
        // A layout can put one character on two keys, so text left alone mustn't parse back onto the other.
        var unedited: std.Io.Writer.Allocating = .init(self.allocator);
        defer unedited.deinit();
        writeKeys(&unedited.writer, ref.get(field_name)) catch |err| {
            slog.err("Failed to set hotkey: {}", .{err});
            return;
        };
        if (std.mem.eql(u8, edit.text.items, unedited.written())) return;
        var keys: KeyList = .empty;
        var parts = std.mem.splitSequence(u8, edit.text.items, ", ");
        while (parts.next()) |part| {
            const trimmed = std.mem.trim(u8, part, " ");
            if (trimmed.len == 0) continue;
            const combo = key_names.current().parse(trimmed) orelse {
                slog.warn("Failed to set hotkey: '{s}' is not a key the app can bind", .{trimmed});
                return;
            };
            if (!keys.append(combo)) {
                slog.warn("Failed to set hotkey: a hotkey holds at most {d} keys", .{key_list.MAX_KEYS});
                return;
            }
        }
        ref.set(field_name, keys);
    }

    fn endManual(self: *Recorder) void {
        if (self.manual) |*edit| edit.text.deinit(self.allocator);
        self.manual = null;
    }

    fn startRecording(self: *Recorder, context: *ui.Frame, id: u64, slot: ?usize) void {
        self.stopRecording();
        self.endManual();
        self.recording = .{ .id = id, .slot = slot };
        // A bound key is taken system-wide before any window sees it, so recording would never get one otherwise.
        self.session.run(.suspend_hotkeys_for_recording);
        context.requestRedraw();
    }

    fn cancelRecording(self: *Recorder, context: *ui.Frame) void {
        self.stopRecording();
        context.requestRedraw();
    }

    fn stopRecording(self: *Recorder) void {
        if (self.recording == null) return;
        self.recording = null;
        self.session.run(.resume_hotkeys_for_recording);
    }

    fn capture(self: *Recorder, virtual_key: u32, modifiers: u32) void {
        const recording = if (self.recording) |*active| active else return;
        recording.captured = vk.combineKey(virtual_key, modifiers);
        self.redraw();
    }

    fn redraw(self: *Recorder) void {
        self.is_layout_stale = true;
        self.on_capture();
    }
};

/// plan.conflicts in the edited documents; allocated in `arena`.
pub fn findConflicts(session: *session_mod.Session, arena: std.mem.Allocator) ![]const u32 {
    return plan.conflicts(arena, planSettings(session));
}

/// Every hotkey the edited documents register for `combo`, named as the window shows it and joined with ", "; names are made in `arena`.
pub fn writeHolders(session: *session_mod.Session, arena: std.mem.Allocator, writer: *std.Io.Writer, combo: u32) !void {
    const all = try holders(session, arena);
    const names = all.get(combo) orelse return;
    for (names.items, 0..) |name, index| {
        if (index > 0) try writer.writeAll(", ");
        try writer.writeAll(name);
    }
}

/// Every combo the edited documents register; allocated in `arena`.
pub fn holders(session: *session_mod.Session, arena: std.mem.Allocator) !Holders {
    const settings = planSettings(session);
    var planned = try plan.build(arena, settings);
    defer planned.deinit();
    var found: Holders = .empty;
    for (planned.entries.items) |entry| {
        for (entry.keys.slice()) |combo| try addHolders(arena, (try found.getOrPutValue(arena, combo, .empty)).value_ptr, settings, entry.action);
    }
    return found;
}

/// Says what `combo`, one of findConflicts', is set for and that it blocks saving; made in `arena`.
pub fn conflictText(session: *session_mod.Session, arena: std.mem.Allocator, combo: u32) ![]const u8 {
    var key_name: std.Io.Writer.Allocating = .init(arena);
    try writeCombos(&key_name.writer, &.{combo});
    var names: std.Io.Writer.Allocating = .init(arena);
    try writeHolders(session, arena, &names.writer, combo);
    return lang.format(arena, "{key} is used by {holders}, so changes can't be saved until one is changed.", .{ .key = key_name.written(), .holders = names.written() });
}

/// Combos as key_names writes them, e.g. "Ctrl+1, 1".
pub fn writeKeys(writer: *std.Io.Writer, keys: KeyList) !void {
    try writeCombos(writer, keys.slice());
}

pub fn writeCombos(writer: *std.Io.Writer, combos: []const u32) !void {
    for (combos, 0..) |combo, index| {
        if (index > 0) try writer.writeAll(", ");
        try key_names.current().write(writer, combo);
    }
}

/// `combo`'s caps, read-only, e.g. the settings search's shortcut in its box.
pub fn showCombo(context: *ui.Frame, key: ui.Key, combo: u32, keycaps: *const style.Keycaps) !void {
    const holder = Rect{ .key = key, .style = &keycaps.combo };
    _ = try holder.open(context);
    try comboCaps(context, key.indexed(1), combo, keycaps, false);
    try holder.close(context);
}

/// The least room showKeys needs to show all of `keys`.
pub fn compactWidth(context: *ui.Frame, keys: KeyList) !f32 {
    return combosWidth(context, keys.slice(), &style.keycaps_compact);
}

/// How wide showKeys draws `keys` in `room`.
pub fn shownWidth(context: *ui.Frame, keys: KeyList, room: f32) !f32 {
    return (try fittedCombos(context, keys.slice(), room)).width;
}

/// Read-only caps after a row's name; returns their width.
/// `conflicts`: findConflicts', drawn as clashing.
/// `room`: caps wider than it are drawn compact, and keys still past it make way for a … cap whose tooltip names them all.
pub fn showKeys(context: *ui.Frame, key: ui.Key, keys: KeyList, conflicts: []const u32, room: f32) !f32 {
    const fitted = try fittedCombos(context, keys.slice(), room);
    const keycaps = fitted.keycaps;
    const holder = Rect{ .key = key, .style = try withGap(context, &style.roster_keys, keycaps.size.combo_gap) };
    _ = try holder.open(context);
    for (fitted.shown, 0..) |combo, index| {
        if (index > 0) try orText(context, key.indexed(OR_KEY_BASE + index), keycaps);
        const caps = Rect{ .key = key.indexed(COMBO_KEY_BASE + index), .style = &keycaps.caps };
        _ = try caps.open(context);
        try comboCaps(context, caps.key, combo, keycaps, std.mem.findScalar(u32, conflicts, combo) != null);
        try caps.close(context);
    }
    if (fitted.shown.len < keys.count) {
        var names: std.Io.Writer.Allocating = .init(context.arena());
        try writeKeys(&names.writer, keys);
        const tip = Tooltip{ .key = key.indexed(1), .content = names.written() };
        _ = try tip.open(context);
        try cap(context, widgets_mod.partKey(tip.key, .keycap), LEFT_OUT_CAP, &keycaps.cap, &keycaps.modifier_text);
        try tip.close(context);
    }
    try holder.close(context);
    return fitted.width;
}

fn fittedCombos(context: *ui.Frame, combos: []const u32, room: f32) !FittedCombos {
    var shown = combos;
    const keycaps = if (try combosWidth(context, shown, &style.keycaps) <= room) &style.keycaps else &style.keycaps_compact;
    var width = try combosWidth(context, shown, keycaps);
    while (shown.len > 0 and width > @max(room, MIN_KEYS_WIDTH)) {
        shown = shown[0 .. shown.len - 1];
        width = try capWidth(context, LEFT_OUT_CAP, keycaps);
        if (shown.len > 0) width += try combosWidth(context, shown, keycaps) + keycaps.size.combo_gap;
    }
    return .{ .shown = shown, .keycaps = keycaps, .width = width };
}

fn planSettings(session: *session_mod.Session) plan.Settings {
    const profile = session.profile().target;
    return .{
        .characters = profile.characters.items,
        .groups = profile.hotkey_groups.items,
        .hotkeys = &profile.hotkeys,
        .global = session.global().target,
    };
}

/// One name, or one for each character or group sharing the hotkey.
fn addHolders(arena: std.mem.Allocator, names: *std.ArrayList([]const u8), settings: plan.Settings, action: bindings.HotkeyAction) !void {
    switch (action) {
        .activate_character => |sharers| for (sharers.character_indices) |index| {
            try names.append(arena, try lang.format(arena, "Character '{name}'", .{ .name = settings.characters[index].name }));
        },
        .cycle_group => |chain| for (chain.group_indices) |index| {
            const label = if (chain.is_forward) "Group '{name}' (forward)" else "Group '{name}' (backward)";
            try names.append(arena, try lang.format(arena, label, .{ .name = settings.groups[index].name }));
        },
        .assign_group => |target| try names.append(arena, try lang.format(arena, "Group '{name}' (assign)", .{ .name = settings.groups[target.group_index].name })),
        .minimize_group => |target| try names.append(arena, try lang.format(arena, "Group '{name}' (minimize)", .{ .name = settings.groups[target.group_index].name })),
        .close_group => |target| try names.append(arena, try lang.format(arena, "Group '{name}' (close)", .{ .name = settings.groups[target.group_index].name })),
        .switch_to_profile => |target| {
            const profile_name = settings.global.profile_switch_hotkeys.items[target.profile_index].target_profile;
            try names.append(arena, try lang.format(arena, "Switch to: {name}", .{ .name = config.profileDisplayName(profile_name) }));
        },
        .activate_app => |target| try names.append(arena, try lang.format(arena, "App '{name}'", .{ .name = settings.global.app_hotkeys.items[target.app_index].executable_name })),
        .open_url => |target| try names.append(arena, try lang.format(arena, "URL '{url}'", .{ .url = settings.global.url_hotkeys.items[target.url_index].url })),
        inline else => |_, tag| try names.append(arena, try fixedName(arena, comptime labels.hotkeyLabel(bindings.fieldFor(tag)))),
    }
}

/// A pair's half is told apart by its direction.
fn fixedName(arena: std.mem.Allocator, label: labels.HotkeyLabel) ![]const u8 {
    const action = lang.text(label.text);
    return switch (label.half) {
        .none => action,
        .back => lang.format(arena, "{action} (backward)", .{ .action = action }),
        .forward => lang.format(arena, "{action} (forward)", .{ .action = action }),
    };
}

fn capsKey(combo_key: ui.Key) ui.Key {
    return combo_key.indexed(1);
}

fn removeKey(combo_key: ui.Key) ui.Key {
    return combo_key.indexed(2);
}

/// Whether any of the field's `count` combos, keyed under `key` as field draws them, has keyboard focus.
fn hasComboFocus(context: *ui.Frame, key: ui.Key, count: usize) bool {
    const ui_state = context.ui();
    for (0..count) |index| {
        const combo_key = key.indexed(COMBO_KEY_BASE + index);
        if (ui_state.focused(capsKey(combo_key).hash()) or ui_state.focused(removeKey(combo_key).hash())) return true;
    }
    return false;
}

/// Red while `is_conflict`, since the combo has no box of its own to mark it.
fn comboCaps(context: *ui.Frame, key: ui.Key, combo: u32, keycaps: *const style.Keycaps, is_conflict: bool) !void {
    const cap_style = if (is_conflict) &keycaps.cap_conflict else &keycaps.cap;
    const modifier_text = if (is_conflict) &keycaps.conflict_text else &keycaps.modifier_text;
    const key_text = if (is_conflict) &keycaps.conflict_text else &keycaps.text;
    const part_index = try modifierCaps(context, key, vk.extractModifiers(combo), keycaps, cap_style, modifier_text);
    try cap(context, widgets_mod.partKey(key, .keycap).indexed(part_index), try keyCapName(context, combo), cap_style, key_text);
}

/// A cap and a + for each of `modifiers`' MOD_* flags; returns how many parts it keyed, so what follows takes the next.
fn modifierCaps(context: *ui.Frame, key: ui.Key, modifiers: u32, keycaps: *const style.Keycaps, cap_style: *const ui.Style, text_style: *const ui.Style) !usize {
    var part_index: usize = 0;
    for (vk.MODIFIER_NAMES) |modifier| {
        if (modifiers & modifier.flag == 0) continue;
        try cap(context, widgets_mod.partKey(key, .keycap).indexed(part_index), key_names.current().modifier(modifier.name), cap_style, text_style);
        try context.e(Text{ .selectable = false, .key = widgets_mod.partKey(key, .keycap).indexed(part_index + 1), .content = "+", .style = &keycaps.plus });
        part_index += 2;
    }
    return part_index;
}

/// `combos`' caps with an "or" between each two, without the padding a combo that can be edited has.
fn combosWidth(context: *ui.Frame, combos: []const u32, keycaps: *const style.Keycaps) !f32 {
    var width: f32 = 0;
    for (combos, 0..) |combo, index| {
        if (index > 0) width += try widgets_mod.textWidth(context, lang.text("or"), &keycaps.@"or") + 2 * keycaps.size.combo_gap;
        width += try comboWidth(context, combo, keycaps);
    }
    return width;
}

fn comboWidth(context: *ui.Frame, combo: u32, keycaps: *const style.Keycaps) !f32 {
    const modifiers = vk.extractModifiers(combo);
    var width = try capWidth(context, try keyCapName(context, combo), keycaps);
    var part_count: usize = 1;
    for (vk.MODIFIER_NAMES) |modifier| {
        if (modifiers & modifier.flag == 0) continue;
        width += try capWidth(context, key_names.current().modifier(modifier.name), keycaps) + try widgets_mod.textWidth(context, "+", &keycaps.plus);
        part_count += 2;
    }
    return width + keycaps.size.gap * @as(f32, @floatFromInt(part_count - 1));
}

/// The border takes no room, since knots draws it over the padding.
fn capWidth(context: *ui.Frame, name: []const u8, keycaps: *const style.Keycaps) !f32 {
    const text_width = try widgets_mod.textWidth(context, try capText(context, name), &keycaps.text);
    return text_width + 2 * keycaps.size.cap_padding_x;
}

/// `combo` as text, e.g. "Ctrl+1", made in the frame's arena.
fn comboName(context: *ui.Frame, combo: u32) ![]const u8 {
    var name: std.Io.Writer.Allocating = .init(context.arena());
    try key_names.current().write(&name.writer, combo);
    return name.written();
}

/// `combo`'s key as key_names calls it; a key without a name is written as hex, made in the frame's arena.
fn keyCapName(context: *ui.Frame, combo: u32) ![]const u8 {
    const virtual_key = vk.extractVk(combo);
    var buffer: [vk.DISPLAY_CHARACTER_SIZE]u8 = undefined;
    const name = key_names.current().key(virtual_key, &buffer) orelse return context.arena().print("VK{X}", .{virtual_key});
    return context.arena().dupe(u8, name);
}

/// `name` in capitals, made in the frame's arena.
fn capText(context: *ui.Frame, name: []const u8) ![]const u8 {
    return utf8.upperCase(name, try context.arena().alloc(u8, name.len));
}

fn orText(context: *ui.Frame, key: ui.Key, keycaps: *const style.Keycaps) !void {
    try context.e(Text{ .selectable = false, .key = key, .content = lang.text("or"), .style = &keycaps.@"or" });
}

/// Replaces `slot`'s combo, or adds one when it's null.
fn applyCapture(keys: *KeyList, slot: ?usize, combo: u32) void {
    if (slot) |index| {
        // The list may have shrunk while recording, e.g. on a profile switch; the key is then added instead.
        if (index < keys.count) return keys.replace(index, combo);
    }
    if (!keys.append(combo)) slog.warn("Failed to add hotkey: a hotkey holds at most {d} keys", .{key_list.MAX_KEYS});
}

fn cap(context: *ui.Frame, key: ui.Key, name: []const u8, cap_style: *const ui.Style, text_style: *const ui.Style) !void {
    try context.e(.{
        Rect{ .key = key, .style = cap_style },
        .{Text{ .selectable = false, .key = key.indexed(1), .content = try capText(context, name), .style = text_style }},
    });
}

/// `base` unchanged when it already has `gap`, else a copy made in the frame's arena.
fn withGap(context: *ui.Frame, base: *const ui.Style, gap: f32) !*const ui.Style {
    if (base.gap) |current| {
        if (current == gap) return base;
    }
    const gapped = try context.arena().create(ui.Style);
    gapped.* = base.with(.{ .gap = gap });
    return gapped;
}

fn modifierFlag(virtual_key: u32) ?u32 {
    return switch (virtual_key) {
        vk.VK_CONTROL => vk.MOD_CONTROL,
        vk.VK_MENU => vk.MOD_ALT,
        vk.VK_SHIFT => vk.MOD_SHIFT,
        vk.VK_LWIN, vk.VK_RWIN => vk.MOD_WIN,
        else => null,
    };
}
