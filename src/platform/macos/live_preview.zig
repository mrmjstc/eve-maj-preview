//! macOS's live preview: a ScreenCaptureKit stream of the client's window, scaled by the system and drawn into the picture's window.
const native = @import("native.zig");
const window_id = @import("../window_id.zig");
const geometry = @import("../../util/geometry.zig");

const OwnWindow = window_id.OwnWindow;
const Size = geometry.Size;
const WindowId = window_id.WindowId;

pub const NativeEvent = void;

pub const LivePreview = struct {
    destination: OwnWindow,

    /// The picture follows once the system has started the stream.
    pub fn start(destination: OwnWindow, source: WindowId, size: Size) !LivePreview {
        if (!native.maj_capture_start(destination.toInt(), source.toInt(), size.width, size.height)) return error.ScreenRecordingNotAllowed;
        return .{ .destination = destination };
    }

    pub fn resize(self: *const LivePreview, size: Size) void {
        native.maj_capture_resize(self.destination.toInt(), size.width, size.height);
    }

    pub fn stop(self: *const LivePreview) void {
        native.maj_capture_stop(self.destination.toInt());
    }

    pub fn isLost(self: *const LivePreview) bool {
        return native.maj_capture_is_lost(self.destination.toInt());
    }

    pub fn handleNativeEvent(_: *LivePreview, _: NativeEvent) void {}
};
