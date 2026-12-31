//! Draws what the Client List and the History, Map and Intel panels share, so they can't drift apart: their fonts, header, frame, group headings, scrollbar and text.
const std = @import("std");
const panel_window = @import("../platform/panel_window.zig");
const fonts_mod = @import("../platform/fonts.zig");
const text_mod = @import("../platform/text.zig");
const overlay_bitmap = @import("../platform/overlay_bitmap.zig");
const geometry = @import("../util/geometry.zig");
const glyphs = @import("glyphs.zig");
const list_look = @import("list_look.zig");
const panel_header = @import("panel_header.zig");
const scroll = @import("scroll.zig");
const theme_mod = @import("theme.zig");
const pixel_buffer = @import("../util/pixel_buffer.zig");
const utf8 = @import("../util/utf8.zig");

const Rect = geometry.Rect;
const Canvas = pixel_buffer.Canvas;
const OverlayBitmap = overlay_bitmap.OverlayBitmap;
const PanelWindow = panel_window.PanelWindow;
const Theme = theme_mod.Theme;

/// What Writer.select takes, for callers that hold their own fonts.
pub const Font = text_mod.Font;

pub const MAX_TEXT_LENGTH: usize = 160;
/// Between a header's title and count, and between a summary's runs.
const HEADER_TEXT_GAP: i32 = 6;
const PILL_PADDING_X: i32 = 5;
const SUMMARY_DOT_RADIUS: i32 = 3;
const ELLIPSIS = "...";

pub const Text = struct {
    name_font: Font,
    small_font: Font,
    name_height: i32,
    small_height: i32,
};

/// The header's fonts: the theme's, whatever font the panel's rows use.
pub const HeaderFonts = struct {
    title: text_mod.CachedFont = .{},
    small: text_mod.CachedFont = .{},

    pub fn ensure(self: *HeaderFonts, allocator: std.mem.Allocator, theme: *const Theme) !void {
        try ensureFont(&self.title, allocator, "panel header", theme.fonts.title);
        try ensureFont(&self.small, allocator, "panel header small", theme.fonts.small);
    }

    pub fn deinit(self: *HeaderFonts, allocator: std.mem.Allocator) void {
        self.title.deinit(allocator);
        self.small.deinit(allocator);
    }
};

/// What a panel's header shows.
pub const Header = struct {
    theme: *const Theme,
    layout: panel_header.Layout,
    /// Borrowed for the draw.
    title: []const u8,
    /// Muted after the title, such as a count; borrowed for the draw, empty for none.
    count: []const u8 = "",
    is_collapsed: bool,
    hovered: ?panel_header.Hit,
    /// The buttons that are on: pin while the panel stays on top, mute while sounds are off and lock while the panel is locked.
    lit: std.EnumSet(panel_header.Action) = .empty,
    /// The profile's, for a lit button.
    accent: u32,
};

/// A coloured stretch of a collapsed header's summary.
pub const Run = struct {
    /// Borrowed for the draw; UTF-8.
    text: []const u8,
    color: u32,
    /// Behind the text, as a pill; null for none.
    fill: ?u32 = null,
};

/// What heads a group of a list's rows.
pub const GroupHeading = struct {
    /// The name starts at its left and the count ends at its right.
    box: Rect,
    /// Borrowed for the draw; UTF-8.
    name: []const u8,
    color: u32,
    /// After the name, such as a system's security; borrowed for the draw, empty for none.
    suffix: []const u8 = "",
    suffix_color: u32 = 0,
    rule_color: u32,
    row_count: usize,
};

/// Each UTF-8 character of `content`, a stray byte as one of its own.
const Characters = struct {
    /// Borrowed for the walk.
    content: []const u8,
    index: usize = 0,

    fn next(self: *Characters) ?[]const u8 {
        if (self.index >= self.content.len) return null;
        const length = std.unicode.utf8ByteSequenceLength(self.content[self.index]) catch 1;
        const start = self.index;
        self.index = @min(self.content.len, start + length);
        return self.content[start..self.index];
    }
};

/// Text drawn into a frame in a selected font: select a font, then draw and measure in it.
pub const Writer = struct {
    pen: text_mod.Pen,
    theme: *const Theme,
    /// Null until select, and for a font that couldn't be made, which then draws and measures nothing.
    font: ?Font = null,

    pub fn init(bitmap: *const OverlayBitmap, theme: *const Theme) Writer {
        return .{ .pen = bitmap.pen(), .theme = theme };
    }

    pub fn select(self: *Writer, font: ?Font) void {
        self.font = font;
    }

    /// The same, drawing into `canvas`, such as a band of its own that clips a scrolled list.
    pub fn onCanvas(self: *const Writer, canvas: Canvas) Writer {
        return .{ .pen = .{ .canvas = canvas }, .theme = self.theme, .font = self.font };
    }

    /// Ignores `color`'s alpha byte; UTF-8, as chat and intel names can be.
    pub fn draw(self: *const Writer, content: []const u8, x: i32, y: i32, color: u32) void {
        const font = self.font orelse return;
        self.pen.draw(font, content, x, y, color & 0x00FF_FFFF);
    }

    /// Cut short with "..." to fit `max_width` pixels; returns the width drawn.
    pub fn drawFitted(self: *const Writer, content: []const u8, x: i32, y: i32, color: u32, max_width: i32) i32 {
        const whole_width = self.width(content);
        if (whole_width <= max_width) {
            self.draw(content, x, y, color);
            return whole_width;
        }
        const ellipsis_width = self.width(ELLIPSIS);
        if (ellipsis_width >= max_width) return 0;
        const prefix = content[0..utf8.fittedLength(content, self, max_width - ellipsis_width)];
        const prefix_width = self.width(prefix);
        self.draw(prefix, x, y, color);
        self.draw(ELLIPSIS, x + prefix_width, y, color);
        return prefix_width + ellipsis_width;
    }

    /// `spacing` pixels after each character.
    pub fn drawSpaced(self: *const Writer, content: []const u8, x: i32, y: i32, color: u32, spacing: i32) void {
        const font = self.font orelse return;
        var left = x;
        var characters: Characters = .{ .content = content };
        while (characters.next()) |character| {
            self.pen.draw(font, character, left, y, color & 0x00FF_FFFF);
            left += font.measure(character).width + spacing;
        }
    }

    /// As drawSpaced draws it.
    pub fn spacedWidth(self: *const Writer, content: []const u8, spacing: i32) i32 {
        const font = self.font orelse return 0;
        var total: i32 = 0;
        var characters: Characters = .{ .content = content };
        while (characters.next()) |character| total += font.measure(character).width + spacing;
        return total;
    }

    pub fn width(self: *const Writer, content: []const u8) i32 {
        const font = self.font orelse return 0;
        return font.measure(content).width;
    }

    pub fn lineHeight(self: *const Writer) i32 {
        const font = self.font orelse return 0;
        return font.lineHeight();
    }
};

/// A list panel's frame with its body and header drawn; the caller draws the rest, then calls finish.
pub const Frame = struct {
    /// Borrows the panel's bitmap.
    bitmap: *OverlayBitmap,
    writer: Writer,
    canvas: Canvas,
    /// Where a collapsed panel's summary starts.
    summary_left: i32,
};

/// Selects the panel's font in the frame's writer.
pub fn beginFrame(panel: *PanelWindow, fonts: *const HeaderFonts, header: *const Header, width: i32, height: i32) !Frame {
    const bitmap = try panel.beginFrame(width, height);
    const canvas = bitmap.canvas();
    const theme = header.theme;
    pixel_buffer.fillRect(canvas, 0, 0, canvas.width, canvas.height, theme.colors.background);
    fillHeader(canvas, header);
    var writer: Writer = .init(bitmap, theme);
    const summary_left = drawHeaderText(canvas, &writer, fonts, header);
    writer.select(panel.font().font());
    return .{ .bitmap = bitmap, .writer = writer, .canvas = canvas, .summary_left = summary_left };
}

/// The panel's font and its small font, for the smaller text under a row.
pub fn ensureFonts(panel: *PanelWindow, theme: *const Theme, font_name: []const u8, font_size: i32, font_weight: fonts_mod.Weight) !void {
    const face = theme.fonts.face(font_name);
    try panel.ensureFont("panel", face, font_size, font_weight);
    try panel.ensureSmallFont("panel small", face, list_look.smallFontSize(font_size), font_weight);
}

/// `context` names the font in the log.
pub fn ensureFont(cached: *text_mod.CachedFont, allocator: std.mem.Allocator, context: []const u8, font: theme_mod.Font) !void {
    try cached.ensure(allocator, context, font.face, font.size, font.weight);
}

/// A collapsed panel's summary from `left` to `right` in the small header font, a gap between runs, cut short where it runs out of room.
pub fn drawSummary(canvas: Canvas, writer: *Writer, fonts: *const HeaderFonts, left: i32, right: i32, runs: []const Run) void {
    const small_font = fonts.small.font() orelse return;
    writer.select(small_font);
    const text_height = writer.lineHeight();
    const y = @divTrunc(writer.theme.header.height - text_height, 2);
    var x = left;
    for (runs) |run| {
        if (run.text.len == 0) continue;
        if (x >= right) return;
        const inset: i32 = if (run.fill != null) PILL_PADDING_X else 0;
        if (run.fill) |fill| {
            const pill_width = @min(writer.width(run.text) + 2 * inset, right - x);
            pixel_buffer.fillRoundedBox(canvas, .fromSized(.{
                .left = x,
                .top = y - 1,
                .width = pill_width,
                .height = text_height + 2,
            }), writer.theme.small_radius, fill);
        }
        x += writer.drawFitted(run.text, x + inset, y, run.color, right - x - 2 * inset) + 2 * inset + HEADER_TEXT_GAP;
    }
}

/// A dot before a summary, as the active client has; returns where text after it starts.
pub fn drawSummaryDot(canvas: Canvas, theme: *const Theme, left: i32, dot_color: u32) i32 {
    pixel_buffer.fillCircle(canvas, left + SUMMARY_DOT_RADIUS, @divTrunc(theme.header.height, 2), @floatFromInt(SUMMARY_DOT_RADIUS), dot_color);
    return left + 2 * SUMMARY_DOT_RADIUS + HEADER_TEXT_GAP;
}

/// Its name and suffix, a rule, then how many rows it heads, in the selected font.
pub fn drawGroupHeading(canvas: Canvas, writer: *const Writer, heading: GroupHeading) void {
    const box = heading.box;
    const y = box.top + @divTrunc(box.height() - writer.lineHeight(), 2);
    var count_buffer: [list_look.COUNT_TEXT_MAX]u8 = undefined;
    const count_text = list_look.countText(&count_buffer, heading.row_count);
    const count_left = box.right - writer.width(count_text);
    writer.draw(count_text, count_left, y, writer.theme.colors.muted);

    const text_right = count_left - list_look.GROUP_HEADING_GAP;
    var x = box.left + writer.drawFitted(heading.name, box.left, y, heading.color, text_right - box.left);
    if (heading.suffix.len > 0) {
        x += list_look.SECURITY_GAP;
        if (x < text_right) x += writer.drawFitted(heading.suffix, x, y, heading.suffix_color, text_right - x);
    }
    const rule_top = box.top + @divTrunc(box.height(), 2);
    pixel_buffer.fillBox(canvas, .{ .left = x + list_look.GROUP_HEADING_GAP, .top = rule_top, .right = text_right, .bottom = rule_top + 1 }, heading.rule_color);
}

/// Nothing while the whole list fits; `is_lit` while it's under the cursor or dragged.
pub fn drawScrollbar(canvas: Canvas, theme: *const Theme, view: scroll.View, is_lit: bool) void {
    const thumb = view.thumb() orelse return;
    pixel_buffer.fillRoundedBox(canvas, thumb, theme.small_radius, if (is_lit) theme.colors.lit_scrollbar else theme.colors.scrollbar);
}

/// What a header's pixels depend on, for a panel's render signature.
pub fn hashHeader(hasher: *std.hash.Wyhash, header: *const Header) void {
    hasher.update(std.mem.asBytes(&header.theme));
    hasher.update(header.title);
    hasher.update(header.count);
    hasher.update(std.mem.asBytes(&header.is_collapsed));
    hasher.update(std.mem.asBytes(&header.lit.bits.mask));
    hasher.update(std.mem.asBytes(&header.accent));
    const hovered = header.hovered orelse return;
    switch (hovered) {
        .collapse => hasher.update("collapse"),
        .button => |action| hasher.update(@tagName(action)),
    }
}

/// The last of a frame's drawing: the border over it all.
pub fn finish(canvas: Canvas, theme: *const Theme) void {
    pixel_buffer.drawRoundedFrame(canvas, theme.window_radius, theme.colors.border);
}

/// The bar, its divider while expanded, the hovered button's fill and the glyphs.
fn fillHeader(canvas: Canvas, header: *const Header) void {
    const layout = &header.layout;
    const theme = header.theme;
    const height = theme.header.height;
    pixel_buffer.fillRect(canvas, 0, 0, canvas.width, @intCast(height), theme.colors.chrome);
    if (!header.is_collapsed) pixel_buffer.fillRect(canvas, 0, @intCast(height - 1), canvas.width, 1, theme.colors.divider);
    if (theme.header.hovered_fill) |fill| {
        if (header.hovered) |hit| {
            if (layout.boxOf(hit)) |lit_box| pixel_buffer.fillRoundedBox(canvas, lit_box, theme.radius, fill);
        }
    }
    drawGlyphIn(canvas, layout.collapse, if (header.is_collapsed) theme.glyphs.collapsed else theme.glyphs.expanded, glyphColor(header, .collapse));
    for (layout.buttons[0..layout.button_count], layout.actions[0..layout.button_count]) |button, action| {
        const is_lit = header.lit.contains(action);
        // The padlock's shape says it's locked, as in EVE.
        const glyph_color = if (is_lit and action != .lock) theme.accentOr(header.accent) else glyphColor(header, .{ .button = action });
        drawGlyphIn(canvas, button, actionGlyph(theme, action, is_lit), glyph_color);
    }
}

fn glyphColor(header: *const Header, hit: panel_header.Hit) u32 {
    const style = &header.theme.header;
    return if (panel_header.sameHit(header.hovered, hit)) style.hovered_glyph else style.glyph;
}

/// The title, then its count; returns where a collapsed panel's summary starts, a gap after them.
fn drawHeaderText(canvas: Canvas, writer: *Writer, fonts: *const HeaderFonts, header: *const Header) i32 {
    const layout = &header.layout;
    const theme = header.theme;
    const height = theme.header.height;
    const title_font = fonts.title.font() orelse return layout.title_left;
    writer.select(title_font);
    const title_y = @divTrunc(height - writer.lineHeight(), 2);
    const title_width = writer.drawFitted(header.title, layout.title_left, title_y, theme.colors.title, layout.content_right - layout.title_left);
    if (theme.header.underline) |underline_color| {
        pixel_buffer.fillBox(canvas, .fromSized(.{ .left = layout.title_left, .top = height - 1, .width = title_width, .height = 1 }), underline_color);
    }
    var x = layout.title_left + title_width + HEADER_TEXT_GAP;
    if (header.count.len == 0) return x;
    const small_font = fonts.small.font() orelse return x;
    writer.select(small_font);
    x += writer.drawFitted(header.count, x, @divTrunc(height - writer.lineHeight(), 2), theme.colors.muted, layout.content_right - x) + HEADER_TEXT_GAP;
    return x;
}

fn drawGlyphIn(canvas: Canvas, glyph_box: Rect, glyph: glyphs.Glyph, glyph_color: u32) void {
    const inset = @divTrunc(glyph_box.width() - glyphs.SIZE, 2);
    glyphs.draw(canvas, glyph, glyph_box.left + inset, glyph_box.top + inset, glyph_color);
}

/// Mute shows what it's doing: a struck speaker while lit.
fn actionGlyph(theme: *const Theme, action: panel_header.Action, is_lit: bool) glyphs.Glyph {
    return switch (action) {
        .pin => .pin,
        .clear => .delete,
        .mute => if (is_lit) .muted else .speaker,
        .menu => theme.glyphs.menu,
        .lock => if (is_lit) theme.glyphs.locked else theme.glyphs.unlocked,
    };
}
