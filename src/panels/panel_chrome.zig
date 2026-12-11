//! Draws what the Client List and the History, Map and Intel panels share, so they can't drift apart: their fonts, header, frame and text.
const std = @import("std");
const win32 = @import("../platform/win32.zig");
const gdi_overlay = @import("../platform/gdi_overlay.zig");
const panel_window = @import("../platform/panel_window.zig");
const fonts_mod = @import("../platform/fonts.zig");
const text_mod = @import("../platform/text.zig");
const thumbnail_windows = @import("../platform/thumbnail_windows.zig");
const drawn_text = @import("drawn_text.zig");
const glyphs = @import("glyphs.zig");
const list_look = @import("list_look.zig");
const palette = @import("../palette.zig");
const panel_header = @import("panel_header.zig");
const box = @import("../util/box.zig");
const pixel_buffer = @import("../util/pixel_buffer.zig");
const utf8 = @import("../util/utf8.zig");
const recorder = @import("../diagnostics/recorder.zig");

const Box = box.Box;
const Canvas = pixel_buffer.Canvas;
const Font = text_mod.Font;
const FontWeight = fonts_mod.FontWeight;
const OverlayBitmap = thumbnail_windows.OverlayBitmap;
const PanelWindow = panel_window.PanelWindow;

pub const TextRecorder = recorder.Recorder(drawn_text.Record);

pub const MAX_TEXT_LENGTH: usize = 160;
const HEADER_BUTTON_RADIUS: usize = palette.RADIUS;
/// Between a header's title and count, and between a summary's runs.
const HEADER_TEXT_GAP: i32 = 6;
const PILL_PADDING_X: i32 = 5;
const PILL_RADIUS: usize = palette.SMALL_RADIUS;
const SUMMARY_DOT_RADIUS: i32 = 3;
const ELLIPSIS = "...";

pub const Text = struct {
    name_font: Font,
    small_font: Font,
    name_height: i32,
    small_height: i32,
};

/// The header's fonts: the configuration window's, whatever font the panel's rows use.
pub const HeaderFonts = struct {
    title: text_mod.CachedFont = .{},
    small: text_mod.CachedFont = .{},

    pub fn ensure(self: *HeaderFonts, allocator: std.mem.Allocator) !void {
        try self.title.ensure(allocator, "panel header", palette.SEMIBOLD_FACE, palette.FONT_SIZE, .regular);
        try self.small.ensure(allocator, "panel header small", palette.FACE, palette.SMALL_FONT_SIZE, .regular);
    }

    pub fn deinit(self: *HeaderFonts, allocator: std.mem.Allocator) void {
        self.title.deinit(allocator);
        self.small.deinit(allocator);
    }
};

/// What a panel's header shows.
pub const Header = struct {
    layout: panel_header.Layout,
    /// Borrowed for the draw.
    title: []const u8,
    /// Muted after the title, such as a count; borrowed for the draw, empty for none.
    count: []const u8 = "",
    is_collapsed: bool,
    hovered: ?panel_header.Hit,
    /// Drawn in `accent`, as pin is while the panel stays on top and mute while sounds are off.
    lit: std.EnumSet(panel_header.Action) = .empty,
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

/// Text drawn into a frame in a selected font, as GDI draws it: select a font, then draw and measure in it.
pub const Writer = struct {
    pen: text_mod.Pen,
    /// Null until select, and for a font that couldn't be made, which then draws and measures nothing.
    font: ?Font = null,

    pub fn init(bitmap: *const OverlayBitmap) Writer {
        return .{ .pen = thumbnail_windows.penFor(bitmap) };
    }

    /// Puts back the bitmap's own font, which can't be deleted while it's selected when the settings change it.
    pub fn deinit(self: *const Writer) void {
        self.pen.deinit();
    }

    /// Before drawing on the canvas under text already drawn.
    pub fn flush(self: *const Writer) void {
        self.pen.flush();
    }

    pub fn select(self: *Writer, font: ?Font) void {
        self.font = font;
    }

    /// Ignores `color`'s alpha byte; UTF-8, as chat and intel names can be.
    pub fn draw(self: *Writer, content: []const u8, x: i32, y: i32, color: u32) void {
        const font = self.font orelse return;
        self.pen.draw(font, content, x, y, color & 0x00FF_FFFF);
        self.record(content, x, y, color);
    }

    /// For text drawn some other way than draw, e.g. the client list's laser glyphs, in the selected font.
    pub fn record(self: *const Writer, content: []const u8, x: i32, y: i32, color: u32) void {
        const font = self.font orelse return;
        if (g_record) |text_record| text_record.add(content, x, y, color, self.pen.realizedFont(font));
    }

    /// Cut short with "..." to fit `max_width` pixels; returns the width drawn.
    pub fn drawFitted(self: *Writer, content: []const u8, x: i32, y: i32, color: u32, max_width: i32) i32 {
        var out: [MAX_TEXT_LENGTH]u8 = undefined;
        const fitted = self.fit(&out, content, @max(0, max_width));
        self.draw(fitted, x, y, color);
        return self.width(fitted);
    }

    pub fn width(self: *Writer, content: []const u8) i32 {
        const font = self.font orelse return 0;
        return self.pen.measure(font, content[0..utf8.prefixLength(content, MAX_TEXT_LENGTH)]).width;
    }

    pub fn lineHeight(self: *Writer) i32 {
        const font = self.font orelse return 0;
        return self.pen.measure(font, "Ag").height;
    }

    /// The longest prefix of `content` plus "..." that fits `max_width`, or all of it if it fits; never cut mid-character.
    fn fit(self: *Writer, out: *[MAX_TEXT_LENGTH]u8, content: []const u8, max_width: i32) []const u8 {
        const whole = utf8.prefixLength(content, MAX_TEXT_LENGTH - ELLIPSIS.len);
        if (self.width(content[0..whole]) <= max_width) return content[0..whole];
        const budget = max_width - self.width(ELLIPSIS);
        if (budget <= 0) return out[0..0];
        var low: usize = 0;
        var high: usize = whole;
        while (low < high) {
            const middle = (low + high + 1) / 2;
            const candidate = utf8.prefixLength(content, middle);
            if (candidate > low and self.width(content[0..candidate]) <= budget) {
                low = candidate;
            } else {
                high = middle - 1;
            }
        }
        @memcpy(out[0..low], content[0..low]);
        @memcpy(out[low..][0..ELLIPSIS.len], ELLIPSIS);
        return out[0 .. low + ELLIPSIS.len];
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

    /// Deferred straight after beginFrame, so a failed draw doesn't leave the panel's font selected or its text recording.
    pub fn end(self: *const Frame) void {
        self.writer.deinit();
        stopRecording();
    }
};

/// Set only while the state file is on; main thread only.
var g_recorder: ?*TextRecorder = null;
/// The rendering panel's record, while g_recorder is set; main thread only.
var g_record: ?*drawn_text.Record = null;

/// Leaves the panel's font selected and its text recording, both of which Frame.end undoes.
pub fn beginFrame(panel: *PanelWindow, fonts: *const HeaderFonts, header: *const Header, width: i32, height: i32) !Frame {
    const bitmap = try panel.beginFrame(width, height);
    startRecording(panel.recordKey());
    const canvas = bitmap.canvas();
    fillBody(canvas);
    fillHeader(canvas, header);
    var writer: Writer = .init(bitmap);
    const summary_left = drawHeaderText(&writer, fonts, header);
    writer.select(panel.font.handle);
    return .{ .bitmap = bitmap, .writer = writer, .canvas = canvas, .summary_left = summary_left };
}

/// Null stops recording; `text_recorder` must outlive the setting.
pub fn setRecorder(text_recorder: ?*TextRecorder) void {
    g_recorder = text_recorder;
    g_record = null;
}

/// Until stopRecording, what the draw functions draw goes into the record under `key`, PanelWindow.recordKey, while a recorder is set.
pub fn startRecording(key: usize) void {
    const text_recorder = g_recorder orelse return;
    g_record = text_recorder.begin(key);
}

pub fn stopRecording() void {
    g_record = null;
}

/// The panel's font and its small font, for the smaller text under a row.
pub fn ensureFonts(panel: *PanelWindow, font_name: []const u8, font_size: i32, font_weight: FontWeight) !void {
    try panel.ensureFont("panel", font_name, font_size, font_weight);
    try panel.ensureSmallFont("panel small", font_name, list_look.smallFontSize(font_size), font_weight);
}

/// What to pass restoreFont once drawing is done, as a font still selected into the DC can't be deleted when the settings change.
pub fn selectFont(panel: *const PanelWindow, dc: win32.HDC) ?win32.HANDLE {
    return if (panel.font.handle) |font| win32.SelectObject(dc, font) else null;
}

pub fn restoreFont(dc: win32.HDC, old_font: ?win32.HANDLE) void {
    if (old_font) |font| _ = win32.SelectObject(dc, font);
}

/// A collapsed panel's summary from `left` to `right` in the small header font, a gap between runs, cut short where it runs out of room.
pub fn drawSummary(canvas: Canvas, writer: *Writer, fonts: *const HeaderFonts, left: i32, right: i32, runs: []const Run) void {
    const small_font = fonts.small.handle orelse return;
    writer.select(small_font);
    const text_height = writer.lineHeight();
    const y = @divTrunc(panel_header.HEIGHT - text_height, 2);
    var x = left;
    for (runs) |run| {
        if (run.text.len == 0) continue;
        if (x >= right) return;
        const inset: i32 = if (run.fill != null) PILL_PADDING_X else 0;
        if (run.fill) |fill| {
            const pill_width = @min(writer.width(run.text) + 2 * inset, right - x);
            pixel_buffer.fillRoundedBox(canvas, .{
                .left = x,
                .top = y - 1,
                .right = x + pill_width,
                .bottom = y + text_height + 1,
            }, PILL_RADIUS, fill);
        }
        x += writer.drawFitted(run.text, x + inset, y, run.color, right - x - 2 * inset) + 2 * inset + HEADER_TEXT_GAP;
    }
}

/// A dot before a summary, as the active client has; returns where text after it starts.
pub fn drawSummaryDot(canvas: Canvas, left: i32, dot_color: u32) i32 {
    pixel_buffer.fillCircle(canvas, left + SUMMARY_DOT_RADIUS, @divTrunc(panel_header.HEIGHT, 2), @floatFromInt(SUMMARY_DOT_RADIUS), dot_color);
    return left + 2 * SUMMARY_DOT_RADIUS + HEADER_TEXT_GAP;
}

/// What a header's pixels depend on, for a panel's render signature.
pub fn hashHeader(hasher: *std.hash.Wyhash, header: *const Header) void {
    hasher.update(header.title);
    hasher.update(header.count);
    hasher.update(std.mem.asBytes(&header.is_collapsed));
    hasher.update(std.mem.asBytes(&header.lit.bits.mask));
    hasher.update(std.mem.asBytes(&header.accent));
    const hovered = header.hovered orelse return;
    switch (hovered) {
        .chevron => hasher.update("chevron"),
        .button => |action| hasher.update(@tagName(action)),
    }
}

/// The last of a frame's drawing: GDI text's alpha, then the rounded border over it all.
pub fn finish(canvas: Canvas) void {
    pixel_buffer.fixTextAlpha(canvas);
    pixel_buffer.drawRoundedFrame(canvas, list_look.CORNER_RADIUS, list_look.BORDER);
}

/// Ignores `color`'s alpha byte.
pub fn drawLine(dc: win32.HDC, text: []const u8, x: i32, y: i32, color: u32) void {
    gdi_overlay.drawText(MAX_TEXT_LENGTH, dc, x, y, text, color & 0x00FF_FFFF);
    recordText(dc, text, x, y, color);
}

/// Like drawLine, for text that may not be ASCII.
pub fn drawWideLine(dc: win32.HDC, text: []const u8, x: i32, y: i32, color: u32) void {
    gdi_overlay.drawTextUtf8(MAX_TEXT_LENGTH, dc, x, y, text, color & 0x00FF_FFFF);
    recordText(dc, text, x, y, color);
}

/// For text drawn some other way than drawLine, e.g. the map's haloed labels.
pub fn recordText(dc: win32.HDC, text: []const u8, x: i32, y: i32, color: u32) void {
    if (g_record) |record| record.add(text, x, y, color, gdi_overlay.selectedFont(dc));
}

/// Cut short with "..." to fit `max_width` pixels, as UTF-8, which chat can be; returns the width drawn.
pub fn drawFitted(dc: win32.HDC, text: []const u8, x: i32, y: i32, color: u32, max_width: i32) i32 {
    var out: [MAX_TEXT_LENGTH:0]u8 = undefined;
    const fitted = gdi_overlay.truncateUtf8ToFit(MAX_TEXT_LENGTH, dc, &out, text, @intCast(@max(0, max_width)));
    drawWideLine(dc, fitted, x, y, color);
    return gdi_overlay.measureTextSizeUtf8(MAX_TEXT_LENGTH, dc, fitted).cx;
}

pub fn lineHeight(dc: win32.HDC) i32 {
    return gdi_overlay.measureTextSize(MAX_TEXT_LENGTH, dc, "Ag").cy;
}

pub fn textWidth(dc: win32.HDC, text: []const u8) i32 {
    return @intCast(gdi_overlay.measureTextWidth(MAX_TEXT_LENGTH, dc, text));
}

/// Like textWidth, for text that may not be ASCII, as intel and alliance names can be.
pub fn wideTextWidth(dc: win32.HDC, text: []const u8) i32 {
    return gdi_overlay.measureTextSizeUtf8(MAX_TEXT_LENGTH, dc, text).cx;
}

/// Behind a panel's rows; the header draws over it.
fn fillBody(canvas: Canvas) void {
    pixel_buffer.fillRect(canvas, 0, 0, canvas.width, canvas.height, list_look.PANEL);
}

/// The bar, its divider while expanded, the hovered button's fill and the glyphs.
fn fillHeader(canvas: Canvas, header: *const Header) void {
    const layout = &header.layout;
    pixel_buffer.fillRect(canvas, 0, 0, canvas.width, @intCast(panel_header.HEIGHT), palette.CHROME);
    if (!header.is_collapsed) pixel_buffer.fillRect(canvas, 0, @intCast(panel_header.HEIGHT - 1), canvas.width, 1, list_look.DIVIDER);
    if (header.hovered) |hit| {
        if (layout.boxOf(hit)) |lit_box| pixel_buffer.fillRoundedBox(canvas, lit_box, HEADER_BUTTON_RADIUS, palette.SURFACE);
    }
    const chevron_glyph: glyphs.Glyph = if (header.is_collapsed) .chevron_right else .chevron_down;
    drawGlyphIn(canvas, layout.chevron, chevron_glyph, if (panel_header.sameHit(header.hovered, .chevron)) palette.TEXT else palette.MUTED);
    for (layout.buttons[0..layout.button_count], layout.actions[0..layout.button_count]) |button, action| {
        const glyph_color = if (header.lit.contains(action)) header.accent else if (panel_header.sameHit(header.hovered, .{ .button = action })) palette.TEXT else palette.MUTED;
        drawGlyphIn(canvas, button, actionGlyph(action, header.lit.contains(action)), glyph_color);
    }
}

/// The title, then its count; returns where a collapsed panel's summary starts, a gap after them.
fn drawHeaderText(writer: *Writer, fonts: *const HeaderFonts, header: *const Header) i32 {
    const layout = &header.layout;
    const title_font = fonts.title.handle orelse return layout.title_left;
    writer.select(title_font);
    const title_y = @divTrunc(panel_header.HEIGHT - writer.lineHeight(), 2);
    var x = layout.title_left + writer.drawFitted(header.title, layout.title_left, title_y, palette.TEXT, layout.content_right - layout.title_left) + HEADER_TEXT_GAP;
    if (header.count.len == 0) return x;
    const small_font = fonts.small.handle orelse return x;
    writer.select(small_font);
    x += writer.drawFitted(header.count, x, @divTrunc(panel_header.HEIGHT - writer.lineHeight(), 2), palette.MUTED, layout.content_right - x) + HEADER_TEXT_GAP;
    return x;
}

fn drawGlyphIn(canvas: Canvas, glyph_box: Box, glyph: glyphs.Glyph, glyph_color: u32) void {
    const inset = @divTrunc(panel_header.BUTTON_SIZE - glyphs.SIZE, 2);
    glyphs.draw(canvas, glyph, glyph_box.left + inset, glyph_box.top + inset, glyph_color);
}

/// Mute shows what it's doing: a struck speaker while lit.
fn actionGlyph(action: panel_header.Action, is_lit: bool) glyphs.Glyph {
    return switch (action) {
        .pin => .pin,
        .clear => .delete,
        .mute => if (is_lit) .muted else .speaker,
        .menu => .more,
    };
}
