//! The names of the style settings every overlay text repeats: position, offsets, colours and font.
pub const Fields = struct {
    position: []const u8,
    offset_x: []const u8,
    offset_y: []const u8,
    color: []const u8,
    font_size: []const u8,
    font_name: []const u8,
    font_weight: []const u8,
    bg_color: []const u8,

    /// A text with a section of its own: its style's names in `style`, its colour beside it.
    pub const nested: Fields = .{
        .position = "position",
        .offset_x = "offset_x",
        .offset_y = "offset_y",
        .color = "color",
        .font_size = "font_size",
        .font_name = "font_name",
        .font_weight = "font_weight",
        .bg_color = "bg_color",
    };

    /// The thumbnail's own overlays' names, e.g. `characterName` gives `characterNameFontSize`.
    pub fn camelCase(comptime prefix: []const u8) Fields {
        return .{
            .position = prefix ++ "Position",
            .offset_x = prefix ++ "OffsetX",
            .offset_y = prefix ++ "OffsetY",
            .color = prefix ++ "Color",
            .font_size = prefix ++ "FontSize",
            .font_name = prefix ++ "FontName",
            .font_weight = prefix ++ "FontWeight",
            .bg_color = prefix ++ "BgColor",
        };
    }
};
