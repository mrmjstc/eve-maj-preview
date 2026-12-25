//! The desktop entries the app saves, its login autostart and its evemajpreview:// handler, and reading which handler mimeapps.list picks; no I/O.
const std = @import("std");

/// The autostart entry's file name.
pub const AUTOSTART_NAME = "eve-maj-preview.desktop";
/// Not the installer's menu entry, which the app doesn't own.
pub const URL_HANDLER_NAME = "eve-maj-preview-url-handler.desktop";
pub const URL_SCHEME_TYPE = "x-scheme-handler/evemajpreview";
const APP_NAME = "EVE-Maj Preview";
const ICON_NAME = "eve-maj-preview";

/// Starts `program` at login.
pub fn writeAutostart(writer: *std.Io.Writer, program: []const u8) !void {
    try writer.writeAll("[Desktop Entry]\nType=Application\nName=" ++ APP_NAME ++ "\nExec=");
    try writeExecArgument(writer, program);
    try writer.writeAll("\nIcon=" ++ ICON_NAME ++ "\nTerminal=false\nX-GNOME-Autostart-enabled=true\n");
}

/// Hands `program` each evemajpreview:// link; hidden from menus.
pub fn writeUrlHandler(writer: *std.Io.Writer, program: []const u8) !void {
    try writer.writeAll("[Desktop Entry]\nType=Application\nName=" ++ APP_NAME ++ "\nExec=");
    try writeExecArgument(writer, program);
    try writer.writeAll(" --protocol %u\nIcon=" ++ ICON_NAME ++ "\nTerminal=false\nNoDisplay=true\nMimeType=" ++ URL_SCHEME_TYPE ++ ";\n");
}

/// The first entry mimeapps.list's [Default Applications] gives `mime_type`, borrowed from `mimeapps`; null if it gives none.
pub fn defaultApplication(mimeapps: []const u8, mime_type: []const u8) ?[]const u8 {
    var is_in_defaults = false;
    var lines = std.mem.splitScalar(u8, mimeapps, '\n');
    while (lines.next()) |raw_line| {
        const line = std.mem.trim(u8, raw_line, " \t\r");
        if (line.len > 0 and line[0] == '[') {
            is_in_defaults = std.mem.eql(u8, line, "[Default Applications]");
            continue;
        }
        if (!is_in_defaults) continue;
        const separator_index = std.mem.findScalar(u8, line, '=') orelse continue;
        if (!std.mem.eql(u8, std.mem.trim(u8, line[0..separator_index], " \t"), mime_type)) continue;
        // A list, most preferred first.
        var entries = std.mem.splitScalar(u8, std.mem.trim(u8, line[separator_index + 1 ..], " \t"), ';');
        const first = entries.first();
        return if (first.len == 0) null else first;
    }
    return null;
}

/// Quoted as the Desktop Entry spec asks of an Exec argument, then escaped again as a string value, which doubles each backslash.
fn writeExecArgument(writer: *std.Io.Writer, argument: []const u8) !void {
    try writer.writeByte('"');
    for (argument) |byte| {
        switch (byte) {
            '"', '`', '$' => {
                try writer.writeAll("\\\\");
                try writer.writeByte(byte);
            },
            '\\' => try writer.writeAll("\\\\\\\\"),
            // A lone % would start a field code.
            '%' => try writer.writeAll("%%"),
            // A desktop file's value can't hold a line break.
            '\n', '\r' => return error.InvalidPath,
            else => try writer.writeByte(byte),
        }
    }
    try writer.writeByte('"');
}

const testing = std.testing;

fn execArgument(buffer: []u8, argument: []const u8) ![]const u8 {
    var writer: std.Io.Writer = .fixed(buffer);
    try writeExecArgument(&writer, argument);
    return writer.buffered();
}

test "a plain path is only quoted" {
    var buffer: [64]u8 = undefined;
    try testing.expectEqualStrings("\"/home/pilot/eve maj/eve-maj-preview\"", try execArgument(&buffer, "/home/pilot/eve maj/eve-maj-preview"));
}

test "quotes, dollars, backticks, backslashes and percents are escaped for Exec" {
    var buffer: [64]u8 = undefined;
    try testing.expectEqualStrings("\"/a\\\\\"b\\\\$c\\\\`d\\\\\\\\e%%f\"", try execArgument(&buffer, "/a\"b$c`d\\e%f"));
}

test "a path with a line break can't go in an Exec line" {
    var buffer: [64]u8 = undefined;
    try testing.expectError(error.InvalidPath, execArgument(&buffer, "/a\nb"));
}

test "the autostart entry runs the program at login" {
    var buffer: [512]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    try writeAutostart(&writer, "/opt/eve-maj-preview");
    try testing.expectEqualStrings(
        "[Desktop Entry]\nType=Application\nName=EVE-Maj Preview\nExec=\"/opt/eve-maj-preview\"\nIcon=eve-maj-preview\nTerminal=false\nX-GNOME-Autostart-enabled=true\n",
        writer.buffered(),
    );
}

test "the URL handler passes each link after --protocol" {
    var buffer: [512]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    try writeUrlHandler(&writer, "/opt/eve-maj-preview");
    try testing.expectEqualStrings(
        "[Desktop Entry]\nType=Application\nName=EVE-Maj Preview\nExec=\"/opt/eve-maj-preview\" --protocol %u\nIcon=eve-maj-preview\nTerminal=false\nNoDisplay=true\nMimeType=x-scheme-handler/evemajpreview;\n",
        writer.buffered(),
    );
}

test "the default is the first of its list under Default Applications" {
    const mimeapps = "[Added Associations]\nx-scheme-handler/evemajpreview=other.desktop;\n\n[Default Applications]\ntext/plain=kate.desktop\nx-scheme-handler/evemajpreview = mine.desktop;other.desktop;\n";
    try testing.expectEqualStrings("mine.desktop", defaultApplication(mimeapps, URL_SCHEME_TYPE).?);
}

test "a type only in Added Associations has no default" {
    try testing.expectEqual(null, defaultApplication("[Added Associations]\nx-scheme-handler/evemajpreview=other.desktop;\n", URL_SCHEME_TYPE));
    try testing.expectEqual(null, defaultApplication("[Default Applications]\nx-scheme-handler/evemajpreview=\n", URL_SCHEME_TYPE));
}
