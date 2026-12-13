//! Decoding a JPEG or PNG, e.g. a character portrait or an alliance logo, into RGBA pixels: WIC on Windows, stb_image on Linux.
const builtin = @import("builtin");

const impl = switch (builtin.os.tag) {
    .windows => @import("windows/wic.zig"),
    .linux => @import("linux/image.zig"),
    else => @compileError("Unsupported OS"),
};

/// `pixels`: RGBA, `width` * 4 bytes a row, freed by `deinit(allocator)`.
pub const Decoded = impl.Decoded;
/// `decodeRgba(allocator, encoded)`: the first frame, refusing images over 1024 pixels a side; doesn't log.
pub const decodeRgba = impl.decodeRgba;
