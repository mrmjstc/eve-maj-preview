//! The app's connection to the D-Bus session bus, run on the main thread's loop: calls, signals, and the objects it serves.
const std = @import("std");
const dbus = @import("dbus.zig");
const log = @import("../../log.zig");

const Message = dbus.DBusMessage;
const slog = log.Scoped("session_bus");

/// Longest a blocking call waits, so a stuck service holds the main thread only briefly.
const CALL_TIMEOUT_MS = 2000;
/// One for each feature that listens; listen refuses one more.
const MAX_SIGNAL_HANDLERS = 4;
const OBJECT_VTABLE: dbus.DBusObjectPathVTable = .{ .message_function = routeMethodCall };

/// True if it took the signal.
pub const SignalHandler = *const fn (message: *Message) bool;
/// True if it answered the call.
pub const MethodHandler = *const fn (bus: *const Bus, message: *Message) bool;

pub const Bus = struct {
    connection: *dbus.DBusConnection,
    fd: std.posix.fd_t,

    /// A private connection, so closing it is the app's alone; logs its own failure.
    pub fn open() !Bus {
        var err: dbus.DBusError = .{};
        dbus.dbus_error_init(&err);
        defer dbus.dbus_error_free(&err);
        const connection = dbus.dbus_bus_get_private(dbus.DBUS_BUS_SESSION, &err) orelse {
            slog.warn("Failed to connect to the session bus: {s}", .{errorText(&err)});
            return error.ConnectFailed;
        };
        errdefer {
            dbus.dbus_connection_close(connection);
            dbus.dbus_connection_unref(connection);
        }
        // The app decides what a lost bus means, not libdbus, whose default exits the process.
        dbus.dbus_connection_set_exit_on_disconnect(connection, 0);
        var fd: c_int = -1;
        if (dbus.dbus_connection_get_unix_fd(connection, &fd) == 0) {
            slog.warn("Failed to read the session bus connection's socket", .{});
            return error.MissingSocket;
        }
        if (dbus.dbus_connection_add_filter(connection, routeSignal, null, null) == 0) {
            slog.warn("Failed to listen for session bus signals: out of memory", .{});
            return error.OutOfMemory;
        }
        return .{ .connection = connection, .fd = fd };
    }

    pub fn close(self: *Bus) void {
        dbus.dbus_connection_close(self.connection);
        dbus.dbus_connection_unref(self.connection);
        g_signal_handler_count = 0;
    }

    /// Call before each wait as well as after the socket is readable, since a blocking call may already have read messages.
    pub fn dispatch(self: *const Bus) void {
        _ = dbus.dbus_connection_read_write(self.connection, 0);
        while (dbus.dbus_connection_dispatch(self.connection) == dbus.DBUS_DISPATCH_DATA_REMAINS) {}
        dbus.dbus_connection_flush(self.connection);
    }

    /// The reply, which the caller unrefs; logs its own failure.
    pub fn call(self: *const Bus, message: *Message) !*Message {
        var err: dbus.DBusError = .{};
        dbus.dbus_error_init(&err);
        defer dbus.dbus_error_free(&err);
        return dbus.dbus_connection_send_with_reply_and_block(self.connection, message, CALL_TIMEOUT_MS, &err) orelse {
            const member = dbus.dbus_message_get_member(message) orelse "?";
            slog.warn("Failed to call '{s}' on the session bus: {s}", .{ member, errorText(&err) });
            return error.CallFailed;
        };
    }

    /// Like call, for a reply with nothing to read.
    pub fn callIgnoringReply(self: *const Bus, message: *Message) !void {
        dbus.dbus_message_unref(try self.call(message));
    }

    /// Takes ownership of `message`; doesn't log.
    pub fn send(self: *const Bus, message: *Message) !void {
        defer dbus.dbus_message_unref(message);
        if (dbus.dbus_connection_send(self.connection, message, null) == 0) return error.OutOfMemory;
    }

    /// Answers `method_call` with no values; logs its own failure.
    pub fn replyEmpty(self: *const Bus, method_call: *Message) void {
        const reply = dbus.dbus_message_new_method_return(method_call) orelse {
            slog.warn("Failed to answer a session bus call: out of memory", .{});
            return;
        };
        self.send(reply) catch |err| slog.warn("Failed to answer a session bus call: {}", .{err});
    }

    /// Answers `method_call` with the D-Bus error `error_name`; logs its own failure.
    pub fn replyError(self: *const Bus, method_call: *Message, error_name: [*:0]const u8) void {
        const reply = dbus.dbus_message_new_error(method_call, error_name, null) orelse {
            slog.warn("Failed to answer a session bus call: out of memory", .{});
            return;
        };
        self.send(reply) catch |err| slog.warn("Failed to answer a session bus call: {}", .{err});
    }

    /// Logs its own failure.
    pub fn addMatch(self: *const Bus, rule: [*:0]const u8) !void {
        var err: dbus.DBusError = .{};
        dbus.dbus_error_init(&err);
        defer dbus.dbus_error_free(&err);
        dbus.dbus_bus_add_match(self.connection, rule, &err);
        if (dbus.dbus_error_is_set(&err) != 0) {
            slog.warn("Failed to listen for '{s}' on the session bus: {s}", .{ rule, errorText(&err) });
            return error.AddMatchFailed;
        }
    }

    /// False, having logged why, if the bus couldn't be asked.
    pub fn hasOwner(self: *const Bus, name: [*:0]const u8) bool {
        var err: dbus.DBusError = .{};
        dbus.dbus_error_init(&err);
        defer dbus.dbus_error_free(&err);
        const has_owner = dbus.dbus_bus_name_has_owner(self.connection, name, &err) != 0;
        if (dbus.dbus_error_is_set(&err) != 0) slog.warn("Failed to ask the session bus who owns '{s}': {s}", .{ name, errorText(&err) });
        return has_owner;
    }

    /// Logs its own failure, including the name being someone else's.
    pub fn requestName(self: *const Bus, name: [*:0]const u8) !void {
        var err: dbus.DBusError = .{};
        dbus.dbus_error_init(&err);
        defer dbus.dbus_error_free(&err);
        const result = dbus.dbus_bus_request_name(self.connection, name, dbus.DBUS_NAME_FLAG_DO_NOT_QUEUE, &err);
        if (result == dbus.DBUS_REQUEST_NAME_REPLY_PRIMARY_OWNER) return;
        slog.warn("Failed to take the session bus name '{s}': {s}", .{ name, if (dbus.dbus_error_is_set(&err) != 0) errorText(&err) else "already taken" });
        return error.RequestNameFailed;
    }

    /// Calls to `path` go to `handler` until the connection closes; doesn't log.
    pub fn serve(self: *const Bus, path: [*:0]const u8, handler: MethodHandler) !void {
        if (dbus.dbus_connection_register_object_path(self.connection, path, &OBJECT_VTABLE, @ptrCast(@constCast(handler))) == 0) return error.OutOfMemory;
    }
};

/// Writes a message's values in order; containers are opened into a Writer the caller keeps in place until it's closed.
pub const Writer = struct {
    iterator: dbus.DBusMessageIter = .{},

    pub fn init(message: *Message) Writer {
        var writer: Writer = .{};
        dbus.dbus_message_iter_init_append(message, &writer.iterator);
        return writer;
    }

    pub fn string(self: *Writer, text: [*:0]const u8) !void {
        try self.basic(dbus.DBUS_TYPE_STRING, @ptrCast(&text));
    }

    pub fn objectPath(self: *Writer, path: [*:0]const u8) !void {
        try self.basic(dbus.DBUS_TYPE_OBJECT_PATH, @ptrCast(&path));
    }

    pub fn boolean(self: *Writer, value: bool) !void {
        const dbus_value: dbus.dbus_bool_t = @intFromBool(value);
        try self.basic(dbus.DBUS_TYPE_BOOLEAN, @ptrCast(&dbus_value));
    }

    pub fn int32(self: *Writer, value: i32) !void {
        try self.basic(dbus.DBUS_TYPE_INT32, @ptrCast(&value));
    }

    pub fn uint32(self: *Writer, value: u32) !void {
        try self.basic(dbus.DBUS_TYPE_UINT32, @ptrCast(&value));
    }

    /// Into an array opened with signature "y".
    pub fn bytes(self: *Writer, values: []const u8) !void {
        const first: [*]const u8 = values.ptr;
        if (dbus.dbus_message_iter_append_fixed_array(&self.iterator, dbus.DBUS_TYPE_BYTE, @ptrCast(&first), @intCast(values.len)) == 0) return error.OutOfMemory;
    }

    /// `signature` names an array's elements or a variant's value, and is null for a struct or dict entry.
    pub fn open(self: *Writer, container_type: c_int, signature: ?[*:0]const u8, sub: *Writer) !void {
        sub.* = .{};
        if (dbus.dbus_message_iter_open_container(&self.iterator, container_type, signature, &sub.iterator) == 0) return error.OutOfMemory;
    }

    pub fn close(self: *Writer, sub: *Writer) !void {
        if (dbus.dbus_message_iter_close_container(&self.iterator, &sub.iterator) == 0) return error.OutOfMemory;
    }

    /// A dict entry of an "a{sv}" array: `key` and a variant holding `value` as `signature` says.
    pub fn property(self: *Writer, key: [*:0]const u8, comptime signature: [:0]const u8, value: anytype) !void {
        var entry: Writer = undefined;
        try self.open(dbus.DBUS_TYPE_DICT_ENTRY, null, &entry);
        try entry.string(key);
        var variant: Writer = undefined;
        try entry.open(dbus.DBUS_TYPE_VARIANT, signature, &variant);
        switch (signature[0]) {
            's' => try variant.string(value),
            'o' => try variant.objectPath(value),
            'b' => try variant.boolean(value),
            'i' => try variant.int32(value),
            'u' => try variant.uint32(value),
            else => @compileError("Writer.property doesn't write '" ++ signature ++ "'"),
        }
        try entry.close(&variant);
        try self.close(&entry);
    }

    fn basic(self: *Writer, value_type: c_int, value: *const anyopaque) !void {
        if (dbus.dbus_message_iter_append_basic(&self.iterator, value_type, value) == 0) return error.OutOfMemory;
    }
};

/// Reads a message's values in order; each read moves past the value, and a value of another type reads as null.
pub const Reader = struct {
    iterator: dbus.DBusMessageIter = .{},
    is_empty: bool = false,

    pub fn init(message: *Message) Reader {
        var reader: Reader = .{};
        reader.is_empty = dbus.dbus_message_iter_init(message, &reader.iterator) == 0;
        return reader;
    }

    pub fn argumentType(self: *Reader) c_int {
        if (self.is_empty) return dbus.DBUS_TYPE_INVALID;
        return dbus.dbus_message_iter_get_arg_type(&self.iterator);
    }

    /// A string or object path; borrows from the message.
    pub fn string(self: *Reader) ?[:0]const u8 {
        const argument_type = self.argumentType();
        if (argument_type != dbus.DBUS_TYPE_STRING and argument_type != dbus.DBUS_TYPE_OBJECT_PATH) return null;
        var text: [*:0]const u8 = undefined;
        dbus.dbus_message_iter_get_basic(&self.iterator, @ptrCast(&text));
        _ = dbus.dbus_message_iter_next(&self.iterator);
        return std.mem.span(text);
    }

    pub fn int32(self: *Reader) ?i32 {
        if (self.argumentType() != dbus.DBUS_TYPE_INT32) return null;
        var value: i32 = 0;
        dbus.dbus_message_iter_get_basic(&self.iterator, @ptrCast(&value));
        _ = dbus.dbus_message_iter_next(&self.iterator);
        return value;
    }

    pub fn uint32(self: *Reader) ?u32 {
        if (self.argumentType() != dbus.DBUS_TYPE_UINT32) return null;
        var value: u32 = 0;
        dbus.dbus_message_iter_get_basic(&self.iterator, @ptrCast(&value));
        _ = dbus.dbus_message_iter_next(&self.iterator);
        return value;
    }

    /// Into the array, struct, dict entry or variant here, then past it; null for a value that's none of those.
    pub fn enter(self: *Reader) ?Reader {
        switch (self.argumentType()) {
            dbus.DBUS_TYPE_ARRAY, dbus.DBUS_TYPE_STRUCT, dbus.DBUS_TYPE_DICT_ENTRY, dbus.DBUS_TYPE_VARIANT => {},
            else => return null,
        }
        var sub: Reader = .{};
        dbus.dbus_message_iter_recurse(&self.iterator, &sub.iterator);
        _ = dbus.dbus_message_iter_next(&self.iterator);
        return sub;
    }
};

/// Main thread only, as libdbus runs filters while dispatching.
var g_signal_handlers: [MAX_SIGNAL_HANDLERS]SignalHandler = undefined;
/// Main thread only.
var g_signal_handler_count: usize = 0;
/// Set while open, for the objects it serves.
var g_current: ?*const Bus = null;

/// The open bus, or null before it opens or after it closes.
pub fn current() ?*const Bus {
    return g_current;
}

pub fn setCurrent(bus: ?*const Bus) void {
    g_current = bus;
}

/// Every signal the connection gets is offered to `handler`, until the bus closes.
pub fn listen(handler: SignalHandler) !void {
    if (g_signal_handler_count == MAX_SIGNAL_HANDLERS) return error.TooManyHandlers;
    g_signal_handlers[g_signal_handler_count] = handler;
    g_signal_handler_count += 1;
}

/// Whether `message` is the signal `interface`.`member`.
pub fn isSignal(message: *Message, interface: []const u8, member: []const u8) bool {
    if (dbus.dbus_message_get_type(message) != dbus.DBUS_MESSAGE_TYPE_SIGNAL) return false;
    return namesMatch(message, interface, member);
}

/// Whether `message` calls `interface`.`member`; a call naming no interface matches any.
pub fn isCall(message: *Message, interface: []const u8, member: []const u8) bool {
    if (dbus.dbus_message_get_type(message) != dbus.DBUS_MESSAGE_TYPE_METHOD_CALL) return false;
    const message_member = dbus.dbus_message_get_member(message) orelse return false;
    if (!std.mem.eql(u8, std.mem.span(message_member), member)) return false;
    const message_interface = dbus.dbus_message_get_interface(message) orelse return true;
    return std.mem.eql(u8, std.mem.span(message_interface), interface);
}

fn namesMatch(message: *Message, interface: []const u8, member: []const u8) bool {
    const message_interface = dbus.dbus_message_get_interface(message) orelse return false;
    const message_member = dbus.dbus_message_get_member(message) orelse return false;
    return std.mem.eql(u8, std.mem.span(message_interface), interface) and std.mem.eql(u8, std.mem.span(message_member), member);
}

fn routeSignal(_: *dbus.DBusConnection, message: *Message, _: ?*anyopaque) callconv(.c) dbus.DBusHandlerResult {
    if (dbus.dbus_message_get_type(message) != dbus.DBUS_MESSAGE_TYPE_SIGNAL) return dbus.DBUS_HANDLER_RESULT_NOT_YET_HANDLED;
    for (g_signal_handlers[0..g_signal_handler_count]) |handler| {
        if (handler(message)) return dbus.DBUS_HANDLER_RESULT_HANDLED;
    }
    return dbus.DBUS_HANDLER_RESULT_NOT_YET_HANDLED;
}

fn routeMethodCall(_: *dbus.DBusConnection, message: *Message, user_data: ?*anyopaque) callconv(.c) dbus.DBusHandlerResult {
    const bus = g_current orelse return dbus.DBUS_HANDLER_RESULT_NOT_YET_HANDLED;
    const handler: MethodHandler = @ptrCast(@alignCast(user_data orelse return dbus.DBUS_HANDLER_RESULT_NOT_YET_HANDLED));
    return if (handler(bus, message)) dbus.DBUS_HANDLER_RESULT_HANDLED else dbus.DBUS_HANDLER_RESULT_NOT_YET_HANDLED;
}

fn errorText(err: *const dbus.DBusError) [:0]const u8 {
    const message = err.message orelse return "unknown error";
    return std.mem.span(message);
}
