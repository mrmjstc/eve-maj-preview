//! libxcb's declarations, for requests Xlib has no call for.
const std = @import("std");

/// Hands a request's error back with its reply, rather than queueing it as an event nothing reads.
pub const XCB_REQUEST_CHECKED = 1 << 0;

pub const xcb_connection_t = opaque {};
pub const xcb_extension_t = extern struct { name: [*:0]const u8, global_id: c_int };
pub const xcb_query_extension_reply_t = extern struct { response_type: u8, pad0: u8, sequence: u16, length: u32, present: u8, major_opcode: u8, first_event: u8, first_error: u8 };
pub const xcb_protocol_request_t = extern struct { count: usize, ext: *xcb_extension_t, opcode: u8, isvoid: u8 };
pub const xcb_generic_error_t = extern struct { response_type: u8, error_code: u8, sequence: u16, resource_id: u32, minor_code: u16, major_code: u8, pad0: u8, pad: [5]u32, full_sequence: u32 };

/// Never null: a failed connection is one whose xcb_connection_has_error is set.
pub extern "xcb" fn xcb_connect(display_name: ?[*:0]const u8, screen: ?*c_int) *xcb_connection_t;
pub extern "xcb" fn xcb_connection_has_error(connection: *xcb_connection_t) c_int;
pub extern "xcb" fn xcb_disconnect(connection: *xcb_connection_t) void;
/// Owned by libxcb.
pub extern "xcb" fn xcb_get_extension_data(connection: *xcb_connection_t, extension: *xcb_extension_t) ?*const xcb_query_extension_reply_t;
/// `vector` must have two writable iovecs before it; 0 if the connection has failed.
pub extern "xcb" fn xcb_send_request(connection: *xcb_connection_t, flags: c_int, vector: [*]std.posix.iovec, request: *const xcb_protocol_request_t) c_uint;
/// The reply and the error are malloc'd, for the caller to free.
pub extern "xcb" fn xcb_wait_for_reply(connection: *xcb_connection_t, request: c_uint, reply_error: *?*xcb_generic_error_t) ?*anyopaque;
