//! A terminal window showing the debug log, unless the app was started from a terminal, whose stderr shows it already.
const debug_terminal = @import("debug_terminal.zig");

pub fn show(_: *const fn () void) !bool {
    if (!debug_terminal.hasOwnTerminal()) try debug_terminal.open();
    return false;
}

pub fn hide() void {
    debug_terminal.close();
}

pub fn write(lines: []const u8) bool {
    if (!debug_terminal.isOpen()) return false;
    debug_terminal.write(lines);
    return true;
}

pub fn close() void {
    debug_terminal.close();
}
