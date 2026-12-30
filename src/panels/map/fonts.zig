//! The map's fonts: the theme's for its cards and controls, and the settings' own for the names on it.
const std = @import("std");
const text = @import("../../platform/text.zig");
const config_mod = @import("../../config.zig");
const legend_card = @import("legend_card.zig");
const look = @import("look.zig");
const panel_chrome = @import("../panel_chrome.zig");
const popup_menu = @import("../popup_menu.zig");
const theme_mod = @import("../theme.zig");

const CachedFont = text.CachedFont;
const Font = panel_chrome.Font;
const Theme = theme_mod.Theme;
const Writer = panel_chrome.Writer;

/// Borrows from CachedFonts for one render.
pub const MapFonts = struct {
    chrome: panel_chrome.Text,
    /// A picked segment's label and the cards' headings.
    strong_font: Font,
    /// Null while no menu or suggestions show.
    menu: ?popup_menu.Fonts,
    /// The title card's heading.
    heading_font: Font,
    heading_height: i32,
    /// The systems' names.
    label_font: Font,
    label_height: i32,
    /// The regions' names.
    title_font: Font,
    title_height: i32,

    pub fn legendFonts(self: *const MapFonts) legend_card.Fonts {
        return .{ .chrome = self.chrome, .strong_font = self.strong_font };
    }
};

pub const CachedFonts = struct {
    /// Smaller than the panels' own fonts, so more names fit.
    label: CachedFont = .{},
    title: CachedFont = .{},
    /// The cards' and controls' text, in the theme's font rather than the panel's.
    body: CachedFont = .{},
    small: CachedFont = .{},
    strong: CachedFont = .{},
    heading: CachedFont = .{},

    /// `allocator` is the one ensure was given.
    pub fn deinit(self: *CachedFonts, allocator: std.mem.Allocator) void {
        self.label.deinit(allocator);
        self.title.deinit(allocator);
        self.body.deinit(allocator);
        self.small.deinit(allocator);
        self.strong.deinit(allocator);
        self.heading.deinit(allocator);
    }

    pub fn ensure(self: *CachedFonts, allocator: std.mem.Allocator, theme: *const Theme, map_settings: *const config_mod.MapPanel) !void {
        const map_face = theme.fonts.face(map_settings.font_name);
        try self.label.ensure(allocator, "Map Panel labels", map_face, map_settings.font_size, map_settings.font_weight);
        try self.title.ensure(allocator, "Map Panel title", map_face, look.TITLE_FONT_SIZE, .bold);
        try panel_chrome.ensureFont(&self.body, allocator, "Map Panel text", theme.fonts.body);
        try panel_chrome.ensureFont(&self.small, allocator, "Map Panel small text", theme.fonts.small);
        try panel_chrome.ensureFont(&self.strong, allocator, "Map Panel strong text", theme.fonts.strong);
        try panel_chrome.ensureFont(&self.heading, allocator, "Map Panel heading", theme.fonts.heading);
    }

    /// Null if a font couldn't be created, which leaves the map without text; `menu` is null while no menu shows.
    pub fn loadedFonts(self: *const CachedFonts, writer: *Writer, menu: ?popup_menu.Fonts) ?MapFonts {
        const name_font = self.body.font() orelse return null;
        const small_font = self.small.font() orelse return null;
        const strong_font = self.strong.font() orelse return null;
        const heading_font = self.heading.font() orelse return null;
        const label_font = self.label.font() orelse return null;
        const title_font = self.title.font() orelse return null;
        writer.select(small_font);
        const small_height = writer.lineHeight();
        writer.select(heading_font);
        const heading_height = writer.lineHeight();
        writer.select(title_font);
        const title_height = writer.lineHeight();
        writer.select(name_font);
        const chrome: panel_chrome.Text = .{
            .name_font = name_font,
            .small_font = small_font,
            .name_height = writer.lineHeight(),
            .small_height = small_height,
        };
        writer.select(label_font);
        return .{
            .chrome = chrome,
            .strong_font = strong_font,
            .menu = menu,
            .heading_font = heading_font,
            .heading_height = heading_height,
            .label_font = label_font,
            .label_height = writer.lineHeight(),
            .title_font = title_font,
            .title_height = title_height,
        };
    }
};

/// What the names' font depends on.
pub fn hashLabelFont(hasher: *std.hash.Wyhash, config: *const config_mod.Config) void {
    const map_settings = &config.map_panel;
    // The theme can draw another face than the one set.
    hasher.update(std.mem.asBytes(&config.panel_theme));
    hasher.update(map_settings.font_name);
    hasher.update(std.mem.asBytes(&map_settings.font_size));
    hasher.update(std.mem.asBytes(&map_settings.font_weight));
}

/// For LabelSprites.useFont.
pub fn labelFontSignature(config: *const config_mod.Config) u64 {
    var hasher: std.hash.Wyhash = .init(7);
    hashLabelFont(&hasher, config);
    return hasher.final();
}
