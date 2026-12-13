//! The Linux tray icon as a StatusNotifierItem, for desktops whose tray takes icons over D-Bus, with its menu served as a dbusmenu.
const std = @import("std");
const dbus = @import("../../platform/linux/dbus.zig");
const session_bus = @import("../../platform/linux/session_bus.zig");
const app_mod = @import("../../app.zig");
const app_mark = @import("../../app_mark.zig");
const menu = @import("../menu.zig");
const menu_layout = @import("../menu_layout.zig");
const log = @import("../../log.zig");

const Bus = session_bus.Bus;
const Entry = menu.Entry;
const Message = dbus.DBusMessage;
const Node = menu_layout.Node(Entry);
const Reader = session_bus.Reader;
const Writer = session_bus.Writer;
const slog = log.Scoped("status_notifier");

const WATCHER_NAME = "org.kde.StatusNotifierWatcher";
const WATCHER_PATH = "/StatusNotifierWatcher";
const ITEM_INTERFACE = "org.kde.StatusNotifierItem";
const ITEM_PATH = "/StatusNotifierItem";
const MENU_INTERFACE = "com.canonical.dbusmenu";
const MENU_PATH = "/MenuBar";
const BUS_INTERFACE = "org.freedesktop.DBus";
const PROPERTIES_INTERFACE = "org.freedesktop.DBus.Properties";
const UNKNOWN_PROPERTY_ERROR = "org.freedesktop.DBus.Error.UnknownProperty";
const INVALID_ARGS_ERROR = "org.freedesktop.DBus.Error.InvalidArgs";
/// So a restarted watcher, e.g. after plasmashell restarts, gets the item again.
const WATCHER_OWNER_RULE = "type='signal',sender='" ++ BUS_INTERFACE ++ "',interface='" ++ BUS_INTERFACE ++ "',member='NameOwnerChanged',arg0='" ++ WATCHER_NAME ++ "'";
const TITLE = "EVE-Maj Preview";
const ITEM_ID = "eve-maj-preview";
/// The dbusmenu protocol version hosts expect.
const MENU_VERSION = 3;
const ROOT_ID = 0;
const NODE_SIGNATURE = "(ia{sv}av)";
const PIXMAP_SIGNATURE = "a(iiay)";
const ITEM_PROPERTIES = [_][:0]const u8{ "Category", "Id", "Title", "Status", "IconName", "IconPixmap", "ToolTip", "ItemIsMenu", "Menu" };
const MENU_PROPERTIES = [_][:0]const u8{ "Version", "TextDirection", "Status", "IconThemePath" };
/// Each holds the mark unscaled and centred, the full-size one from 44, so a tray drawing icons at one of these sizes shows it sharp.
const PIXMAP_SIZES = [_]u31{ 22, 24, 44, 48 };
const PIXMAP_BYTES = blk: {
    var total = 0;
    for (PIXMAP_SIZES) |size| total += size * size * 4;
    break :blk total;
};

/// Writes the named property's variant; false for a name it doesn't know.
const PropertyWriter = fn (parent: *Writer, name: []const u8, notifier: *const Notifier) error{OutOfMemory}!bool;

/// Main thread only, as libdbus calls back while the main loop dispatches.
const Notifier = struct {
    allocator: std.mem.Allocator,
    commands: menu.Commands,
    /// Holds `nodes` and the entries they point at; reset at each rebuild.
    arena: std.heap.ArenaAllocator,
    /// Empty until a host first asks for the menu.
    nodes: []const Node = &.{},
    /// Bumped at each rebuild, so hosts know their copy is stale.
    revision: u32 = 0,
    service_name_buffer: [64]u8 = undefined,
    /// Borrows from service_name_buffer.
    service_name: [:0]const u8 = "",
    /// PIXMAP_SIZES' images in order, as IconPixmap wants them: each pixel ARGB, big-endian.
    pixmaps: [PIXMAP_BYTES]u8 = @splat(0),
};

var g_notifier: ?Notifier = null;

/// False, having logged why, when no StatusNotifierWatcher runs or the item couldn't be registered, so the caller docks by XEmbed instead.
pub fn start(allocator: std.mem.Allocator, bus: *const Bus) bool {
    if (g_notifier != null) return true;
    if (!bus.hasOwner(WATCHER_NAME)) {
        slog.info("No StatusNotifierWatcher is running, so the tray icon docks by XEmbed", .{});
        return false;
    }
    g_notifier = .{ .allocator = allocator, .commands = .init(allocator), .arena = .init(allocator) };
    const notifier = &g_notifier.?;
    // A pid has at most ten digits, so the name fits.
    notifier.service_name = std.mem.printSentinel(&notifier.service_name_buffer, ITEM_INTERFACE ++ "-{d}-1", .{std.c.getpid()}, 0) catch unreachable;
    fillPixmaps(&notifier.pixmaps);
    register(bus, notifier.service_name) catch |err| {
        slog.warn("Failed to show the tray icon as a StatusNotifierItem, so it docks by XEmbed: {}", .{err});
        stop();
        return false;
    };
    slog.info("Registered the tray icon as StatusNotifierItem '{s}'", .{notifier.service_name});
    return true;
}

/// The bus keeps routing calls here until it closes; they go unanswered once this has run.
pub fn stop() void {
    const notifier = if (g_notifier) |*notifier| notifier else return;
    notifier.commands.deinit();
    notifier.arena.deinit();
    g_notifier = null;
}

fn register(bus: *const Bus, service_name: [:0]const u8) !void {
    try bus.requestName(service_name);
    try bus.serve(ITEM_PATH, handleItemCall);
    try bus.serve(MENU_PATH, handleMenuCall);
    try bus.addMatch(WATCHER_OWNER_RULE);
    session_bus.listen(handleSignal) catch |err| {
        slog.warn("Failed to listen for the tray watcher restarting: {}", .{err});
        return err;
    };
    try registerWithWatcher(bus, service_name);
}

fn registerWithWatcher(bus: *const Bus, service_name: [:0]const u8) !void {
    const message = dbus.dbus_message_new_method_call(WATCHER_NAME, WATCHER_PATH, WATCHER_NAME, "RegisterStatusNotifierItem") orelse return error.OutOfMemory;
    defer dbus.dbus_message_unref(message);
    var writer: Writer = .init(message);
    try writer.string(service_name);
    try bus.callIgnoringReply(message);
}

/// Unpacking failure leaves the icon blank rather than missing.
fn fillPixmaps(pixmaps: *[PIXMAP_BYTES]u8) void {
    const mark = app_mark.unpack() catch |err| {
        slog.warn("Failed to unpack the app's mark, so the tray icon is blank: {}", .{err});
        return;
    };
    const full_mark = app_mark.unpackFull() catch |err| {
        slog.warn("Failed to unpack the app's mark, so the tray icon is blank: {}", .{err});
        return;
    };
    var offset: usize = 0;
    for (PIXMAP_SIZES) |size| {
        const image = pixmaps[offset..][0 .. @as(usize, size) * size * 4];
        offset += image.len;
        if (size >= app_mark.FULL_SIZE) centre(image, size, &full_mark, app_mark.FULL_SIZE) else centre(image, size, &mark, app_mark.SIZE);
    }
}

/// `image` is `size` square and at least `mark_size` wide.
fn centre(image: []u8, size: usize, mark: []const u32, mark_size: usize) void {
    const margin = (size - mark_size) / 2;
    for (mark, 0..) |pixel, index| {
        const x = margin + index % mark_size;
        const y = margin + index / mark_size;
        std.mem.writeInt(u32, image[(y * size + x) * 4 ..][0..4], pixel, .big);
    }
}

fn handleSignal(message: *Message) bool {
    if (!session_bus.isSignal(message, BUS_INTERFACE, "NameOwnerChanged")) return false;
    var reader: Reader = .init(message);
    const name = reader.string() orelse return false;
    if (!std.mem.eql(u8, name, WATCHER_NAME)) return false;
    _ = reader.string();
    const new_owner = reader.string() orelse return true;
    if (new_owner.len == 0) return true;
    const notifier = if (g_notifier) |*notifier| notifier else return true;
    const bus = session_bus.current() orelse return true;
    slog.info("The tray watcher restarted, registering the tray icon again", .{});
    registerWithWatcher(bus, notifier.service_name) catch |err| slog.warn("Failed to register the tray icon again: {}", .{err});
    return true;
}

fn handleItemCall(bus: *const Bus, message: *Message) bool {
    const notifier = if (g_notifier) |*notifier| notifier else return false;
    if (session_bus.isCall(message, PROPERTIES_INTERFACE, "Get")) {
        replyProperty(bus, message, ITEM_INTERFACE, writeItemProperty, notifier);
    } else if (session_bus.isCall(message, PROPERTIES_INTERFACE, "GetAll")) {
        replyAllProperties(bus, message, ITEM_INTERFACE, &ITEM_PROPERTIES, writeItemProperty, notifier);
    } else if (session_bus.isCall(message, ITEM_INTERFACE, "Activate")) {
        bus.replyEmpty(message);
        const app = app_mod.g_app orelse return true;
        notifier.commands.run(menu.ID_OPEN_CONFIG, app);
    } else if (session_bus.isCall(message, ITEM_INTERFACE, "SecondaryActivate") or
        session_bus.isCall(message, ITEM_INTERFACE, "ContextMenu") or
        session_bus.isCall(message, ITEM_INTERFACE, "Scroll"))
    {
        bus.replyEmpty(message);
    } else {
        return false;
    }
    return true;
}

fn handleMenuCall(bus: *const Bus, message: *Message) bool {
    const notifier = if (g_notifier) |*notifier| notifier else return false;
    if (session_bus.isCall(message, PROPERTIES_INTERFACE, "Get")) {
        replyProperty(bus, message, MENU_INTERFACE, writeMenuProperty, notifier);
    } else if (session_bus.isCall(message, PROPERTIES_INTERFACE, "GetAll")) {
        replyAllProperties(bus, message, MENU_INTERFACE, &MENU_PROPERTIES, writeMenuProperty, notifier);
    } else if (session_bus.isCall(message, MENU_INTERFACE, "GetLayout")) {
        replyLayout(bus, message, notifier);
    } else if (session_bus.isCall(message, MENU_INTERFACE, "AboutToShow")) {
        var reader: Reader = .init(message);
        const is_root = reader.int32() == ROOT_ID;
        if (is_root) rebuild(notifier);
        replyAboutToShow(bus, message, is_root);
    } else if (session_bus.isCall(message, MENU_INTERFACE, "AboutToShowGroup")) {
        replyAboutToShowGroup(bus, message, notifier);
    } else if (session_bus.isCall(message, MENU_INTERFACE, "Event")) {
        replyEvent(bus, message, notifier);
    } else if (session_bus.isCall(message, MENU_INTERFACE, "EventGroup")) {
        replyEventGroup(bus, message, notifier);
    } else if (session_bus.isCall(message, MENU_INTERFACE, "GetGroupProperties")) {
        replyGroupProperties(bus, message, notifier);
    } else {
        return false;
    }
    return true;
}

/// Re-reads the menu from the app, as a host asks just before showing it.
fn rebuild(notifier: *Notifier) void {
    const app = app_mod.g_app orelse return;
    _ = notifier.arena.reset(.retain_capacity);
    notifier.nodes = &.{};
    notifier.revision +%= 1;
    const arena = notifier.arena.allocator();
    const entries = notifier.commands.build(arena, app) catch |err| {
        slog.warn("Failed to list the tray menu: {}", .{err});
        return;
    };
    notifier.nodes = menu_layout.flatten(Entry, arena, entries) catch |err| {
        slog.warn("Failed to number the tray menu: {}", .{err});
        return;
    };
}

/// Runs a picked item; a heading, separator or submenu does nothing.
fn click(notifier: *const Notifier, id: i32) void {
    const node = nodeAt(notifier, id) orelse return;
    const entry = node.entry orelse return;
    if (entry.submenu != null or !entry.is_enabled or entry.id == 0) return;
    const app = app_mod.g_app orelse return;
    app.wake();
    notifier.commands.run(entry.id, app);
}

fn nodeAt(notifier: *const Notifier, id: i32) ?*const Node {
    if (id < 0 or id >= notifier.nodes.len) return null;
    return &notifier.nodes[@intCast(id)];
}

fn replyProperty(bus: *const Bus, message: *Message, interface: []const u8, comptime write: PropertyWriter, notifier: *const Notifier) void {
    var reader: Reader = .init(message);
    const asked_interface = reader.string() orelse return bus.replyError(message, INVALID_ARGS_ERROR);
    const name = reader.string() orelse return bus.replyError(message, INVALID_ARGS_ERROR);
    if (!std.mem.eql(u8, asked_interface, interface)) return bus.replyError(message, UNKNOWN_PROPERTY_ERROR);
    const reply = dbus.dbus_message_new_method_return(message) orelse return slog.warn("Failed to answer a tray property read: out of memory", .{});
    var writer: Writer = .init(reply);
    const is_known = write(&writer, name, notifier) catch |err| {
        dbus.dbus_message_unref(reply);
        return slog.warn("Failed to answer a read of tray property '{s}': {}", .{ name, err });
    };
    if (!is_known) {
        dbus.dbus_message_unref(reply);
        return bus.replyError(message, UNKNOWN_PROPERTY_ERROR);
    }
    bus.send(reply) catch |err| slog.warn("Failed to answer a read of tray property '{s}': {}", .{ name, err });
}

/// An interface other than `interface` has none, so its answer is empty.
fn replyAllProperties(bus: *const Bus, message: *Message, interface: []const u8, names: []const [:0]const u8, comptime write: PropertyWriter, notifier: *const Notifier) void {
    var reader: Reader = .init(message);
    const asked_interface = reader.string() orelse return bus.replyError(message, INVALID_ARGS_ERROR);
    const reply = dbus.dbus_message_new_method_return(message) orelse return slog.warn("Failed to answer a tray properties read: out of memory", .{});
    writeAllProperties(reply, if (std.mem.eql(u8, asked_interface, interface)) names else &.{}, write, notifier) catch |err| {
        dbus.dbus_message_unref(reply);
        return slog.warn("Failed to answer a tray properties read: {}", .{err});
    };
    bus.send(reply) catch |err| slog.warn("Failed to answer a tray properties read: {}", .{err});
}

fn writeAllProperties(reply: *Message, names: []const [:0]const u8, comptime write: PropertyWriter, notifier: *const Notifier) !void {
    var writer: Writer = .init(reply);
    var properties: Writer = undefined;
    try writer.open(dbus.DBUS_TYPE_ARRAY, "{sv}", &properties);
    for (names) |name| {
        var entry: Writer = undefined;
        try properties.open(dbus.DBUS_TYPE_DICT_ENTRY, null, &entry);
        try entry.string(name);
        _ = try write(&entry, name, notifier);
        try properties.close(&entry);
    }
    try writer.close(&properties);
}

fn writeItemProperty(parent: *Writer, name: []const u8, notifier: *const Notifier) error{OutOfMemory}!bool {
    var variant: Writer = undefined;
    if (std.mem.eql(u8, name, "IconPixmap")) {
        try parent.open(dbus.DBUS_TYPE_VARIANT, PIXMAP_SIGNATURE, &variant);
        try writePixmaps(&variant, &notifier.pixmaps);
    } else if (std.mem.eql(u8, name, "ToolTip")) {
        try parent.open(dbus.DBUS_TYPE_VARIANT, "(s" ++ PIXMAP_SIGNATURE ++ "ss)", &variant);
        var tooltip: Writer = undefined;
        try variant.open(dbus.DBUS_TYPE_STRUCT, null, &tooltip);
        try tooltip.string("");
        try writePixmaps(&tooltip, null);
        try tooltip.string(TITLE);
        try tooltip.string("");
        try variant.close(&tooltip);
    } else if (std.mem.eql(u8, name, "ItemIsMenu")) {
        try parent.open(dbus.DBUS_TYPE_VARIANT, "b", &variant);
        try variant.boolean(false);
    } else if (std.mem.eql(u8, name, "Menu")) {
        try parent.open(dbus.DBUS_TYPE_VARIANT, "o", &variant);
        try variant.objectPath(MENU_PATH);
    } else {
        const text = itemText(name) orelse return false;
        try parent.open(dbus.DBUS_TYPE_VARIANT, "s", &variant);
        try variant.string(text);
    }
    try parent.close(&variant);
    return true;
}

/// The item's string properties; an empty IconName makes hosts use IconPixmap.
fn itemText(name: []const u8) ?[:0]const u8 {
    if (std.mem.eql(u8, name, "Category")) return "ApplicationStatus";
    if (std.mem.eql(u8, name, "Id")) return ITEM_ID;
    if (std.mem.eql(u8, name, "Title")) return TITLE;
    if (std.mem.eql(u8, name, "Status")) return "Active";
    if (std.mem.eql(u8, name, "IconName")) return "";
    return null;
}

/// Null writes none.
fn writePixmaps(parent: *Writer, images: ?*const [PIXMAP_BYTES]u8) !void {
    var pixmaps: Writer = undefined;
    try parent.open(dbus.DBUS_TYPE_ARRAY, "(iiay)", &pixmaps);
    if (images) |all| {
        var offset: usize = 0;
        for (PIXMAP_SIZES) |size| {
            const pixels = all[offset..][0 .. @as(usize, size) * size * 4];
            offset += pixels.len;
            var image: Writer = undefined;
            try pixmaps.open(dbus.DBUS_TYPE_STRUCT, null, &image);
            try image.int32(size);
            try image.int32(size);
            var data: Writer = undefined;
            try image.open(dbus.DBUS_TYPE_ARRAY, "y", &data);
            try data.bytes(pixels);
            try image.close(&data);
            try pixmaps.close(&image);
        }
    }
    try parent.close(&pixmaps);
}

fn writeMenuProperty(parent: *Writer, name: []const u8, _: *const Notifier) error{OutOfMemory}!bool {
    var variant: Writer = undefined;
    if (std.mem.eql(u8, name, "Version")) {
        try parent.open(dbus.DBUS_TYPE_VARIANT, "u", &variant);
        try variant.uint32(MENU_VERSION);
    } else if (std.mem.eql(u8, name, "TextDirection")) {
        try parent.open(dbus.DBUS_TYPE_VARIANT, "s", &variant);
        try variant.string("ltr");
    } else if (std.mem.eql(u8, name, "Status")) {
        try parent.open(dbus.DBUS_TYPE_VARIANT, "s", &variant);
        try variant.string("normal");
    } else if (std.mem.eql(u8, name, "IconThemePath")) {
        try parent.open(dbus.DBUS_TYPE_VARIANT, "as", &variant);
        var paths: Writer = undefined;
        try variant.open(dbus.DBUS_TYPE_ARRAY, "s", &paths);
        try variant.close(&paths);
    } else {
        return false;
    }
    try parent.close(&variant);
    return true;
}

/// GetLayout(parent ID, depth, property names) answers (revision, the subtree); the names are ignored, as every item has few.
fn replyLayout(bus: *const Bus, message: *Message, notifier: *Notifier) void {
    var reader: Reader = .init(message);
    const parent_id = reader.int32() orelse return bus.replyError(message, INVALID_ARGS_ERROR);
    const depth = reader.int32() orelse return bus.replyError(message, INVALID_ARGS_ERROR);
    if (notifier.nodes.len == 0) rebuild(notifier);
    if (nodeAt(notifier, parent_id) == null) return bus.replyError(message, INVALID_ARGS_ERROR);
    const reply = dbus.dbus_message_new_method_return(message) orelse return slog.warn("Failed to send the tray menu: out of memory", .{});
    var call_arena: std.heap.ArenaAllocator = .init(notifier.allocator);
    defer call_arena.deinit();
    var writer: Writer = .init(reply);
    writer.uint32(notifier.revision) catch |err| {
        dbus.dbus_message_unref(reply);
        return slog.warn("Failed to send the tray menu: {}", .{err});
    };
    writeNode(&writer, call_arena.allocator(), notifier, parent_id, depth) catch |err| {
        dbus.dbus_message_unref(reply);
        return slog.warn("Failed to send the tray menu: {}", .{err});
    };
    bus.send(reply) catch |err| slog.warn("Failed to send the tray menu: {}", .{err});
}

/// `depth` -1 writes every level; `id` must be a node's.
fn writeNode(parent: *Writer, arena: std.mem.Allocator, notifier: *const Notifier, id: i32, depth: i32) !void {
    const node = nodeAt(notifier, id) orelse return error.InvalidMenuId;
    var item: Writer = undefined;
    try parent.open(dbus.DBUS_TYPE_STRUCT, null, &item);
    try item.int32(id);
    var properties: Writer = undefined;
    try item.open(dbus.DBUS_TYPE_ARRAY, "{sv}", &properties);
    try writeNodeProperties(&properties, arena, id, node);
    try item.close(&properties);
    var children: Writer = undefined;
    try item.open(dbus.DBUS_TYPE_ARRAY, "v", &children);
    if (depth != 0) {
        for (node.children) |child_id| {
            var variant: Writer = undefined;
            try children.open(dbus.DBUS_TYPE_VARIANT, NODE_SIGNATURE, &variant);
            try writeNode(&variant, arena, notifier, child_id, depth - 1);
            try children.close(&variant);
        }
    }
    try item.close(&children);
    try parent.close(&item);
}

/// Unchecked items show no box, as the Windows tray's do.
fn writeNodeProperties(properties: *Writer, arena: std.mem.Allocator, id: i32, node: *const Node) !void {
    if (id == ROOT_ID) return properties.property("children-display", "s", "submenu");
    const entry = node.entry orelse return properties.property("type", "s", "separator");
    try properties.property("label", "s", (try menu_layout.escapeLabel(arena, entry.label)).ptr);
    if (!entry.is_enabled) try properties.property("enabled", "b", false);
    if (entry.is_checked) {
        try properties.property("toggle-type", "s", "checkmark");
        try properties.property("toggle-state", "i", 1);
    }
    if (entry.submenu != null) try properties.property("children-display", "s", "submenu");
}

/// Event(ID, event, data, time) runs a clicked item once answered, since one may end the app.
fn replyEvent(bus: *const Bus, message: *Message, notifier: *const Notifier) void {
    var reader: Reader = .init(message);
    const id = reader.int32() orelse return bus.replyError(message, INVALID_ARGS_ERROR);
    const event_id = reader.string() orelse return bus.replyError(message, INVALID_ARGS_ERROR);
    bus.replyEmpty(message);
    if (std.mem.eql(u8, event_id, "clicked")) click(notifier, id);
}

/// AboutToShowGroup(IDs) answers (IDs needing an update, IDs not found); only the root rebuilds.
fn replyAboutToShowGroup(bus: *const Bus, message: *Message, notifier: *Notifier) void {
    var reader: Reader = .init(message);
    var ids = reader.enter() orelse return bus.replyError(message, INVALID_ARGS_ERROR);
    const has_root = while (ids.int32()) |id| {
        if (id == ROOT_ID) break true;
    } else false;
    if (has_root) rebuild(notifier);
    const updated: []const i32 = if (has_root) &.{ROOT_ID} else &.{};
    const reply = dbus.dbus_message_new_method_return(message) orelse return slog.warn("Failed to answer the tray menu opening: out of memory", .{});
    writeIdLists(reply, &.{ updated, &.{} }) catch |err| {
        dbus.dbus_message_unref(reply);
        return slog.warn("Failed to answer the tray menu opening: {}", .{err});
    };
    bus.send(reply) catch |err| slog.warn("Failed to answer the tray menu opening: {}", .{err});
}

/// Each list as an "ai" value, in order.
fn writeIdLists(reply: *Message, lists: []const []const i32) !void {
    var writer: Writer = .init(reply);
    for (lists) |ids| {
        var list: Writer = undefined;
        try writer.open(dbus.DBUS_TYPE_ARRAY, "i", &list);
        for (ids) |id| try list.int32(id);
        try writer.close(&list);
    }
}

/// EventGroup((ID, event, data, time)...) answers the IDs not found, here none.
fn replyEventGroup(bus: *const Bus, message: *Message, notifier: *const Notifier) void {
    var reader: Reader = .init(message);
    var events = reader.enter() orelse return bus.replyError(message, INVALID_ARGS_ERROR);
    const reply = dbus.dbus_message_new_method_return(message) orelse return slog.warn("Failed to answer a tray menu pick: out of memory", .{});
    writeIdLists(reply, &.{&.{}}) catch |err| {
        dbus.dbus_message_unref(reply);
        return slog.warn("Failed to answer a tray menu pick: {}", .{err});
    };
    bus.send(reply) catch |err| slog.warn("Failed to answer a tray menu pick: {}", .{err});
    // Clicks run after the reply is sent, since one may end the app.
    while (events.enter()) |event_value| {
        var event = event_value;
        const id = event.int32() orelse continue;
        const event_id = event.string() orelse continue;
        if (std.mem.eql(u8, event_id, "clicked")) click(notifier, id);
    }
}

/// GetGroupProperties(IDs, names) answers each known ID with its properties; the names are ignored.
fn replyGroupProperties(bus: *const Bus, message: *Message, notifier: *const Notifier) void {
    var reader: Reader = .init(message);
    var ids = reader.enter() orelse return bus.replyError(message, INVALID_ARGS_ERROR);
    const reply = dbus.dbus_message_new_method_return(message) orelse return slog.warn("Failed to send tray menu items: out of memory", .{});
    var call_arena: std.heap.ArenaAllocator = .init(notifier.allocator);
    defer call_arena.deinit();
    writeGroupProperties(reply, call_arena.allocator(), notifier, &ids) catch |err| {
        dbus.dbus_message_unref(reply);
        return slog.warn("Failed to send tray menu items: {}", .{err});
    };
    bus.send(reply) catch |err| slog.warn("Failed to send tray menu items: {}", .{err});
}

fn writeGroupProperties(reply: *Message, arena: std.mem.Allocator, notifier: *const Notifier, ids: *Reader) !void {
    var writer: Writer = .init(reply);
    var items: Writer = undefined;
    try writer.open(dbus.DBUS_TYPE_ARRAY, "(ia{sv})", &items);
    while (ids.int32()) |id| {
        const node = nodeAt(notifier, id) orelse continue;
        var item: Writer = undefined;
        try items.open(dbus.DBUS_TYPE_STRUCT, null, &item);
        try item.int32(id);
        var properties: Writer = undefined;
        try item.open(dbus.DBUS_TYPE_ARRAY, "{sv}", &properties);
        try writeNodeProperties(&properties, arena, id, node);
        try item.close(&properties);
        try items.close(&item);
    }
    try writer.close(&items);
}

fn replyAboutToShow(bus: *const Bus, message: *Message, needs_update: bool) void {
    const reply = dbus.dbus_message_new_method_return(message) orelse return slog.warn("Failed to answer the tray menu opening: out of memory", .{});
    var writer: Writer = .init(reply);
    writer.boolean(needs_update) catch |err| {
        dbus.dbus_message_unref(reply);
        return slog.warn("Failed to answer the tray menu opening: {}", .{err});
    };
    bus.send(reply) catch |err| slog.warn("Failed to answer the tray menu opening: {}", .{err});
}
