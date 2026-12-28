//! The monitor's name in the EDID it reports about itself.
const std = @import("std");

const HEADER = [_]u8{ 0x00, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x00 };
/// Where the four descriptors start, and the size of each.
const FIRST_DESCRIPTOR = 54;
const DESCRIPTOR_SIZE = 18;
const DESCRIPTOR_COUNT = 4;
/// Opens a descriptor holding the monitor's name; its text follows the reserved byte after it.
const NAME_TAG = [_]u8{ 0x00, 0x00, 0x00, 0xFC };
const TEXT_OFFSET = 5;

/// Borrows from `edid`; null if it isn't one, or gives no name.
pub fn monitorName(edid: []const u8) ?[]const u8 {
    if (edid.len < FIRST_DESCRIPTOR + DESCRIPTOR_COUNT * DESCRIPTOR_SIZE or !std.mem.startsWith(u8, edid, &HEADER)) return null;
    for (0..DESCRIPTOR_COUNT) |index| {
        const descriptor = edid[FIRST_DESCRIPTOR + index * DESCRIPTOR_SIZE ..][0..DESCRIPTOR_SIZE];
        if (!std.mem.startsWith(u8, descriptor, &NAME_TAG)) continue;
        // A name shorter than its field ends in a newline, then spaces.
        const text = std.mem.trim(u8, std.mem.sliceTo(descriptor[TEXT_OFFSET..], '\n'), " \x00");
        return if (text.len > 0 and std.unicode.utf8ValidateSlice(text)) text else null;
    }
    return null;
}

const testing = std.testing;

fn testEdid(descriptor_index: usize, text: *const [DESCRIPTOR_SIZE - TEXT_OFFSET]u8) [128]u8 {
    var edid: [128]u8 = @splat(0);
    edid[0..HEADER.len].* = HEADER;
    const descriptor = edid[FIRST_DESCRIPTOR + descriptor_index * DESCRIPTOR_SIZE ..];
    descriptor[0..NAME_TAG.len].* = NAME_TAG;
    descriptor[TEXT_OFFSET..][0..text.len].* = text.*;
    return edid;
}

test "the name is found in whichever descriptor holds it" {
    try testing.expectEqualStrings("EA244WMi", monitorName(&testEdid(1, "EA244WMi\n    ")).?);
    try testing.expectEqualStrings("DELL U2720QXL", monitorName(&testEdid(3, "DELL U2720QXL")).?);
}

test "an EDID that is cut short, blank or nameless gives no name" {
    const edid = testEdid(0, "EA244WMi\n    ");
    try testing.expectEqual(null, monitorName(edid[0..100]));
    try testing.expectEqual(null, monitorName(&testEdid(0, "\n            ")));
    try testing.expectEqual(null, monitorName(&@as([128]u8, @splat(0))));
}
