//! The libdbus declarations the app uses, mirroring dbus/dbus.h for 64-bit Linux.
pub const DBusConnection = opaque {};
pub const DBusMessage = opaque {};
pub const dbus_bool_t = u32;

pub const DBusError = extern struct {
    name: ?[*:0]const u8 = null,
    message: ?[*:0]const u8 = null,
    /// libdbus's five one-bit fields.
    dummy_bits: c_uint = 0,
    padding1: ?*anyopaque = null,
};

/// Opaque to callers but sized by them, as libdbus expects one on the stack.
pub const DBusMessageIter = extern struct {
    dummy1: ?*anyopaque = null,
    dummy2: ?*anyopaque = null,
    dummy3: u32 = 0,
    dummy4: c_int = 0,
    dummy5: c_int = 0,
    dummy6: c_int = 0,
    dummy7: c_int = 0,
    dummy8: c_int = 0,
    dummy9: c_int = 0,
    dummy10: c_int = 0,
    dummy11: c_int = 0,
    pad1: c_int = 0,
    pad2: ?*anyopaque = null,
    pad3: ?*anyopaque = null,
};

pub const DBusHandlerResult = c_int;
pub const DBUS_HANDLER_RESULT_HANDLED: DBusHandlerResult = 0;
pub const DBUS_HANDLER_RESULT_NOT_YET_HANDLED: DBusHandlerResult = 1;

pub const DBusDispatchStatus = c_int;
pub const DBUS_DISPATCH_DATA_REMAINS: DBusDispatchStatus = 0;

pub const DBUS_BUS_SESSION: c_int = 0;

pub const DBUS_NAME_FLAG_DO_NOT_QUEUE: c_uint = 0x4;
pub const DBUS_REQUEST_NAME_REPLY_PRIMARY_OWNER: c_int = 1;

pub const DBUS_MESSAGE_TYPE_METHOD_CALL: c_int = 1;
pub const DBUS_MESSAGE_TYPE_SIGNAL: c_int = 4;

pub const DBUS_TYPE_INVALID: c_int = 0;
pub const DBUS_TYPE_BYTE: c_int = 'y';
pub const DBUS_TYPE_BOOLEAN: c_int = 'b';
pub const DBUS_TYPE_INT32: c_int = 'i';
pub const DBUS_TYPE_UINT32: c_int = 'u';
pub const DBUS_TYPE_STRING: c_int = 's';
pub const DBUS_TYPE_OBJECT_PATH: c_int = 'o';
pub const DBUS_TYPE_ARRAY: c_int = 'a';
pub const DBUS_TYPE_VARIANT: c_int = 'v';
pub const DBUS_TYPE_STRUCT: c_int = 'r';
pub const DBUS_TYPE_DICT_ENTRY: c_int = 'e';

pub const DBusHandleMessageFunction = *const fn (connection: *DBusConnection, message: *DBusMessage, user_data: ?*anyopaque) callconv(.c) DBusHandlerResult;
pub const DBusFreeFunction = *const fn (memory: ?*anyopaque) callconv(.c) void;
pub const DBusObjectPathUnregisterFunction = *const fn (connection: *DBusConnection, user_data: ?*anyopaque) callconv(.c) void;
pub const DBusObjectPathMessageFunction = DBusHandleMessageFunction;

pub const DBusObjectPathVTable = extern struct {
    unregister_function: ?DBusObjectPathUnregisterFunction = null,
    message_function: ?DBusObjectPathMessageFunction = null,
    pad1: ?*anyopaque = null,
    pad2: ?*anyopaque = null,
    pad3: ?*anyopaque = null,
    pad4: ?*anyopaque = null,
};

pub extern "dbus-1" fn dbus_error_init(err: *DBusError) void;
pub extern "dbus-1" fn dbus_error_free(err: *DBusError) void;
pub extern "dbus-1" fn dbus_error_is_set(err: *const DBusError) dbus_bool_t;

pub extern "dbus-1" fn dbus_bus_get_private(bus_type: c_int, err: *DBusError) ?*DBusConnection;
pub extern "dbus-1" fn dbus_bus_request_name(connection: *DBusConnection, name: [*:0]const u8, flags: c_uint, err: *DBusError) c_int;
pub extern "dbus-1" fn dbus_bus_name_has_owner(connection: *DBusConnection, name: [*:0]const u8, err: *DBusError) dbus_bool_t;
pub extern "dbus-1" fn dbus_bus_add_match(connection: *DBusConnection, rule: [*:0]const u8, err: ?*DBusError) void;

pub extern "dbus-1" fn dbus_connection_set_exit_on_disconnect(connection: *DBusConnection, exit_on_disconnect: dbus_bool_t) void;
pub extern "dbus-1" fn dbus_connection_close(connection: *DBusConnection) void;
pub extern "dbus-1" fn dbus_connection_unref(connection: *DBusConnection) void;
pub extern "dbus-1" fn dbus_connection_get_unix_fd(connection: *DBusConnection, fd: *c_int) dbus_bool_t;
pub extern "dbus-1" fn dbus_connection_read_write(connection: *DBusConnection, timeout_milliseconds: c_int) dbus_bool_t;
pub extern "dbus-1" fn dbus_connection_dispatch(connection: *DBusConnection) DBusDispatchStatus;
pub extern "dbus-1" fn dbus_connection_flush(connection: *DBusConnection) void;
pub extern "dbus-1" fn dbus_connection_send(connection: *DBusConnection, message: *DBusMessage, serial: ?*u32) dbus_bool_t;
pub extern "dbus-1" fn dbus_connection_send_with_reply_and_block(connection: *DBusConnection, message: *DBusMessage, timeout_milliseconds: c_int, err: *DBusError) ?*DBusMessage;
pub extern "dbus-1" fn dbus_connection_add_filter(connection: *DBusConnection, function: DBusHandleMessageFunction, user_data: ?*anyopaque, free_data_function: ?DBusFreeFunction) dbus_bool_t;
pub extern "dbus-1" fn dbus_connection_register_object_path(connection: *DBusConnection, path: [*:0]const u8, vtable: *const DBusObjectPathVTable, user_data: ?*anyopaque) dbus_bool_t;

pub extern "dbus-1" fn dbus_message_new_method_call(destination: ?[*:0]const u8, path: [*:0]const u8, interface: ?[*:0]const u8, method: [*:0]const u8) ?*DBusMessage;
pub extern "dbus-1" fn dbus_message_new_method_return(method_call: *DBusMessage) ?*DBusMessage;
pub extern "dbus-1" fn dbus_message_new_error(reply_to: *DBusMessage, error_name: [*:0]const u8, error_message: ?[*:0]const u8) ?*DBusMessage;
pub extern "dbus-1" fn dbus_message_unref(message: *DBusMessage) void;
pub extern "dbus-1" fn dbus_message_get_type(message: *DBusMessage) c_int;
pub extern "dbus-1" fn dbus_message_get_interface(message: *DBusMessage) ?[*:0]const u8;
pub extern "dbus-1" fn dbus_message_get_member(message: *DBusMessage) ?[*:0]const u8;

pub extern "dbus-1" fn dbus_message_iter_init(message: *DBusMessage, iter: *DBusMessageIter) dbus_bool_t;
pub extern "dbus-1" fn dbus_message_iter_init_append(message: *DBusMessage, iter: *DBusMessageIter) void;
pub extern "dbus-1" fn dbus_message_iter_append_basic(iter: *DBusMessageIter, value_type: c_int, value: *const anyopaque) dbus_bool_t;
pub extern "dbus-1" fn dbus_message_iter_append_fixed_array(iter: *DBusMessageIter, element_type: c_int, value: *const anyopaque, n_elements: c_int) dbus_bool_t;
pub extern "dbus-1" fn dbus_message_iter_open_container(iter: *DBusMessageIter, container_type: c_int, contained_signature: ?[*:0]const u8, sub: *DBusMessageIter) dbus_bool_t;
pub extern "dbus-1" fn dbus_message_iter_close_container(iter: *DBusMessageIter, sub: *DBusMessageIter) dbus_bool_t;
pub extern "dbus-1" fn dbus_message_iter_get_arg_type(iter: *DBusMessageIter) c_int;
pub extern "dbus-1" fn dbus_message_iter_get_basic(iter: *DBusMessageIter, value: *anyopaque) void;
pub extern "dbus-1" fn dbus_message_iter_next(iter: *DBusMessageIter) dbus_bool_t;
pub extern "dbus-1" fn dbus_message_iter_recurse(iter: *DBusMessageIter, sub: *DBusMessageIter) void;
