//! Positions saved by a DPI-unaware process (old profiles, EVE-O, EVE-X and EVE-APM imports), scaled for the monitor they're on.
const monitor_id = @import("../platform/monitor_id.zig");
const geometry = @import("../util/geometry.zig");
const characters = @import("characters.zig");

const Position = characters.Position;

/// Kept as they are where the OS doesn't virtualize DPI, as no DPI-unaware process saved them scaled there.
pub fn scalePosition(position: Position) Position {
    if (!monitor_id.VIRTUALIZES_DPI) return position;
    const monitor: ?monitor_id.MonitorId = .nearestTo(.{ .x = position.x, .y = position.y });
    const scale = geometry.dpiToScale(if (monitor) |nearest| nearest.dpi() else geometry.DEFAULT_DPI);
    return .{ .x = geometry.scalePixels(position.x, scale), .y = geometry.scalePixels(position.y, scale) };
}
