//! The FreeType declarations the app uses, mirroring its C headers; FT_Pos is a C long, which c_long sizes for each OS.
pub const FT_Library = *opaque {};
pub const FT_Error = c_int;
/// 26.6 fixed point for positions and sizes.
pub const FT_Pos = c_long;

/// Skips a face's embedded bitmaps, which are often one-bit.
pub const FT_LOAD_NO_BITMAP: i32 = 1 << 3;
/// FreeType's own hinter, whatever hints the face carries.
pub const FT_LOAD_FORCE_AUTOHINT: i32 = 1 << 5;
/// FT_RENDER_MODE_LIGHT's hinting, which keeps glyph shapes and only snaps them vertically.
pub const FT_LOAD_TARGET_LIGHT: i32 = 1 << 16;
pub const FT_RENDER_MODE_NORMAL: c_uint = 0;
pub const FT_RENDER_MODE_LIGHT: c_uint = 1;
pub const FT_PIXEL_MODE_GRAY = 2;
pub const FT_STYLE_FLAG_ITALIC: c_long = 1 << 0;
pub const FT_STYLE_FLAG_BOLD: c_long = 1 << 1;

pub const FT_Generic = extern struct {
    data: ?*anyopaque,
    finalizer: ?*anyopaque,
};

pub const FT_BBox = extern struct { xMin: FT_Pos, yMin: FT_Pos, xMax: FT_Pos, yMax: FT_Pos };
pub const FT_Vector = extern struct { x: FT_Pos, y: FT_Pos };

pub const FT_Glyph_Metrics = extern struct {
    width: FT_Pos,
    height: FT_Pos,
    horiBearingX: FT_Pos,
    horiBearingY: FT_Pos,
    horiAdvance: FT_Pos,
    vertBearingX: FT_Pos,
    vertBearingY: FT_Pos,
    vertAdvance: FT_Pos,
};

pub const FT_Bitmap = extern struct {
    rows: c_uint,
    width: c_uint,
    /// Bytes from one row to the next; negative for a bitmap stored bottom-up.
    pitch: c_int,
    buffer: ?[*]u8,
    num_grays: c_ushort,
    pixel_mode: u8,
    palette_mode: u8,
    palette: ?*anyopaque,
};

/// Only the leading fields, read through FreeType's pointer; never allocated here.
pub const FT_GlyphSlotRec = extern struct {
    library: ?*anyopaque,
    face: ?*anyopaque,
    next: ?*anyopaque,
    glyph_index: c_uint,
    generic: FT_Generic,
    metrics: FT_Glyph_Metrics,
    linearHoriAdvance: c_long,
    linearVertAdvance: c_long,
    advance: FT_Vector,
    format: c_uint,
    bitmap: FT_Bitmap,
    bitmap_left: c_int,
    bitmap_top: c_int,
};

pub const FT_Size_Metrics = extern struct {
    x_ppem: c_ushort,
    y_ppem: c_ushort,
    x_scale: c_long,
    y_scale: c_long,
    ascender: FT_Pos,
    descender: FT_Pos,
    height: FT_Pos,
    max_advance: FT_Pos,
};

pub const FT_SizeRec = extern struct {
    face: ?*anyopaque,
    generic: FT_Generic,
    metrics: FT_Size_Metrics,
    internal: ?*anyopaque,
};

/// Only the leading fields, read through FreeType's pointer; never allocated here.
pub const FT_FaceRec = extern struct {
    num_faces: c_long,
    face_index: c_long,
    face_flags: c_long,
    style_flags: c_long,
    num_glyphs: c_long,
    family_name: ?[*:0]u8,
    style_name: ?[*:0]u8,
    num_fixed_sizes: c_int,
    available_sizes: ?*anyopaque,
    num_charmaps: c_int,
    charmaps: ?*anyopaque,
    generic: FT_Generic,
    bbox: FT_BBox,
    units_per_EM: c_ushort,
    ascender: c_short,
    descender: c_short,
    height: c_short,
    max_advance_width: c_short,
    max_advance_height: c_short,
    underline_position: c_short,
    underline_thickness: c_short,
    glyph: *FT_GlyphSlotRec,
    size: *FT_SizeRec,
    charmap: ?*anyopaque,
};

pub extern fn FT_Init_FreeType(library: *FT_Library) FT_Error;
pub extern fn FT_Done_FreeType(library: FT_Library) FT_Error;
pub extern fn FT_New_Memory_Face(library: FT_Library, file_base: [*]const u8, file_size: c_long, face_index: c_long, face: **FT_FaceRec) FT_Error;
pub extern fn FT_Done_Face(face: *FT_FaceRec) FT_Error;
pub extern fn FT_Set_Pixel_Sizes(face: *FT_FaceRec, pixel_width: c_uint, pixel_height: c_uint) FT_Error;
pub extern fn FT_Load_Char(face: *FT_FaceRec, char_code: c_ulong, load_flags: i32) FT_Error;
pub extern fn FT_Render_Glyph(slot: *FT_GlyphSlotRec, render_mode: c_uint) FT_Error;
pub extern fn FT_GlyphSlot_Embolden(slot: *FT_GlyphSlotRec) void;
pub extern fn FT_GlyphSlot_Oblique(slot: *FT_GlyphSlotRec) void;
