//! Positions saved by a DPI-unaware process (old profiles, EVE-O, EVE-X and EVE-APM imports), scaled for the monitor they're on.
const win32 = @import("../platform/win32.zig");
const monitor_id = @import("../platform/monitor_id.zig");
const characters = @import("characters.zig");

const Position = characters.Position;

/// Kept as they are where the OS doesn't virtualize DPI, as no DPI-unaware process saved them scaled there.
pub fn scalePosition(position: Position) Position {
    if (!monitor_id.VIRTUALIZES_DPI) return position;
    const monitor = monitor_id.MonitorId.nearestTo(.{ .x = position.x, .y = position.y });
    const scale = win32.dpiToScale(if (monitor) |nearest| nearest.dpi() else win32.USER_DEFAULT_SCREEN_DPI);
    return .{ .x = win32.scalePixels(position.x, scale), .y = win32.scalePixels(position.y, scale) };
}
