//! X11's keys are named and parsed by the US layout, as virtual_keys' names are, so no layout is read.
pub fn typedCharacter(_: u32) ?u32 {
    return null;
}

pub fn keyWithScanCode(_: u8) ?u32 {
    return null;
}

pub fn keyTyping(_: u21) ?u32 {
    return null;
}
