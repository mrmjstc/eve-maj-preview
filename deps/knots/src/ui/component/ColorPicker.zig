const std = @import("std");

const Button = @import("Button.zig");
const Frame = @import("../root.zig").Frame;
const Element = @import("layout").Element;
const ui_mod = @import("../root.zig");
const placePopup = @import("popup.zig").place;

const Color = ui_mod.Color;
const Decoration = ui_mod.Decoration;
const Key = ui_mod.Key;
const Radius = ui_mod.Radius;
const State = ui_mod.State;
const Style = ui_mod.Style;
const UI = ui_mod.UI;

value: *Color,
key: Key,
/// The trigger; also styles the hex field in the popup.
style: *const Style = &.{},
parts: Parts = .{},
/// EVE-Maj patch: off, the trigger is just the swatch, with no hex beside it.
show_hex: bool = true,
/// EVE-Maj patch: off, the popup has no alpha strip, the hex has no alpha, and picked colours are opaque.
show_alpha: bool = true,
/// EVE-Maj patch: on, the swatch is struck through, showing `value` is only a fallback.
is_unset: bool = false,
/// EVE-Maj patch: on, the swatch shows a hue sweep instead of `value`, marking a picker for any colour.
show_rainbow: bool = false,
/// EVE-Maj patch: set, the popup ends with a Reset button, disabled while `is_unset`; clicking it sets this true and closes the popup.
reset: ?*bool = null,
/// EVE-Maj patch: the Reset button's text, so a translated app can pass its own.
reset_label: []const u8 = "Reset",

pub const Parts = struct {
    /// Fixed `width` / `height` size the color swatch.
    swatch: *const Style = &.{},
    /// A fixed `width` sets the popup width.
    popup: *const Style = &.{},
    /// Saturation/value area; a fixed `height` sizes it.
    area: *const Style = &.{},
    /// Hue and alpha strips; a fixed `height` sizes them.
    strip: *const Style = &.{},
    /// EVE-Maj patch: the Reset button and its label.
    reset: *const Style = &.{},
    reset_label: *const Style = &.{},
};

pub const base = struct {
    pub const root: Style = .{
        .width = .fixed(180),
        .direction = .row,
        .@"align" = .center,
        .gap = 8,
        .padding = .xy(8, 4),
        .background = .muted,
        .radius = .sm,
        .border_width = .all(1),
        .border_color = .toned,
        .focus = &.{ .background = .elevated, .border_color = .accent },
        .open = &.{ .background = .elevated, .border_color = .accent },
    };
    /// EVE-Maj patch: the radius is the swatch's own, so a `parts.swatch` can set it.
    pub const swatch: Style = .{ .width = .fixed(18), .height = .fixed(18), .radius = .{ .fixed = 3 } };
    pub const popup: Style = .{
        .width = .fixed(240),
        .direction = .column,
        .padding = .all(10),
        .gap = 8,
        .overflow = .scroll_y,
        .layer = .dropdown,
        .background = .elevated,
        .radius = .md,
        .border_width = .all(1),
        .border_color = .toned,
    };
    pub const area: Style = .{ .width = .grow(), .height = .fixed(150) };
    pub const strip: Style = .{ .width = .grow(), .height = .fixed(16) };
    /// EVE-Maj patch: empty, since the Reset button takes Button's look and `parts.reset`/`parts.reset_label` only layer over it.
    pub const reset: Style = .{};
    pub const reset_label: Style = .{};
};

/// Resolved geometry shared by the trigger and the popup.
const Metrics = struct {
    swatch_w: f32,
    swatch_h: f32,
    swatch_radius: Radius,
    popup_w: f32,
    inner_w: f32,
    area_h: f32,
    strip_h: f32,
};

fn fixedOr(axis: Element.sizing.Axis, fallback: f32) f32 {
    return if (axis.kind == .fixed) axis.value else fallback;
}

fn metrics(self: *const ColorPicker, ui: *UI) Metrics {
    const content = ui.parentContent();
    const theme = &ui.theme;
    const swatch = Style.resolve(.{ .base = &base.swatch, .user = self.parts.swatch }, .{}, &content, theme);
    const popup = Style.resolve(.{ .base = &base.popup, .user = self.parts.popup }, .{}, &content, theme);
    const area = Style.resolve(.{ .base = &base.area, .user = self.parts.area }, .{}, &content, theme);
    const strip = Style.resolve(.{ .base = &base.strip, .user = self.parts.strip }, .{}, &content, theme);
    const popup_w = fixedOr(popup.layout.width, 240);
    return .{
        .swatch_w = fixedOr(swatch.layout.width, 18),
        .swatch_h = fixedOr(swatch.layout.height, 18),
        .swatch_radius = swatch.surface.corner_radius,
        .popup_w = popup_w,
        .inner_w = @max(0, popup_w - popup.layout.padding.left() - popup.layout.padding.right()),
        .area_h = fixedOr(area.layout.height, 150),
        .strip_h = fixedOr(strip.layout.height, 16),
    };
}

const ColorPicker = @This();

pub const Response = struct {
    id: Element.Id,
    changed: bool,
};

const SWATCH_INDEX: usize = 1;
const TEXT_INDEX: usize = 2;
const POPUP_INDEX: usize = 3;
const SV_INDEX: usize = 4;
const HUE_INDEX: usize = 5;
const ALPHA_INDEX: usize = 6;
const PREVIEW_INDEX: usize = 7;
const HEX_INDEX: usize = 8;
const RESET_INDEX: usize = 9;

pub fn open(self: *const ColorPicker, frame: *Frame) !Element.Id {
    const ui = frame.ui();
    const id = self.key.hash();
    const s = try ui.state.getOrCreate(.color_picker, ui.allocator, id);

    syncStateFromColor(s, self.value.*);

    if (ui.leftPressed(id, .exact)) {
        s.open = !s.open;
        s.editing_hex = false;
        if (s.open) {
            s.original_color = self.value.value;
            s.has_original = true;
        } else {
            s.has_original = false;
        }
    }

    if (s.open) {
        try handlePickerInput(self, frame, s);
        if (ui.input.mouseButton(.left).pressed and !self.isPointerInside(frame, s)) {
            s.open = false;
            s.editing_hex = false;
            s.has_original = false;
        }
    }

    const m = self.metrics(ui);
    const root = ui.resolveStyle(id, .{ .base = &base.root, .user = self.style }, ui.states(id, .{ .open = s.open }), null);
    var config = root.element(.{ .interactive = true });
    // EVE-Maj patch: with no hex, the trigger only needs room for the swatch inside its own padding.
    config.height.min = if (self.show_hex)
        @max(config.height.min, @max(m.swatch_h + 8, try ui.lineHeight(root.content.font_size, root.content.font) + 8))
    else
        @max(config.height.min, m.swatch_h + config.padding.top() + config.padding.bottom());
    return try ui.openResolved(self.key, &root, config, null);
}

pub fn interact(self: *const ColorPicker, frame: *Frame) !Response {
    const previous = self.value.*;
    const id = try self.open(frame);
    try self.close(frame);
    return .{
        .id = id,
        .changed = !std.meta.eql(previous, self.value.*),
    };
}

pub fn close(self: *const ColorPicker, frame: *Frame) !void {
    const ui = frame.ui();
    const id = self.key.hash();
    const s = try ui.state.getOrCreate(.color_picker, ui.allocator, id);
    const content = ui.contents.items[ui.currentSlot()];
    const m = self.metrics(ui);

    var swatch_cmds: std.ArrayList(Decoration.DrawCmd) = .empty;
    const arena = frame.arena();
    if (self.show_rainbow) {
        try appendHueSweep(&swatch_cmds, arena, m.swatch_w, m.swatch_h, m.swatch_radius.value[0]);
    } else {
        // EVE-Maj patch: an opaque colour covers the board, so it's only drawn under a translucent one.
        if (self.value.value[3] < 1) try appendCheckerboard(&swatch_cmds, arena, m.swatch_w, m.swatch_h, 6, m.swatch_radius.value[0]);
        try swatch_cmds.append(arena, .{ .fill_rect = .{
            .x = 0,
            .y = 0,
            .w = m.swatch_w,
            .h = m.swatch_h,
            .color = self.value.value,
            .corner_radius = m.swatch_radius,
        } });
    }
    // EVE-Maj patch: with no hex, the trigger's own border frames the swatch, so it has no outline of its own.
    if (self.show_hex) try swatch_cmds.append(arena, .{ .stroke_rect = .{
        .x = 0.5,
        .y = 0.5,
        .w = m.swatch_w - 1,
        .h = m.swatch_h - 1,
        .color = .{ 0, 0, 0, 0.35 },
        .corner_radius = m.swatch_radius.shrink(0.5),
        .thickness = 1,
    } });
    // EVE-Maj patch: an unset colour is struck through in grey, dark under light so it shows on any fallback.
    if (self.is_unset) {
        const inset: f32 = 4;
        const from: [2]f32 = .{ inset, m.swatch_h - inset };
        const to: [2]f32 = .{ m.swatch_w - inset, inset };
        try swatch_cmds.append(arena, .{ .line = .{ .from = from, .to = to, .color = .{ 0, 0, 0, 0.6 }, .thickness = 3 } });
        try swatch_cmds.append(arena, .{ .line = .{ .from = from, .to = to, .color = .{ 0.85, 0.86, 0.88, 1 }, .thickness = 1.5 } });
    }
    _ = try ui.open(self.key.indexed(SWATCH_INDEX), .{
        .width = .fixed(m.swatch_w),
        .height = .fixed(m.swatch_h),
    }, .{ .canvas = .{ .cmds = swatch_cmds.items } });
    ui.close();

    if (self.show_hex) {
        const hex = try formatHexAlloc(frame.arena(), self.value.*, self.show_alpha);
        var deco = try ui.textDecoration(hex, content.font_size, content.font, false);
        deco.text.color = content.foreground;
        _ = try ui.open(self.key.indexed(TEXT_INDEX), .{ .width = .fit(), .height = .fit() }, deco);
        ui.close();
    }

    ui.close();

    if (s.open) try self.renderPopover(frame, s, &content, m);
}

fn handlePickerInput(self: *const ColorPicker, frame: *Frame, s: *State.ColorPicker) !void {
    const ui = frame.ui();
    const sv_id = self.key.indexed(SV_INDEX).hash();
    const hue_id = self.key.indexed(HUE_INDEX).hash();
    const alpha_id = self.key.indexed(ALPHA_INDEX).hash();
    const hex_id = self.key.indexed(HEX_INDEX).hash();

    if (ui.pressing(sv_id) and ui.input.mouseButton(.left).down) {
        if (ui.state.get(.measured, sv_id)) |m| {
            const p = pointInBox(m, ui.input.mouse_pos);
            s.saturation = p[0];
            s.value = 1.0 - p[1];
            try setColorFromState(self, frame, s);
        }
    }

    if (ui.pressing(hue_id) and ui.input.mouseButton(.left).down) {
        if (ui.state.get(.measured, hue_id)) |m| {
            s.hue = pointInBox(m, ui.input.mouse_pos)[0];
            try setColorFromState(self, frame, s);
        }
    }

    if (ui.pressing(alpha_id) and ui.input.mouseButton(.left).down) {
        if (ui.state.get(.measured, alpha_id)) |m| {
            s.alpha = pointInBox(m, ui.input.mouse_pos)[0];
            try setColorFromState(self, frame, s);
        }
    }

    const hex_focused = ui.focused(hex_id);
    if (hex_focused and !s.editing_hex) {
        var buf: [10]u8 = undefined;
        const hex = formatHex(&buf, self.value.*, true);
        @memcpy(s.hex_buf[0..hex.len], hex);
        s.hex_len = @intCast(hex.len);
        s.editing_hex = true;
    } else if (!hex_focused and s.editing_hex) {
        try commitHexInput(self, frame, s, true);
        s.editing_hex = false;
    }

    if (hex_focused) {
        var changed = false;
        var commit = false;
        for (ui.input.events) |event| switch (event) {
            .text => |typed| {
                if (!typed.isTyping()) continue;
                const view = std.unicode.Utf8View.init(typed.text) catch continue;
                var it = view.iterator();
                while (it.nextCodepoint()) |ch| {
                    if (s.hex_len >= @as(u32, s.hex_buf.len)) continue;

                    const c: u8 = switch (ch) {
                        '#' => '#',
                        '0'...'9' => @intCast(ch),
                        'a'...'f' => @as(u8, @intCast(ch)) - 'a' + 'A',
                        'A'...'F' => @intCast(ch),
                        else => continue,
                    };

                    if (c == '#' and s.hex_len != 0) continue;
                    if (s.hex_len == 0 and c != '#') s.hex_buf[s.hex_len] = '#';
                    if (s.hex_len == 0 and c != '#') s.hex_len += 1;
                    if (s.hex_len < @as(u32, s.hex_buf.len)) {
                        s.hex_buf[s.hex_len] = c;
                        s.hex_len += 1;
                        changed = true;
                    }
                }
            },
            .key => |key| {
                if (key.action == .release) continue;
                switch (key.key) {
                    .backspace => if (s.hex_len > 0) {
                        s.hex_len -= 1;
                        changed = true;
                    },
                    .delete => {
                        s.hex_len = 0;
                        changed = true;
                    },
                    .enter => commit = true,
                    .escape => {
                        s.editing_hex = false;
                        var buf: [10]u8 = undefined;
                        const hex = formatHex(&buf, self.value.*, true);
                        @memcpy(s.hex_buf[0..hex.len], hex);
                        s.hex_len = @intCast(hex.len);
                    },
                    else => {},
                }
            },
        };

        if (changed) try commitHexInput(self, frame, s, false);
        if (commit) try commitHexInput(self, frame, s, true);
        ui.input.consumeKeyboard();
    }
}

fn commitHexInput(self: *const ColorPicker, frame: *Frame, s: *State.ColorPicker, allow_shorthand: bool) !void {
    const hex = s.hex_buf[0..s.hex_len];
    if (!isCommittableHexLen(hex, allow_shorthand)) return;
    if (Color.hex(hex)) |color| try setColor(self, frame, s, color) else |_| {}
}

fn isCommittableHexLen(hex: []const u8, allow_shorthand: bool) bool {
    if (hex.len == 0) return false;
    const len = if (hex[0] == '#') hex.len - 1 else hex.len;
    return len == 6 or len == 8 or (allow_shorthand and (len == 3 or len == 4));
}

fn renderPopover(self: *const ColorPicker, frame: *Frame, s: *State.ColorPicker, parent: *const Style.Content, m: Metrics) !void {
    const ui = frame.ui();
    const popup_id = self.key.indexed(POPUP_INDEX).hash();

    const line_h = try ui.lineHeight(parent.font_size, parent.font);
    // EVE-Maj patch: one strip without alpha, and the Reset button adds a line and its padding.
    const strip_count: f32 = if (self.show_alpha) 2 else 1;
    const reset_h: f32 = if (self.reset != null) line_h + 20 else 0;
    const popup_h = m.area_h + m.strip_h * strip_count + line_h + 76 + reset_h;
    const p = placePopup(s.viewport_box, s.anchor_box, m.popup_w, popup_h);

    _ = try ui.state.getOrCreate(.measured, ui.allocator, popup_id);
    const popup = ui.resolveStyle(popup_id, .{ .base = &base.popup, .user = self.parts.popup }, .{}, parent);
    var config = popup.element(.{ .interactive = true });
    config.width = .fixed(p.width);
    config.height = .{ .kind = .fit, .max = p.max_height };
    _ = try ui.openResolved(self.key.indexed(POPUP_INDEX), &popup, config, .{ p.x, p.y });

    try self.renderSvControl(frame, s, m);
    try self.renderHueControl(frame, s, m);
    if (self.show_alpha) try self.renderAlphaControl(frame, s, m);
    try self.renderPreview(frame, s, m);
    try self.renderHexField(frame, s);
    // EVE-Maj patch: a Reset button that hands the click back through `reset`.
    if (self.reset) |reset| {
        if ((try (Button{
            .key = self.key.indexed(RESET_INDEX),
            .label = self.reset_label,
            .disabled = self.is_unset,
            .style = self.parts.reset,
            .parts = .{ .label = self.parts.reset_label },
        }).interact(frame)).clicked) {
            reset.* = true;
            s.open = false;
            s.editing_hex = false;
            s.has_original = false;
        }
    }

    ui.close();
}

fn isPointerInside(self: *const ColorPicker, frame: *Frame, s: *const State.ColorPicker) bool {
    const ui = frame.ui();
    const p = .{ @as(f32, @floatCast(ui.input.mouse_pos[0])), @as(f32, @floatCast(ui.input.mouse_pos[1])) };
    if (s.anchor_box.contains(p)) return true;

    const popup_id = self.key.indexed(POPUP_INDEX).hash();
    if (ui.state.get(.measured, popup_id)) |m| {
        if (m.box.contains(p)) return true;
    }

    return false;
}

fn renderSvControl(self: *const ColorPicker, frame: *Frame, s: *State.ColorPicker, m: Metrics) !void {
    const ui = frame.ui();
    const id = self.key.indexed(SV_INDEX).hash();
    _ = try ui.state.getOrCreate(.measured, ui.allocator, id);

    var cmds: std.ArrayList(Decoration.DrawCmd) = .empty;
    const arena = frame.arena();
    const w = m.inner_w;
    const h = m.area_h;
    const hue_color = hsvToLinearColor(s.hue, 1, 1, 1);
    const marker_x = s.saturation * w;
    const marker_y = (1.0 - s.value) * h;

    try cmds.append(arena, .{ .fill_rect = .{
        .x = 0,
        .y = 0,
        .w = w,
        .h = h,
        .color = hue_color.value,
        .corner_radius = .all(4),
    } });
    try cmds.append(arena, .{ .fill_rect_gradient = .{
        .x = 0,
        .y = 0,
        .w = w,
        .h = h,
        .colors = .{
            .{ 1, 1, 1, 1 },
            .{ 1, 1, 1, 0 },
            .{ 1, 1, 1, 0 },
            .{ 1, 1, 1, 1 },
        },
        .corner_radius = .all(4),
    } });
    try cmds.append(arena, .{ .fill_rect_gradient = .{
        .x = 0,
        .y = 0,
        .w = w,
        .h = h,
        .colors = .{
            .{ 0, 0, 0, 0 },
            .{ 0, 0, 0, 0 },
            .{ 0, 0, 0, 1 },
            .{ 0, 0, 0, 1 },
        },
        .corner_radius = .all(4),
    } });
    try cmds.append(arena, .{ .stroke_rect = .{ .x = 0.5, .y = 0.5, .w = w - 1, .h = h - 1, .color = .{ 0, 0, 0, 0.35 }, .corner_radius = .all(3.5) } });
    try cmds.append(arena, .{ .stroke_circle = .{ .cx = marker_x, .cy = marker_y, .radius = 6, .color = .{ 1, 1, 1, 1 }, .thickness = 2 } });
    try cmds.append(arena, .{ .stroke_circle = .{ .cx = marker_x, .cy = marker_y, .radius = 7, .color = .{ 0, 0, 0, 0.65 }, .thickness = 1 } });

    _ = try ui.open(self.key.indexed(SV_INDEX), .{
        .width = .grow(),
        .height = .fixed(h),
        .interactive = true,
    }, .{ .canvas = .{ .cmds = cmds.items } });
    ui.close();
}

/// EVE-Maj patch: the hue strip's six bands across a `w` by `h` swatch, its outer corners rounded by up to `radius`.
fn appendHueSweep(cmds: *std.ArrayList(Decoration.DrawCmd), arena: std.mem.Allocator, w: f32, h: f32, radius: f32) !void {
    const segment_w = w / 6.0;
    const r = @min(radius, segment_w / 2);
    for (0..6) |i| {
        const x = @as(f32, @floatFromInt(i)) * segment_w;
        const c0 = hsvToLinearColor(@as(f32, @floatFromInt(i)) / 6.0, 1, 1, 1).value;
        const c1 = hsvToLinearColor(@as(f32, @floatFromInt(i + 1)) / 6.0, 1, 1, 1).value;
        try cmds.append(arena, .{ .fill_rect_gradient = .{
            .x = x,
            .y = 0,
            .w = if (i == 5) w - x else segment_w,
            .h = h,
            .colors = .{ c0, c1, c1, c0 },
            .corner_radius = if (i == 0) Radius.corners(r, 0, 0, r) else if (i == 5) Radius.corners(0, r, r, 0) else .zero,
        } });
    }
}

fn renderHueControl(self: *const ColorPicker, frame: *Frame, s: *State.ColorPicker, m: Metrics) !void {
    const ui = frame.ui();
    const id = self.key.indexed(HUE_INDEX).hash();
    _ = try ui.state.getOrCreate(.measured, ui.allocator, id);

    var cmds: std.ArrayList(Decoration.DrawCmd) = .empty;
    const arena = frame.arena();
    const w = m.inner_w;
    const h = m.strip_h;
    const segment_w = w / 6.0;

    for (0..6) |i| {
        const x = @as(f32, @floatFromInt(i)) * segment_w;
        const c0 = hsvToLinearColor(@as(f32, @floatFromInt(i)) / 6.0, 1, 1, 1).value;
        const c1 = hsvToLinearColor(@as(f32, @floatFromInt(i + 1)) / 6.0, 1, 1, 1).value;
        try cmds.append(arena, .{ .fill_rect_gradient = .{
            .x = x,
            .y = 0,
            .w = if (i == 5) w - x else segment_w,
            .h = h,
            .colors = .{ c0, c1, c1, c0 },
            .corner_radius = .zero,
        } });
    }

    const marker_x = s.hue * w;
    try cmds.append(arena, .{ .stroke_rect = .{ .x = 0.5, .y = 0.5, .w = w - 1, .h = h - 1, .color = .{ 0, 0, 0, 0.35 }, .corner_radius = .all(3) } });
    try cmds.append(arena, .{ .line = .{ .from = .{ marker_x, -2 }, .to = .{ marker_x, h + 2 }, .color = .{ 1, 1, 1, 1 }, .thickness = 3 } });
    try cmds.append(arena, .{ .line = .{ .from = .{ marker_x, -2 }, .to = .{ marker_x, h + 2 }, .color = .{ 0, 0, 0, 0.65 }, .thickness = 1 } });

    _ = try ui.open(self.key.indexed(HUE_INDEX), .{
        .width = .grow(),
        .height = .fixed(h),
        .interactive = true,
    }, .{ .canvas = .{ .cmds = cmds.items } });
    ui.close();
}

fn renderAlphaControl(self: *const ColorPicker, frame: *Frame, s: *State.ColorPicker, m: Metrics) !void {
    const ui = frame.ui();
    const id = self.key.indexed(ALPHA_INDEX).hash();
    _ = try ui.state.getOrCreate(.measured, ui.allocator, id);

    var cmds: std.ArrayList(Decoration.DrawCmd) = .empty;
    const arena = frame.arena();
    const w = m.inner_w;
    const h = m.strip_h;
    try appendCheckerboard(&cmds, arena, w, h, 8, 3);

    const solid = hsvToLinearColor(s.hue, s.saturation, s.value, 1).value;
    const transparent = .{ solid[0], solid[1], solid[2], 0 };
    try cmds.append(arena, .{ .fill_rect_gradient = .{
        .x = 0,
        .y = 0,
        .w = w,
        .h = h,
        .colors = .{ transparent, solid, solid, transparent },
        .corner_radius = .all(3),
    } });
    const marker_x = s.alpha * w;
    try cmds.append(arena, .{ .stroke_rect = .{ .x = 0.5, .y = 0.5, .w = w - 1, .h = h - 1, .color = .{ 0, 0, 0, 0.35 }, .corner_radius = .all(3) } });
    try cmds.append(arena, .{ .line = .{ .from = .{ marker_x, -2 }, .to = .{ marker_x, h + 2 }, .color = .{ 1, 1, 1, 1 }, .thickness = 3 } });
    try cmds.append(arena, .{ .line = .{ .from = .{ marker_x, -2 }, .to = .{ marker_x, h + 2 }, .color = .{ 0, 0, 0, 0.65 }, .thickness = 1 } });

    _ = try ui.open(self.key.indexed(ALPHA_INDEX), .{
        .width = .grow(),
        .height = .fixed(h),
        .interactive = true,
    }, .{ .canvas = .{ .cmds = cmds.items } });
    ui.close();
}

fn renderPreview(self: *const ColorPicker, frame: *Frame, s: *State.ColorPicker, m: Metrics) !void {
    const ui = frame.ui();
    var cmds: std.ArrayList(Decoration.DrawCmd) = .empty;
    const arena = frame.arena();
    const w = m.inner_w;
    const h: f32 = 28;
    const half = w * 0.5;
    const original = if (s.has_original) s.original_color else self.value.value;

    try appendCheckerboard(&cmds, arena, w, h, 7, 4);
    // EVE-Maj patch: only the outer corners are rounded, so the board doesn't show at the seam between the halves.
    try cmds.append(arena, .{ .fill_rect = .{ .x = 0, .y = 0, .w = half, .h = h, .color = original, .corner_radius = .corners(4, 0, 0, 4) } });
    try cmds.append(arena, .{ .fill_rect = .{ .x = half, .y = 0, .w = half, .h = h, .color = self.value.value, .corner_radius = .corners(0, 4, 4, 0) } });
    try cmds.append(arena, .{ .line = .{ .from = .{ half, 0 }, .to = .{ half, h }, .color = .{ 0, 0, 0, 0.35 }, .thickness = 1 } });
    try cmds.append(arena, .{ .stroke_rect = .{ .x = 0.5, .y = 0.5, .w = w - 1, .h = h - 1, .color = .{ 0, 0, 0, 0.35 }, .corner_radius = .all(3.5) } });

    _ = try ui.open(self.key.indexed(PREVIEW_INDEX), .{
        .width = .grow(),
        .height = .fixed(h),
    }, .{ .canvas = .{ .cmds = cmds.items } });
    ui.close();
}

fn renderHexField(self: *const ColorPicker, frame: *Frame, s: *State.ColorPicker) !void {
    const ui = frame.ui();
    const id = self.key.indexed(HEX_INDEX).hash();
    const field = ui.resolveStyle(id, .{ .base = &base.root, .user = self.style }, ui.states(id, .{}), null);
    const line_h = try ui.lineHeight(field.content.font_size, field.content.font);

    var config = field.element(.{ .interactive = true });
    config.width = .grow();
    config.height = .fixed(line_h + 12);
    config.padding = .xy(8, 0);
    _ = try ui.openWith(self.key.indexed(HEX_INDEX), config, .{ .rect = field.surface }, .{ .content = field.content });

    const display = if (s.editing_hex)
        s.hex_buf[0..s.hex_len]
    else
        try formatHexAlloc(frame.arena(), self.value.*, self.show_alpha);
    var deco = try ui.textDecoration(display, field.content.font_size, field.content.font, false);
    deco.text.color = field.content.foreground;
    _ = try ui.open(self.key.indexed(HEX_INDEX + 100), .{ .width = .fit(), .height = .fit() }, deco);
    ui.close();

    ui.close();
}

fn syncStateFromColor(s: *State.ColorPicker, color: Color) void {
    const srgb = linearRgbaToSrgb(color.value);
    const hsv = rgbToHsv(srgb[0], srgb[1], srgb[2], s.hue);
    if (hsv.s > 0.001) s.hue = hsv.h;
    s.saturation = hsv.s;
    s.value = hsv.v;
    s.alpha = srgb[3];
}

fn setColorFromState(self: *const ColorPicker, frame: *Frame, s: *State.ColorPicker) !void {
    try setColor(self, frame, s, hsvToLinearColor(s.hue, s.saturation, s.value, s.alpha));
}

fn setColor(self: *const ColorPicker, frame: *Frame, s: *State.ColorPicker, picked: Color) !void {
    var color = picked;
    if (!self.show_alpha) color.value[3] = 1;
    if (std.meta.eql(self.value.value, color.value)) return;
    self.value.* = color;
    syncStateFromColor(s, color);
    _ = frame;
}

fn pointInBox(m: *const State.Measured, mouse_pos: [2]f64) [2]f32 {
    const x = std.math.clamp((@as(f32, @floatCast(mouse_pos[0])) - m.box.x()) / @max(m.width, 1), 0, 1);
    const y = std.math.clamp((@as(f32, @floatCast(mouse_pos[1])) - m.box.y()) / @max(m.height, 1), 0, 1);
    return .{ x, y };
}

/// EVE-Maj patch: `radius` rounds the outer corner of each corner cell, so the board doesn't show past a rounded fill drawn over it.
fn appendCheckerboard(cmds: *std.ArrayList(Decoration.DrawCmd), allocator: std.mem.Allocator, w: f32, h: f32, cell: f32, radius: f32) !void {
    var y: f32 = 0;
    var row: usize = 0;
    while (y < h) : ({
        y += cell;
        row += 1;
    }) {
        var x: f32 = 0;
        var col: usize = 0;
        while (x < w) : ({
            x += cell;
            col += 1;
        }) {
            const is_top = y == 0;
            const is_left = x == 0;
            const is_bottom = y + cell >= h;
            const is_right = x + cell >= w;
            try cmds.append(allocator, .{ .fill_rect = .{
                .x = x,
                .y = y,
                .w = @min(cell, w - x),
                .h = @min(cell, h - y),
                .color = checkerColor((row + col) & 1),
                .corner_radius = .corners(
                    if (is_top and is_left) radius else 0,
                    if (is_top and is_right) radius else 0,
                    if (is_bottom and is_right) radius else 0,
                    if (is_bottom and is_left) radius else 0,
                ),
            } });
        }
    }
}

fn checkerColor(index: usize) [4]f32 {
    return if (index == 0) .{ 0.82, 0.82, 0.82, 1 } else .{ 0.58, 0.58, 0.58, 1 };
}

const Hsv = struct { h: f32, s: f32, v: f32 };

fn rgbToHsv(r: f32, g: f32, b: f32, fallback_hue: f32) Hsv {
    const max_c = @max(r, @max(g, b));
    const min_c = @min(r, @min(g, b));
    const delta = max_c - min_c;
    if (delta <= 0.00001) return .{ .h = fallback_hue, .s = 0, .v = max_c };

    var h: f32 = if (max_c == r)
        @mod((g - b) / delta, 6.0)
    else if (max_c == g)
        ((b - r) / delta) + 2.0
    else
        ((r - g) / delta) + 4.0;
    h /= 6.0;
    if (h < 0) h += 1.0;

    return .{ .h = h, .s = if (max_c == 0) 0 else delta / max_c, .v = max_c };
}

fn hsvToLinearColor(h_: f32, s: f32, v: f32, a: f32) Color {
    const h = @mod(h_, 1.0) * 6.0;
    const c = v * s;
    const x = c * (1.0 - @abs(@mod(h, 2.0) - 1.0));
    const m = v - c;

    const rgb: [3]f32 = if (h < 1.0)
        .{ c, x, 0 }
    else if (h < 2.0)
        .{ x, c, 0 }
    else if (h < 3.0)
        .{ 0, c, x }
    else if (h < 4.0)
        .{ 0, x, c }
    else if (h < 5.0)
        .{ x, 0, c }
    else
        .{ c, 0, x };

    return .{ .value = .{
        Color.srgbToLinear(rgb[0] + m),
        Color.srgbToLinear(rgb[1] + m),
        Color.srgbToLinear(rgb[2] + m),
        std.math.clamp(a, 0, 1),
    } };
}

fn linearRgbaToSrgb(rgba: [4]f32) [4]f32 {
    return .{
        std.math.clamp(Color.linearToSrgb(rgba[0]), 0, 1),
        std.math.clamp(Color.linearToSrgb(rgba[1]), 0, 1),
        std.math.clamp(Color.linearToSrgb(rgba[2]), 0, 1),
        std.math.clamp(rgba[3], 0, 1),
    };
}

fn formatHex(buf: *[10]u8, color: Color, include_alpha: bool) []const u8 {
    const srgb = linearRgbaToSrgb(color.value);
    const r = toByte(srgb[0]);
    const g = toByte(srgb[1]);
    const b = toByte(srgb[2]);
    const a = toByte(srgb[3]);
    if (include_alpha) {
        return std.fmt.bufPrint(buf, "#{X:0>2}{X:0>2}{X:0>2}{X:0>2}", .{ r, g, b, a }) catch unreachable;
    }
    return std.fmt.bufPrint(buf, "#{X:0>2}{X:0>2}{X:0>2}", .{ r, g, b }) catch unreachable;
}

fn formatHexAlloc(allocator: std.mem.Allocator, color: Color, include_alpha: bool) ![]const u8 {
    var buf: [10]u8 = undefined;
    const hex = formatHex(&buf, color, include_alpha);
    return try allocator.dupe(u8, hex);
}

fn toByte(v: f32) u8 {
    return @intFromFloat(@round(std.math.clamp(v, 0, 1) * 255.0));
}
