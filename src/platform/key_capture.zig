//! A key or button a hotkey field records, decoded from the OS's messages with the details recording needs.
pub const KeyDown = struct {
    /// A `virtual_keys.zig` code.
    key: u32,
    /// Windows' extended-key flag, which the numpad's own keys have clear; always false on X11.
    is_extended: bool,
};

pub const KeyUp = struct {
    /// A `virtual_keys.zig` code.
    key: u32,
    /// The Shift release Windows fakes before a Shift+Numpad press while NumLock is on.
    is_fake_shift: bool,
};

pub const CaptureInput = union(enum) {
    key_down: KeyDown,
    key_up: KeyUp,
    /// A mouse button a hotkey can bind, as its virtual key: the middle or a side button.
    button_up: u32,
    /// `window_event.WHEEL_NOTCH` per notch, positive away from the user.
    wheel: i16,
};
