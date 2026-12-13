//! A panel redrawn into a bitmap, shared by the client list, the History, Map and Intel panels and their menus: its window, font, bitmap and redraw skipping; on Windows a layered popup or a framed window, on X11 an ARGB window.
const builtin = @import("builtin");

const impl = switch (builtin.os.tag) {
    .windows => @import("windows/panel_window.zig"),
    .linux => @import("x11/panel_window.zig"),
    else => @compileError("Unsupported OS"),
};

/// Every shown panel's rect but one's, for snapping to them.
pub const shownBounds = impl.shownBounds;
/// Windows only, for the Map Panel's framed window.
pub const ownerOf = impl.ownerOf;
pub const calcClientArea = impl.calcClientArea;
pub const hitTestFrame = impl.hitTestFrame;
/// X11 only: the main loop hands every X event, and each delivery that may be a panel's timer, here.
pub const handleXEvent = impl.handleXEvent;
pub const handleTimer = impl.handleTimer;
/// X11 only: where panel timers go, once before any panel starts one.
pub const setMailbox = impl.setMailbox;
/// What panels make their windows with: Windows' module handle, nothing on X11.
pub const Instance = impl.Instance;
pub const PanelWindow = impl.PanelWindow;
/// `PanelClass(Owner, class_name, handle).register(instance)`, once before a panel of the class is made; its input reaches `handle` on the owner.
pub const PanelClass = impl.PanelClass;
