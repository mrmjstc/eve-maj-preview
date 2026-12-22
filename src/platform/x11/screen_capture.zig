//! X11's side of hiding windows from screen capture, which it can't do.
pub const IS_SUPPORTED = false;

pub fn setHidden(is_hidden: bool) void {
    _ = is_hidden;
}
