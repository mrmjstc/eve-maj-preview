//! Playing one alert sound file to its end: Media Foundation and winmm on Windows, PulseAudio's paplay on Linux.
const builtin = @import("builtin");

const impl = switch (builtin.os.tag) {
    .windows => @import("windows/sound_player.zig"),
    .linux => @import("linux/sound_player.zig"),
    else => @compileError("Unsupported OS"),
};

/// `init` and `deinit` on the thread that plays; `play(io, allocator, path, volume_percent)` blocks until the sound ends.
pub const SoundPlayer = impl.SoundPlayer;
