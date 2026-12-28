//! Numeric bounds, declared once per settings type in `ranges`, enforced by `clamp` and read by the config dialog's sliders.
const std = @import("std");
const log = @import("../log.zig");

const slog = log.Scoped("config");

/// A panel's or the thumbnails' wait before hiding.
pub const HIDE_DEBOUNCE_MS = .{ 0, 5000 };
/// 20% of 255 up to fully opaque; below that, thumbnails and overlays effectively vanish.
pub const OPACITY = .{ 51, 255 };
pub const FONT_SIZE = .{ 6, 72 };
pub const PERCENT = .{ 0, 100 };
pub const WINDOW_SECONDS = .{ 1, 3600 };
/// How far any text (labels, overlays, notifications) can be nudged from its anchor, in pixels.
pub const TEXT_OFFSET = .{ -500, 500 };
/// Every place a window can have, as Windows and X11 both keep its coordinates in 16 bits.
pub const SCREEN_POSITION = .{ std.math.minInt(i16), std.math.maxInt(i16) };
/// Every length that fits between two of those places.
pub const SCREEN_EXTENT = .{ 1, SCREEN_POSITION[1] - SCREEN_POSITION[0] };
/// The largest a single window (thumbnail, panel) may be: one 4K monitor.
pub const MAX_WINDOW_WIDTH = 3840;
pub const MAX_WINDOW_HEIGHT = 2160;

/// Also validates every nested setting that has a validate() of its own.
pub fn clamp(comptime R: type, value: *R) void {
    if (@hasDecl(R, "ranges")) {
        inline for (@typeInfo(@TypeOf(R.ranges)).@"struct".field_names) |name| {
            const field = &@field(value, name);
            if (@typeInfo(@TypeOf(field.*)) == .optional) {
                if (field.*) |*set| clampField(R, name, set);
            } else {
                clampField(R, name, field);
            }
        }
    }
    const info = @typeInfo(R).@"struct";
    inline for (info.field_names, info.field_types) |name, F| {
        if (comptime hasValidate(F)) {
            @field(value, name).validate();
        } else if (comptime @typeInfo(F) == .optional) {
            if (comptime hasValidate(@typeInfo(F).optional.child)) {
                if (@field(value, name)) |*nested| nested.validate();
            }
        }
    }
}

fn hasValidate(comptime T: type) bool {
    return @typeInfo(T) == .@"struct" and @hasDecl(T, "validate");
}

/// The default replacing a 0 isn't clamped, since it may lie outside the bounds.
fn clampField(comptime R: type, comptime name: []const u8, field: anytype) void {
    if (comptime isZeroMeansDefault(R, name)) {
        if (field.* == 0) {
            field.* = defaultOf(R, name);
            return;
        }
    }
    const bounds = @field(R.ranges, name);
    const label = comptime shortTypeName(R) ++ "." ++ name;
    const T = @TypeOf(field.*);
    // A position's or size's bounds have the same fields as it does.
    if (@typeInfo(T) == .@"struct") {
        inline for (@typeInfo(T).@"struct".field_names) |part| clampNumber(label ++ "." ++ part, @field(bounds, part), &@field(field, part));
    } else {
        clampNumber(label, bounds, field);
    }
}

/// `bounds`: the lowest and highest, e.g. `.{ 0, 100 }`.
fn clampNumber(label: []const u8, comptime bounds: anytype, number: anytype) void {
    const T = @TypeOf(number.*);
    const clamped = std.math.clamp(number.*, @as(T, bounds[0]), @as(T, bounds[1]));
    if (clamped == number.*) return;
    slog.warn("'{s}' {d} out of range, clamping to {d}", .{ label, number.*, clamped });
    number.* = clamped;
}

fn isZeroMeansDefault(comptime R: type, comptime name: []const u8) bool {
    if (!@hasDecl(R, "zero_means_default")) return false;
    inline for (R.zero_means_default) |zero_name| {
        if (std.mem.eql(u8, zero_name, name)) return true;
    }
    return false;
}

fn defaultOf(comptime R: type, comptime name: []const u8) @FieldType(R, name) {
    const index = std.meta.fieldIndex(R, name).?;
    return @typeInfo(R).@"struct".field_attrs[index].defaultValue(@FieldType(R, name)) orelse
        @compileError(@typeName(R) ++ "." ++ name ++ " is in zero_means_default but has no default");
}

fn shortTypeName(comptime R: type) []const u8 {
    const full = @typeName(R);
    const dot = std.mem.findScalarLast(u8, full, '.') orelse return full;
    return full[dot + 1 ..];
}

const testing = std.testing;

const TestSettings = struct {
    opacity: u8 = 200,
    window_seconds: u32 = 60,
    offset: ?i32 = null,

    pub const ranges = .{
        .opacity = OPACITY,
        .window_seconds = WINDOW_SECONDS,
        .offset = TEXT_OFFSET,
    };
    pub const zero_means_default = .{"window_seconds"};

    pub fn validate(self: *TestSettings) void {
        clamp(TestSettings, self);
    }
};

const TestParent = struct {
    settings: TestSettings = .{},
    extra: ?TestSettings = null,
};

test "clamp pulls each field into its range" {
    var low: TestSettings = .{ .opacity = 10, .window_seconds = 5_000, .offset = -900 };
    clamp(TestSettings, &low);
    try testing.expectEqual(51, low.opacity);
    try testing.expectEqual(3600, low.window_seconds);
    try testing.expectEqual(-500, low.offset);

    var fine: TestSettings = .{ .opacity = 128, .window_seconds = 30, .offset = 12 };
    clamp(TestSettings, &fine);
    try testing.expectEqual(128, fine.opacity);
    try testing.expectEqual(30, fine.window_seconds);
    try testing.expectEqual(12, fine.offset);
}

test "clamp swaps a zero-means-default 0 for the default, and clamps other zeros" {
    var settings: TestSettings = .{ .opacity = 0, .window_seconds = 0 };
    clamp(TestSettings, &settings);
    try testing.expectEqual(60, settings.window_seconds);
    try testing.expectEqual(51, settings.opacity);
}

test "clamp leaves an unset optional unset" {
    var settings: TestSettings = .{};
    clamp(TestSettings, &settings);
    try testing.expectEqual(null, settings.offset);
}

test "clamp validates nested settings, including a set optional" {
    var parent: TestParent = .{ .settings = .{ .opacity = 1 }, .extra = .{ .opacity = 2 } };
    clamp(TestParent, &parent);
    try testing.expectEqual(51, parent.settings.opacity);
    try testing.expectEqual(51, parent.extra.?.opacity);
}
