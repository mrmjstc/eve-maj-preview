//! The header the Client List, History and Intel panels share: its size, the collapse button and the other icon buttons; no I/O.
const std = @import("std");
const geometry = @import("../util/geometry.zig");
const theme_mod = @import("theme.zig");

const Rect = geometry.Rect;
const Theme = theme_mod.Theme;

/// The most buttons a header has besides its collapse button.
pub const MAX_BUTTONS = 3;
const PADDING_LEFT: i32 = 5;
const BUTTON_TOP: i32 = 5;
/// The chevron's glyph is inset in its box, so the title sits close.
const TITLE_GAP: i32 = 2;
/// Between the header's text and its buttons.
const TEXT_GAP: i32 = 6;

/// What a header button does.
pub const Action = enum { pin, clear, mute, menu, lock };

/// What's under the cursor in a header.
pub const Hit = union(enum) {
    collapse,
    button: Action,
};

/// Where a header's parts sit, from the panel's outer left edge.
pub const Layout = struct {
    collapse: Rect,
    /// Where the title starts.
    title_left: i32,
    /// Where the title and anything after it must stop.
    content_right: i32,
    buttons: [MAX_BUTTONS]Rect = undefined,
    actions: [MAX_BUTTONS]Action = undefined,
    button_count: usize = 0,

    /// `actions` are the app's own, left to right, at most MAX_BUTTONS of them and `menu` last; EVE's order swaps the pin for its padlock.
    pub fn init(theme: *const Theme, width: i32, actions: []const Action) Layout {
        var layout: Layout = .{ .collapse = undefined, .title_left = theme.padding_x, .content_right = width - theme.header.padding_right };
        var right_index: i32 = 0;
        switch (theme.header.kind) {
            .chevron_first => {
                layout.collapse = .fromSized(.{ .left = PADDING_LEFT, .top = BUTTON_TOP, .width = theme.header.button_size, .height = theme.header.button_size });
                layout.title_left = layout.collapse.right + TITLE_GAP;
                for (actions) |action| layout.add(action);
            },
            .window_buttons => {
                layout.collapse = buttonBox(theme, width, 0);
                right_index = 1;
                for (actions) |action| {
                    if (action != .pin and action != .menu) layout.add(action);
                }
                layout.add(.menu);
                layout.add(.lock);
            },
        }
        for (layout.buttons[0..layout.button_count], 0..) |*button, index| {
            const from_right: i32 = @intCast(layout.button_count - 1 - index);
            button.* = buttonBox(theme, width, right_index + from_right);
        }
        if (layout.button_count > 0) layout.content_right = layout.buttons[0].left - TEXT_GAP;
        return layout;
    }

    fn add(self: *Layout, action: Action) void {
        self.actions[self.button_count] = action;
        self.button_count += 1;
    }

    /// Null over the header's empty space, which drags the panel, and below the header.
    pub fn hitAt(self: *const Layout, x: i32, y: i32) ?Hit {
        if (self.collapse.containsPoint(.{ .x = x, .y = y })) return .collapse;
        for (self.buttons[0..self.button_count], self.actions[0..self.button_count]) |button, action| {
            if (button.containsPoint(.{ .x = x, .y = y })) return .{ .button = action };
        }
        return null;
    }

    /// The box `hit` is drawn in.
    pub fn boxOf(self: *const Layout, hit: Hit) ?Rect {
        switch (hit) {
            .collapse => return self.collapse,
            .button => |action| {
                for (self.buttons[0..self.button_count], self.actions[0..self.button_count]) |button, button_action| {
                    if (button_action == action) return button;
                }
                return null;
            },
        }
    }
};

/// A panel's whole height: the header alone while it's collapsed.
pub fn panelHeight(theme: *const Theme, is_collapsed: bool, expanded_height: i32) i32 {
    const header_height = theme.header.height;
    return if (is_collapsed) header_height else @max(header_height, expanded_height);
}

/// Equal when both are null or both hit the same part.
pub fn sameHit(first: ?Hit, second: ?Hit) bool {
    const first_hit = first orelse return second == null;
    const second_hit = second orelse return false;
    return std.meta.eql(first_hit, second_hit);
}

/// The button `from_right` places in from the header's right end.
fn buttonBox(theme: *const Theme, width: i32, from_right: i32) Rect {
    const header = &theme.header;
    return .fromSized(.{
        .left = width - header.padding_right - @divTrunc(from_right * header.button_half_pitch + 1, 2) - header.button_size,
        .top = BUTTON_TOP,
        .width = header.button_size,
        .height = header.button_size,
    });
}

const testing = std.testing;
const TEST_THEME = theme_mod.chosen(.eve_maj);
const HEIGHT = TEST_THEME.header.height;

test "buttons line up from the right edge in the order given" {
    const layout: Layout = .init(TEST_THEME, 300, &.{ .clear, .pin });
    try testing.expectEqual(2, layout.button_count);
    try testing.expectEqual(300 - TEST_THEME.header.padding_right, layout.buttons[1].right);
    try testing.expectEqual(Action.pin, layout.actions[1]);
    try testing.expect(layout.buttons[0].right <= layout.buttons[1].left);
    try testing.expect(layout.content_right < layout.buttons[0].left);
}

test "EVE's order puts the menu and the padlock before collapse, and drops the pin" {
    const layout: Layout = .init(theme_mod.chosen(.eve), 300, &.{ .clear, .pin, .menu });
    try testing.expectEqualSlices(Action, &.{ .clear, .menu, .lock }, layout.actions[0..layout.button_count]);
    try testing.expect(layout.collapse.left > layout.buttons[2].left);
    // Each button's middle from the right edge, as measured in EVE.
    try testing.expectEqual(16, 300 - layout.collapse.center().x);
    try testing.expectEqual(38, 300 - layout.buttons[2].center().x);
    try testing.expectEqual(59, 300 - layout.buttons[1].center().x);
}

test "hitAt finds the collapse chevron and buttons and leaves the rest of the header to drag" {
    const layout: Layout = .init(TEST_THEME, 300, &.{.pin});
    try testing.expect(sameHit(.collapse, layout.hitAt(layout.collapse.left + 1, HEIGHT / 2)));
    try testing.expect(sameHit(.{ .button = .pin }, layout.hitAt(layout.buttons[0].left + 1, HEIGHT / 2)));
    try testing.expectEqual(null, layout.hitAt(150, HEIGHT / 2));
    try testing.expectEqual(null, layout.hitAt(layout.collapse.left + 1, HEIGHT + 5));
}

test "a collapsed panel is as tall as its header" {
    try testing.expectEqual(HEIGHT, panelHeight(TEST_THEME, true, 400));
    try testing.expectEqual(400, panelHeight(TEST_THEME, false, 400));
    try testing.expectEqual(HEIGHT, panelHeight(TEST_THEME, false, 10));
}
