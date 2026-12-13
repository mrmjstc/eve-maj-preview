//! The desktop entries the app saves, such as its login autostart; no I/O.
const std = @import("std");

/// The autostart entry's file name.
pub const AUTOSTART_NAME = "eve-maj-preview.desktop";
const APP_NAME = "EVE-Maj Preview";
const ICON_NAME = "eve-maj-preview";

/// Starts `program` at login.
pub fn writeAutostart(writer: *std.Io.Writer, program: []const u8) !void {
    try writer.writeAll("[Desktop Entry]\nType=Application\nName=" ++ APP_NAME ++ "\nExec=");
    try writeExecArgument(writer, program);
    try writer.writeAll("\nIcon=" ++ ICON_NAME ++ "\nTerminal=false\nX-GNOME-Autostart-enabled=true\n");
}

/// Quoted as the Desktop Entry spec asks of an Exec argument, then escaped again as a string value, which doubles each backslash.
fn writeExecArgument(writer: *std.Io.Writer, argument: []const u8) !void {
    try writer.writeByte('"');
    for (argument) |c| {
        switch (c) {
            '"', '`', '$' => {
                try writer.writeAll("\\\\");
                try writer.writeByte(c);
            },
            '\\' => try writer.writeAll("\\\\\\\\"),
            // A lone % would start a field code.
            '%' => try writer.writeAll("%%"),
            // A desktop file's value can't hold a line break.
            '\n', '\r' => return error.InvalidPath,
            else => try writer.writeByte(c),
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
