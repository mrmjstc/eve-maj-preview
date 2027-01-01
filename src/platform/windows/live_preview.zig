//! Windows' live preview: a DWM thumbnail, which DWM keeps drawn by itself.
const win32 = @import("win32.zig");
const os_error = @import("os_error.zig");
const handles = @import("handles.zig");
const window_id = @import("../window_id.zig");
const geometry = @import("../../util/geometry.zig");

const OwnWindow = window_id.OwnWindow;
const Size = geometry.Size;
const WindowId = window_id.WindowId;

pub const FRAME_RATE_IS_SUPPORTED = false;
pub const ARE_LOST_TOGETHER = true;

pub const NativeEvent = void;

pub const LivePreview = struct {
    id: win32.HTHUMBNAIL,

    pub fn init(destination: OwnWindow, source: WindowId, size: Size) !LivePreview {
        var id: win32.HTHUMBNAIL = undefined;
        // Debug only, as a lost preview is tried again on every forced scan.
        try os_error.check(.debug, win32.DwmRegisterThumbnail(handles.hwndOf(destination.windowId()), handles.hwndOf(source), &id), error.DwmRegisterThumbnailFailed);
        errdefer _ = win32.DwmUnregisterThumbnail(id);
        const properties = thumbnailProperties(size, win32.DWM_TNP_VISIBLE | win32.DWM_TNP_RECTDESTINATION | win32.DWM_TNP_SOURCECLIENTAREAONLY);
        try os_error.check(.debug, win32.DwmUpdateThumbnailProperties(id, &properties), error.DwmUpdateThumbnailPropertiesFailed);
        return .{ .id = id };
    }

    pub fn resize(self: *LivePreview, size: Size) void {
        const properties = thumbnailProperties(size, win32.DWM_TNP_RECTDESTINATION);
        _ = win32.DwmUpdateThumbnailProperties(self.id, &properties);
    }

    pub fn deinit(self: *LivePreview) void {
        _ = win32.DwmUnregisterThumbnail(self.id);
    }

    /// Only a failed query counts: a minimized source still answers, with whatever size it reports.
    pub fn isLost(self: *const LivePreview) bool {
        var size: Size = undefined;
        return win32.DwmQueryThumbnailSourceSize(self.id, &size) != 0;
    }

    pub fn isStale(self: *const LivePreview) bool {
        _ = self;
        return false;
    }

    pub fn refresh(self: *const LivePreview) void {
        _ = self;
    }

    pub fn handleNativeEvent(self: *const LivePreview, event: NativeEvent) void {
        _ = self;
        _ = event;
    }
};

/// rcSource is ignored, as no flag asks for it, so the source's whole client area shows.
fn thumbnailProperties(size: Size, flags: u32) win32.DWM_THUMBNAIL_PROPERTIES {
    return .{
        .dwFlags = flags,
        .rcDestination = .{ .left = 0, .top = 0, .right = size.width, .bottom = size.height },
        .rcSource = .{ .left = 0, .top = 0, .right = 0, .bottom = 0 },
        .opacity = 255,
        .fVisible = win32.TRUE,
        .fSourceClientAreaOnly = win32.TRUE,
    };
}
