//! Whether a thumbnail is shown, or hidden by hand or automatically, and which state's style it draws with.
const std = @import("std");
const thumbnail = @import("../config/thumbnail.zig");

/// What the auto-hide decides from.
pub const AutoHide = struct {
    hides_without_focus: bool,
    is_eve_focused: bool,
    hides_with_one_client: bool,
    has_several_clients: bool,

    fn hidesForFocus(self: AutoHide) bool {
        return self.hides_without_focus and !self.is_eve_focused;
    }

    fn hidesForOneClient(self: AutoHide) bool {
        return self.hides_with_one_client and !self.has_several_clients;
    }
};

/// What decides a thumbnail's state style.
pub const RenderFacts = struct {
    is_dragged: bool,
    has_alert: bool,
    is_focused: bool,
    is_minimized: bool,
};

pub const VisibilityState = enum {
    visible,
    /// Auto-hidden via hide_when_no_eve_focus or hide_when_one_client; can be auto-shown again.
    hidden_automatic,
    /// Until the user toggles it back.
    hidden_manual,

    pub fn isVisible(self: VisibilityState) bool {
        return self == .visible;
    }

    /// One hidden by hand stays hidden.
    pub fn afterAutoHide(self: VisibilityState, auto_hide: AutoHide) VisibilityState {
        if (self == .hidden_manual) return self;
        return if (auto_hide.hidesForFocus() or auto_hide.hidesForOneClient()) .hidden_automatic else .visible;
    }

    /// As afterAutoHide, but a visible thumbnail stays up without focus until the hide timer fires.
    pub fn afterTick(self: VisibilityState, auto_hide: AutoHide) VisibilityState {
        if (self == .visible and !auto_hide.hidesForOneClient()) return self;
        return self.afterAutoHide(auto_hide);
    }
};

/// A drag outranks an alert, which outranks focus, which outranks being minimized.
pub fn renderState(facts: RenderFacts) thumbnail.State {
    if (facts.is_dragged) return .dragging;
    if (facts.has_alert) return .alert;
    if (facts.is_focused) return .active;
    if (facts.is_minimized) return .minimized;
    return .inactive;
}

const testing = std.testing;

fn focusHide(is_eve_focused: bool) AutoHide {
    return .{ .hides_without_focus = true, .is_eve_focused = is_eve_focused, .hides_with_one_client = false, .has_several_clients = false };
}

fn oneClientHide(has_several_clients: bool) AutoHide {
    return .{ .hides_without_focus = false, .is_eve_focused = true, .hides_with_one_client = true, .has_several_clients = has_several_clients };
}

test "the auto-hide hides a visible thumbnail once no EVE client has focus" {
    try testing.expectEqual(VisibilityState.hidden_automatic, VisibilityState.visible.afterAutoHide(focusHide(false)));
}

test "regaining EVE focus shows an auto-hidden thumbnail" {
    try testing.expectEqual(VisibilityState.visible, VisibilityState.hidden_automatic.afterAutoHide(focusHide(true)));
    try testing.expectEqual(VisibilityState.visible, VisibilityState.hidden_automatic.afterTick(focusHide(true)));
}

test "turning the auto-hide off shows an auto-hidden thumbnail" {
    const off: AutoHide = .{ .hides_without_focus = false, .is_eve_focused = false, .hides_with_one_client = false, .has_several_clients = false };
    try testing.expectEqual(VisibilityState.visible, VisibilityState.hidden_automatic.afterAutoHide(off));
}

test "a tick leaves a visible thumbnail up without focus, for the hide timer" {
    try testing.expectEqual(VisibilityState.visible, VisibilityState.visible.afterTick(focusHide(false)));
    try testing.expectEqual(VisibilityState.hidden_automatic, VisibilityState.hidden_automatic.afterTick(focusHide(false)));
}

test "a lone client's thumbnail is hidden, focused or not, until a second client opens" {
    try testing.expectEqual(VisibilityState.hidden_automatic, VisibilityState.visible.afterTick(oneClientHide(false)));
    try testing.expectEqual(VisibilityState.hidden_automatic, VisibilityState.hidden_automatic.afterTick(oneClientHide(false)));
    try testing.expectEqual(VisibilityState.visible, VisibilityState.hidden_automatic.afterTick(oneClientHide(true)));
}

test "a second client opening behind another app leaves the thumbnails to the focus auto-hide" {
    var auto_hide = oneClientHide(true);
    auto_hide.hides_without_focus = true;
    auto_hide.is_eve_focused = false;
    try testing.expectEqual(VisibilityState.hidden_automatic, VisibilityState.hidden_automatic.afterTick(auto_hide));
}

test "a thumbnail hidden by hand stays hidden whatever the auto-hide" {
    for ([_]AutoHide{ focusHide(false), focusHide(true), oneClientHide(false), oneClientHide(true) }) |auto_hide| {
        try testing.expectEqual(VisibilityState.hidden_manual, VisibilityState.hidden_manual.afterAutoHide(auto_hide));
        try testing.expectEqual(VisibilityState.hidden_manual, VisibilityState.hidden_manual.afterTick(auto_hide));
    }
}

test "a dragged thumbnail draws as dragging even with an alert and focus" {
    try testing.expectEqual(thumbnail.State.dragging, renderState(.{
        .is_dragged = true,
        .has_alert = true,
        .is_focused = true,
        .is_minimized = true,
    }));
}

test "an alert outranks focus" {
    try testing.expectEqual(thumbnail.State.alert, renderState(.{
        .is_dragged = false,
        .has_alert = true,
        .is_focused = true,
        .is_minimized = false,
    }));
}

test "a focused client draws as active even if minimized" {
    try testing.expectEqual(thumbnail.State.active, renderState(.{
        .is_dragged = false,
        .has_alert = false,
        .is_focused = true,
        .is_minimized = true,
    }));
}

test "an unfocused client draws as minimized or inactive" {
    try testing.expectEqual(thumbnail.State.minimized, renderState(.{
        .is_dragged = false,
        .has_alert = false,
        .is_focused = false,
        .is_minimized = true,
    }));
    try testing.expectEqual(thumbnail.State.inactive, renderState(.{
        .is_dragged = false,
        .has_alert = false,
        .is_focused = false,
        .is_minimized = false,
    }));
}
