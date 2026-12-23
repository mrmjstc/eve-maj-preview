//! macOS's side of hiding windows from screen capture, which it can't do, as ScreenCaptureKit takes every window.
pub const IS_SUPPORTED = false;

pub fn setHidden(_: bool) void {}
