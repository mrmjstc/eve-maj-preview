//! An alert the Alerts tab sets up, a game event's or a chat rule's, and where each keeps its settings; main thread only.
const std = @import("std");
const ui = @import("ui");
const config = @import("../../../../config.zig");
const notification = @import("../../../../notifications/notification.zig");
const session = @import("../../session.zig");
const pickers = @import("../../pickers.zig");
const names = @import("names.zig");
const lang = @import("../../../../lang/lang.zig");
const window_mod = @import("../../window.zig");

const Window = window_mod.Window;

pub const AlertRef = session.Ref(config.Alert);
pub const RuleRef = session.Ref(config.ChatAlert);

/// A chat rule's alert is keyed past every game event's, as the search draws both pages in one frame.
const RULE_INDEX_BASE = std.enums.values(notification.Kind).len;
/// Shown for a chat rule without a name of its own, in English.
pub const UNNAMED_RULE = "New Chat Alert";

pub const Subject = union(enum) {
    event: notification.Kind,
    /// An index into the profile's chat_alerts.
    rule: usize,

    /// Its `index` tells its widgets' keys from every other alert's.
    pub fn alert(self: Subject, window: *Window) AlertRef {
        const profile = window.session.profile();
        switch (self) {
            .event => |event| {
                const configs = &profile.target.notifications.type_configs;
                return .{ .session = window.session, .document = .profile, .target = configs.map.getPtr(event), .layout = .none, .index = @backingInt(event) };
            },
            .rule => |index| {
                var ref = profile.item("chat_alerts", index).child("alert");
                ref.index = RULE_INDEX_BASE + index;
                return ref;
            },
        }
    }

    pub fn kind(self: Subject, window: *Window) notification.Kind {
        return switch (self) {
            .event => |event| event,
            .rule => |index| ruleAt(window, index).get("kind").notificationType(),
        };
    }

    pub fn isOn(self: Subject, window: *Window) bool {
        return switch (self) {
            .event => self.alert(window).get("enabled"),
            .rule => |index| ruleAt(window, index).get("enabled"),
        };
    }

    pub fn setOn(self: Subject, window: *Window, is_on: bool) void {
        switch (self) {
            .event => self.alert(window).set("enabled", is_on),
            .rule => |index| ruleAt(window, index).set("enabled", is_on),
        }
    }

    /// Already translated, or the user's own name for the rule as they type it; in the frame's arena.
    pub fn name(self: Subject, window: *Window, context: *ui.Frame) ![]const u8 {
        switch (self) {
            .event => |event| return lang.text(names.full(event)),
            .rule => |index| {
                const own_name = try window.bind.liveText(context, ruleAt(window, index), "name");
                return if (own_name.len > 0) own_name else lang.text(UNNAMED_RULE);
            },
        }
    }

    /// Where a picked sound file goes.
    pub fn soundTarget(self: Subject) pickers.Target {
        return switch (self) {
            .event => |event| .{ .sound_file = event },
            .rule => |index| .{ .rule_sound_file = index },
        };
    }
};

pub fn ruleAt(window: *Window, index: usize) RuleRef {
    return window.session.profile().item("chat_alerts", index);
}

/// The rule with its lists as they're typed, which the boxes only save once left; they're in the frame's arena.
pub fn ruleAsTyped(window: *Window, context: *ui.Frame, index: usize) !config.ChatAlert {
    const rule = ruleAt(window, index);
    var typed = rule.target.*;
    inline for (.{ "channels", "keywords", "exclude" }) |field| @field(typed, field) = try window.bind.liveText(context, rule, field);
    return typed;
}
