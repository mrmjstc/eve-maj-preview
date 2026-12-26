//! Desktop notifications, through the freedesktop notification service on the session bus.
const dbus = @import("dbus.zig");
const session_bus = @import("session_bus.zig");
const log = @import("../../log.zig");

const Writer = session_bus.Writer;
const slog = log.Scoped("desktop_notification");

const SERVICE = "org.freedesktop.Notifications";
const OBJECT_PATH = "/org/freedesktop/Notifications";
const APP_NAME = "EVE-Maj Preview";
/// The icon and menu entry install.sh puts in place.
const APP_ID = "eve-maj-preview";
/// Asks for a new notification rather than replacing one.
const NEW_NOTIFICATION = 0;

/// How long a notification stays, as the timeout the service takes.
pub const Expiry = enum(i32) {
    desktop_default = -1,
    /// Until it's closed.
    never = 0,
};

/// Logs its own failure, including there being no session bus or notification service.
pub fn show(summary: [*:0]const u8, body: [*:0]const u8, expiry: Expiry) void {
    send(summary, body, expiry) catch |err| slog.warn("Failed to show a desktop notification: {}", .{err});
}

fn send(summary: [*:0]const u8, body: [*:0]const u8, expiry: Expiry) !void {
    const bus = session_bus.current() orelse return error.MissingSessionBus;
    const message = try notifyCall(summary, body, expiry);
    defer dbus.dbus_message_unref(message);
    try bus.callIgnoringReply(message);
}

/// Caller unrefs the result.
fn notifyCall(summary: [*:0]const u8, body: [*:0]const u8, expiry: Expiry) !*dbus.DBusMessage {
    const message = dbus.dbus_message_new_method_call(SERVICE, OBJECT_PATH, SERVICE, "Notify") orelse return error.OutOfMemory;
    errdefer dbus.dbus_message_unref(message);
    var writer: Writer = .init(message);
    try writer.string(APP_NAME);
    try writer.uint32(NEW_NOTIFICATION);
    try writer.string(APP_ID);
    try writer.string(summary);
    try writer.string(body);
    var actions: Writer = undefined;
    try writer.open(dbus.DBUS_TYPE_ARRAY, "s", &actions);
    try writer.close(&actions);
    var hints: Writer = undefined;
    try writer.open(dbus.DBUS_TYPE_ARRAY, "{sv}", &hints);
    try hints.property("desktop-entry", "s", APP_ID);
    try writer.close(&hints);
    try writer.int32(@backingInt(expiry));
    return message;
}
