//! The General tab's Logs and Prices page: reading EVE's logs, then what mined ore is worth; main thread only.
const ui = @import("ui");
const chatlog = @import("chatlog.zig");
const mining = @import("mining.zig");
const window_mod = @import("../window.zig");

const Window = window_mod.Window;

pub fn show(window: *Window, context: *ui.Frame) !void {
    var columns = try window.widgets.openColumns(context, .src(@src()));
    try chatlog.show(window, context);
    try columns.next(context);
    try mining.show(window, context);
    try columns.close(context);
}
