//! What to install for Vulkan on this Linux distribution: its package manager's command and Vulkan packages, from os-release.
const std = @import("std");
const proc = @import("proc.zig");

/// Far past any os-release, which runs to a few hundred bytes.
const MAX_OS_RELEASE_SIZE = 4096;
/// os-release(5): the first is the system's own, the second the vendor's fallback.
const OS_RELEASE_PATHS = [_][*:0]const u8{ "/etc/os-release", "/usr/lib/os-release" };

/// The families installer/linux/install.sh's PACKAGES names packages for.
pub const Family = enum { arch, debian, fedora, suse };

/// install.sh's PACKAGES rows for Vulkan, so the two name the same packages.
pub const Packages = struct {
    command: []const u8,
    loader: []const u8,
    /// Mesa's, which include a CPU renderer for PCs and VMs without a graphics driver.
    driver: []const u8,
};

/// Null for a distribution not built on a Family, or without a readable os-release.
pub fn currentFamily() ?Family {
    var buffer: [MAX_OS_RELEASE_SIZE]u8 = undefined;
    for (OS_RELEASE_PATHS) |path| {
        const content = proc.readAll(path, &buffer) orelse continue;
        return familyFromOsRelease(content);
    }
    return null;
}

/// From ID, then each name in ID_LIKE, as a distribution built on another names it there.
pub fn familyFromOsRelease(content: []const u8) ?Family {
    for ([_][]const u8{ "ID", "ID_LIKE" }) |key| {
        var names = std.mem.tokenizeScalar(u8, osReleaseValue(content, key) orelse continue, ' ');
        while (names.next()) |name| {
            if (familyNamed(name)) |family| return family;
        }
    }
    return null;
}

pub fn packages(family: Family) Packages {
    return switch (family) {
        .arch => .{ .command = "sudo pacman -S --needed", .loader = "vulkan-icd-loader", .driver = "vulkan-swrast" },
        .debian => .{ .command = "sudo apt install", .loader = "libvulkan1", .driver = "mesa-vulkan-drivers" },
        .fedora => .{ .command = "sudo dnf install", .loader = "vulkan-loader", .driver = "mesa-vulkan-drivers" },
        .suse => .{ .command = "sudo zypper install", .loader = "libvulkan1", .driver = "libvulkan_lvp" },
    };
}

fn familyNamed(name: []const u8) ?Family {
    if (std.mem.eql(u8, name, "arch")) return .arch;
    if (std.mem.eql(u8, name, "debian") or std.mem.eql(u8, name, "ubuntu")) return .debian;
    if (std.mem.eql(u8, name, "fedora") or std.mem.eql(u8, name, "rhel")) return .fedora;
    if (std.mem.eql(u8, name, "suse") or std.mem.startsWith(u8, name, "opensuse")) return .suse;
    return null;
}

/// `key`'s value without its quotes; borrows from `content`.
fn osReleaseValue(content: []const u8, key: []const u8) ?[]const u8 {
    var lines = std.mem.tokenizeScalar(u8, content, '\n');
    while (lines.next()) |line| {
        if (line.len <= key.len or !std.mem.startsWith(u8, line, key) or line[key.len] != '=') continue;
        return std.mem.trim(u8, line[key.len + 1 ..], "\"' \r");
    }
    return null;
}

const testing = std.testing;

test "a distribution built on Arch is Arch's family through ID_LIKE" {
    try testing.expectEqual(.arch, familyFromOsRelease("NAME=\"CachyOS Linux\"\nID=cachyos\nID_LIKE=arch\n"));
}

test "ID decides before ID_LIKE" {
    try testing.expectEqual(.debian, familyFromOsRelease("ID=ubuntu\nID_LIKE=debian\n"));
    try testing.expectEqual(.fedora, familyFromOsRelease("ID=fedora\n"));
}

test "a quoted ID_LIKE of several names is searched name by name" {
    try testing.expectEqual(.debian, familyFromOsRelease("ID=pop\nID_LIKE=\"ubuntu debian\"\n"));
    try testing.expectEqual(.suse, familyFromOsRelease("ID=\"opensuse-tumbleweed\"\nID_LIKE=\"opensuse suse\"\n"));
}

test "VERSION_ID isn't read as ID" {
    try testing.expectEqual(.fedora, familyFromOsRelease("VERSION_ID=arch\nID=fedora\n"));
}

test "a distribution outside the families has none" {
    try testing.expectEqual(null, familyFromOsRelease("ID=gentoo\n"));
    try testing.expectEqual(null, familyFromOsRelease(""));
}
