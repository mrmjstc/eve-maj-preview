//! Speaking one alert aloud: SAPI on Windows, speech-dispatcher's spd-say on Linux.
const builtin = @import("builtin");

const impl = switch (builtin.os.tag) {
    .windows => @import("windows/speech.zig"),
    else => @import("linux/speech.zig"),
};

/// `speak(io, allocator, text)`: blocks until spoken; every method runs on the thread that speaks.
/// `setVolume(percent)`: for the phrases after.
/// `setRate(rate)`: for the phrases after, from -10 to 10.
pub const Voice = impl.Voice;
