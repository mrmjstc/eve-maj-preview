//! Decodes a JPEG or PNG with the vendored stb_image, as on Linux.
const image = @import("../linux/image.zig");

pub const decodeRgba = image.decodeRgba;
