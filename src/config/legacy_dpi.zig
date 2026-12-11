//! Positions saved by a DPI-unaware process (old profiles, EVE-O, EVE-X and EVE-APM imports), scaled for the monitor they're on.
const builtin = @import("builtin");
const win32 = @import("../platform/win32.zig");
const characters = @import("characters.zig");

const Position = characters.Position;

/// Kept as they are off Windows, the only place a DPI-unaware process saved them.
pub fn scalePosition(position: Position) Position {
    if (builtin.os.tag != .windows) return position;
    const scale = win32.dpiToScale(win32.dpiForPoint(.{ .x = position.x, .y = position.y }));
    return .{ .x = win32.scalePixels(position.x, scale), .y = win32.scalePixels(position.y, scale) };
}
