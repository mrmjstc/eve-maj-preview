//! What the configuration window asks the main loop to run between its frames.
/// Posted as an AppEvent, so none runs inside a tray handler or a frame; no command carries a pointer, since any process can post one.
pub const Command = enum {
    /// Runs the window's loop, which returns once it closes.
    open,
    /// Save and Discard restart subsystems or replace documents the frame is reading.
    save,
    discard,
    save_and_close,
    discard_and_close,
    /// Whatever the profile menu queued in profiles.zig.
    profile_action,
    /// Picker results wait in Pickers.takeAll.
    picked,
    /// Load results wait in Portraits.takeAll.
    portrait_loaded,
    /// Another language was picked: the window takes its width and title.
    fit_language,
    /// The update check started as the window opened has finished; the frame it draws shows what it found.
    update_checked,
    /// Update Now's download moved on, or it stopped; the update notice shows how far it got.
    update_progress,
    /// Update Now handed over to the new version, so the app exits.
    update_ready,
};
