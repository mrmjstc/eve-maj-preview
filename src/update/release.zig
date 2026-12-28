//! Picking the release to update to from GitHub's list of releases, and the files it ships; no I/O.
const std = @import("std");

pub const RELEASES_URL = "https://github.com/mrmjstc/eve-maj-preview/releases";
/// GitHub's API list, newest first; 100 covers skipping many releases at once.
pub const API_URL = "https://api.github.com/repos/mrmjstc/eve-maj-preview/releases?per_page=100";
pub const SUMS_NAME = "SHA256SUMS.txt";
pub const SIGNATURE_NAME = SUMS_NAME ++ ".sig";
/// Downloads are fetched and run, so only this repo's are trusted.
const DOWNLOAD_PREFIX = RELEASES_URL ++ "/download/";
/// tools/release names each package for its tag, e.g. "eve-maj-preview-v1.0.10-windows-x64-setup.exe".
const PACKAGE_PREFIX = "eve-maj-preview-";
const INSTALLER_SUFFIX = "-windows-x64-setup.exe";
const PORTABLE_SUFFIX = "-windows-x64-portable.zip";
/// tools/release/package-linux.sh's archive.
const LINUX_ARCHIVE_SUFFIX = "-linux-x86_64.tar.gz";
/// tools/release/package-macos.sh's archives of the app bundle, one per processor; its disk images are only for people.
const MACOS_ARM64_ARCHIVE_SUFFIX = "-macos-arm64.tar.gz";
const MACOS_X86_64_ARCHIVE_SUFFIX = "-macos-x86_64.tar.gz";

/// How this copy of the app was put on the PC, which decides the file an update installs from.
pub const Kind = enum {
    installed,
    portable,
    /// From the Linux archive, whether its install.sh copied it or it runs where it was unpacked.
    linux_archive,
    /// The app bundle for Apple silicon, from package-macos.sh's archive or disk image.
    macos_arm64_archive,
    /// The same for Intel Macs, also when it runs translated on Apple silicon.
    macos_x86_64_archive,
};

pub const Asset = struct {
    /// Borrows from Found's owner.
    name: []const u8,
    /// Under DOWNLOAD_PREFIX; borrows from Found's owner.
    url: []const u8,
    size_bytes: u64,

    /// A copy whose strings live in `arena`.
    pub fn clone(self: Asset, arena: std.mem.Allocator) !Asset {
        return .{ .name = try arena.dupe(u8, self.name), .url = try arena.dupe(u8, self.url), .size_bytes = self.size_bytes };
    }
};

/// Each null when the release lacks it, its URL isn't this repo's, or a package isn't named for the release's tag.
pub const Assets = struct {
    installer: ?Asset = null,
    portable: ?Asset = null,
    linux_archive: ?Asset = null,
    macos_arm64_archive: ?Asset = null,
    macos_x86_64_archive: ?Asset = null,
    sums: ?Asset = null,
    signature: ?Asset = null,
};

pub const Found = struct {
    /// The tag, e.g. "v1.0.10"; borrows from Found's owner.
    version: []const u8,
    /// The release's page, or RELEASES_URL when GitHub gave another site's; borrows from Found's owner.
    page_url: []const u8,
    /// Every newer release's notes, under its tag when there are several, or null; borrows from Found's owner.
    notes: ?[]const u8,
    assets: Assets,

    /// A copy whose strings all live in `arena`.
    pub fn clone(self: Found, arena: std.mem.Allocator) !Found {
        return .{
            .version = try arena.dupe(u8, self.version),
            .page_url = try arena.dupe(u8, self.page_url),
            .notes = if (self.notes) |notes| try arena.dupe(u8, notes) else null,
            .assets = .{
                .installer = try cloneAsset(self.assets.installer, arena),
                .portable = try cloneAsset(self.assets.portable, arena),
                .linux_archive = try cloneAsset(self.assets.linux_archive, arena),
                .macos_arm64_archive = try cloneAsset(self.assets.macos_arm64_archive, arena),
                .macos_x86_64_archive = try cloneAsset(self.assets.macos_x86_64_archive, arena),
                .sums = try cloneAsset(self.assets.sums, arena),
                .signature = try cloneAsset(self.assets.signature, arena),
            },
        };
    }
};

/// What an install downloads; each borrows from Found's owner.
pub const Files = struct {
    asset: Asset,
    sums: Asset,
    signature: Asset,

    /// A copy whose strings all live in `arena`.
    pub fn clone(self: Files, arena: std.mem.Allocator) !Files {
        return .{ .asset = try self.asset.clone(arena), .sums = try self.sums.clone(arena), .signature = try self.signature.clone(arena) };
    }
};

/// The parts of a release in GitHub's reply that pickNewest reads, named as GitHub names them.
const Release = struct {
    tag_name: []const u8,
    draft: bool = false,
    prerelease: bool = false,
    body: ?[]const u8 = null,
    html_url: ?[]const u8 = null,
    assets: []const ReleaseAsset = &.{},
};

const ReleaseAsset = struct {
    name: []const u8,
    browser_download_url: []const u8,
    size: u64,
};

const Candidate = struct {
    /// Borrows from the parsed reply.
    tag: []const u8,
    version: std.SemanticVersion,
    is_prerelease: bool,
};

/// The file a `kind` copy installs from, with the checksums and signature that vouch for it; null when the release lacks any of them.
pub fn filesFor(found: Found, kind: Kind) ?Files {
    const asset = switch (kind) {
        .installed => found.assets.installer,
        .portable => found.assets.portable,
        .linux_archive => found.assets.linux_archive,
        .macos_arm64_archive => found.assets.macos_arm64_archive,
        .macos_x86_64_archive => found.assets.macos_x86_64_archive,
    } orelse return null;
    return .{ .asset = asset, .sums = found.assets.sums orelse return null, .signature = found.assets.signature orelse return null };
}

/// Paths as Windows compares them: case aside, and a trailing separator aside.
pub fn isSameFolder(first: []const u8, second: []const u8) bool {
    const separators = "\\/";
    return std.ascii.eqlIgnoreCase(std.mem.trimEnd(u8, first, separators), std.mem.trimEnd(u8, second, separators));
}

/// The newest release in GitHub's reply past `current`, or null; borrows from `arena`, which also holds the parsed reply.
pub fn pickNewest(arena: std.mem.Allocator, body: []const u8, current: std.SemanticVersion, includes_prereleases: bool) !?Found {
    const releases = std.json.parseFromSliceLeaky([]const Release, arena, body, .{ .ignore_unknown_fields = true, .allocate = .alloc_always }) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.InvalidReleaseList,
    };

    var newest: ?struct { release: *const Release, version: std.SemanticVersion } = null;
    for (releases) |*release| {
        const candidate = readCandidate(release, includes_prereleases) orelse continue;
        if (orderVersions(candidate.version, current) != .gt) continue;
        if (newest) |known| if (orderVersions(candidate.version, known.version) != .gt) continue;
        newest = .{ .release = release, .version = candidate.version };
    }
    const chosen = newest orelse return null;

    return .{
        .version = chosen.release.tag_name,
        .page_url = pageUrl(chosen.release),
        .notes = try collectNotes(arena, releases, current, chosen.version, includes_prereleases),
        .assets = readAssets(chosen.release),
    };
}

/// From a tag such as "v1.0.10-dev.3", or the bare version.
pub fn parseTagVersion(tag: []const u8) !std.SemanticVersion {
    const normalized = if (std.mem.startsWith(u8, tag, "v")) tag[1..] else tag;
    return std.SemanticVersion.parse(normalized);
}

/// Unlike semver, a dev build comes after the release it's numbered for, as build-release-dev.ps1 numbers each from the last release.
pub fn orderVersions(first: std.SemanticVersion, second: std.SemanticVersion) std.math.Order {
    const first_release: std.SemanticVersion = .{ .major = first.major, .minor = first.minor, .patch = first.patch };
    const second_release: std.SemanticVersion = .{ .major = second.major, .minor = second.minor, .patch = second.patch };
    const release_order = first_release.order(second_release);
    if (release_order != .eq) return release_order;
    if (first.pre == null or second.pre == null) return std.math.order(@intFromBool(first.pre != null), @intFromBool(second.pre != null));
    return first.order(second);
}

/// Null for a draft, a skipped prerelease, or a release whose tag isn't a version.
fn readCandidate(release: *const Release, includes_prereleases: bool) ?Candidate {
    if (release.draft) return null;
    if (release.prerelease and !includes_prereleases) return null;
    const version = parseTagVersion(release.tag_name) catch return null;
    return .{ .tag = release.tag_name, .version = version, .is_prerelease = release.prerelease };
}

/// Stable releases' notes each list their own changes, but a dev build's repeat every unreleased change, so only the chosen one's are kept.
fn collectNotes(arena: std.mem.Allocator, releases: []const Release, current: std.SemanticVersion, chosen: std.SemanticVersion, includes_prereleases: bool) !?[]const u8 {
    const TaggedNotes = struct { tag: []const u8, body: []const u8 };
    var kept: std.ArrayList(TaggedNotes) = .empty;
    for (releases) |*release| {
        const candidate = readCandidate(release, includes_prereleases) orelse continue;
        if (orderVersions(candidate.version, current) != .gt) continue;
        if (candidate.is_prerelease and orderVersions(candidate.version, chosen) != .eq) continue;
        const body = release.body orelse continue;
        try kept.append(arena, .{ .tag = candidate.tag, .body = body });
    }
    if (kept.items.len == 0) return null;
    // The prompt already names the one release, above its notes.
    if (kept.items.len == 1) return kept.items[0].body;
    var notes: std.ArrayList(u8) = .empty;
    for (kept.items, 0..) |tagged, index| {
        if (index > 0) try notes.appendSlice(arena, "\n\n");
        try notes.print(arena, "{s}\n\n{s}", .{ tagged.tag, tagged.body });
    }
    return notes.items;
}

/// The release's page, opened through the shell, so only this repo's is trusted.
fn pageUrl(release: *const Release) []const u8 {
    const url = release.html_url orelse return RELEASES_URL;
    return if (std.mem.startsWith(u8, url, RELEASES_URL ++ "/")) url else RELEASES_URL;
}

fn readAssets(release: *const Release) Assets {
    var assets: Assets = .{};
    for (release.assets) |shipped| {
        if (!std.mem.startsWith(u8, shipped.browser_download_url, DOWNLOAD_PREFIX)) continue;
        if (!isPlainFileName(shipped.name)) continue;
        const asset: Asset = .{ .name = shipped.name, .url = shipped.browser_download_url, .size_bytes = shipped.size };
        if (isPackageFor(shipped.name, release.tag_name, INSTALLER_SUFFIX)) {
            assets.installer = asset;
        } else if (isPackageFor(shipped.name, release.tag_name, PORTABLE_SUFFIX)) {
            assets.portable = asset;
        } else if (isPackageFor(shipped.name, release.tag_name, LINUX_ARCHIVE_SUFFIX)) {
            assets.linux_archive = asset;
        } else if (isPackageFor(shipped.name, release.tag_name, MACOS_ARM64_ARCHIVE_SUFFIX)) {
            assets.macos_arm64_archive = asset;
        } else if (isPackageFor(shipped.name, release.tag_name, MACOS_X86_64_ARCHIVE_SUFFIX)) {
            assets.macos_x86_64_archive = asset;
        } else if (std.mem.eql(u8, shipped.name, SUMS_NAME)) {
            assets.sums = asset;
        } else if (std.mem.eql(u8, shipped.name, SIGNATURE_NAME)) {
            assets.signature = asset;
        }
    }
    return assets;
}

/// The download is saved under its name, which the signature doesn't cover, so it mustn't reach outside the staging folder.
fn isPlainFileName(name: []const u8) bool {
    if (name.len == 0 or std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) return false;
    return std.mem.findAny(u8, name, "/\\:") == null;
}

/// The signed checksums list packages by name, so this stops an older signed build being passed off under a newer tag.
fn isPackageFor(name: []const u8, tag: []const u8, suffix: []const u8) bool {
    const tagged = std.mem.cutPrefix(u8, name, PACKAGE_PREFIX) orelse return false;
    const package_tag = std.mem.cutSuffix(u8, tagged, suffix) orelse return false;
    return std.mem.eql(u8, package_tag, tag);
}

fn cloneAsset(asset: ?Asset, arena: std.mem.Allocator) !?Asset {
    const original = asset orelse return null;
    return try original.clone(arena);
}

const testing = std.testing;

const TEST_RELEASES =
    \\[
    \\  {"tag_name": "v1.0.10-dev.2", "draft": false, "prerelease": true, "body": "dev 2 notes",
    \\   "html_url": "https://github.com/mrmjstc/eve-maj-preview/releases/tag/v1.0.10-dev.2", "assets": []},
    \\  {"tag_name": "v1.0.11", "draft": true, "prerelease": false, "body": "draft notes", "assets": []},
    \\  {"tag_name": "v1.0.10", "draft": false, "prerelease": false, "body": "1.0.10 notes",
    \\   "html_url": "https://github.com/mrmjstc/eve-maj-preview/releases/tag/v1.0.10",
    \\   "assets": [
    \\     {"name": "eve-maj-preview-v1.0.10-windows-x64-setup.exe", "size": 6000000,
    \\      "browser_download_url": "https://github.com/mrmjstc/eve-maj-preview/releases/download/v1.0.10/eve-maj-preview-v1.0.10-windows-x64-setup.exe"},
    \\     {"name": "eve-maj-preview-v1.0.10-windows-x64-portable.zip", "size": 5900000,
    \\      "browser_download_url": "https://example.com/eve-maj-preview-v1.0.10-windows-x64-portable.zip"},
    \\     {"name": "eve-maj-preview-v1.0.10-linux-x86_64.tar.gz", "size": 4100000,
    \\      "browser_download_url": "https://github.com/mrmjstc/eve-maj-preview/releases/download/v1.0.10/eve-maj-preview-v1.0.10-linux-x86_64.tar.gz"},
    \\     {"name": "eve-maj-preview-v1.0.10-macos-arm64.dmg", "size": 9100000,
    \\      "browser_download_url": "https://github.com/mrmjstc/eve-maj-preview/releases/download/v1.0.10/eve-maj-preview-v1.0.10-macos-arm64.dmg"},
    \\     {"name": "eve-maj-preview-v1.0.10-macos-arm64.tar.gz", "size": 8200000,
    \\      "browser_download_url": "https://github.com/mrmjstc/eve-maj-preview/releases/download/v1.0.10/eve-maj-preview-v1.0.10-macos-arm64.tar.gz"},
    \\     {"name": "eve-maj-preview-v1.0.10-macos-x86_64.tar.gz", "size": 8800000,
    \\      "browser_download_url": "https://github.com/mrmjstc/eve-maj-preview/releases/download/v1.0.10/eve-maj-preview-v1.0.10-macos-x86_64.tar.gz"},
    \\     {"name": "SHA256SUMS.txt", "size": 200,
    \\      "browser_download_url": "https://github.com/mrmjstc/eve-maj-preview/releases/download/v1.0.10/SHA256SUMS.txt"},
    \\     {"name": "SHA256SUMS.txt.sig", "size": 128,
    \\      "browser_download_url": "https://github.com/mrmjstc/eve-maj-preview/releases/download/v1.0.10/SHA256SUMS.txt.sig"}
    \\   ]},
    \\  {"tag_name": "v1.0.9-dev.1", "draft": false, "prerelease": true, "body": "dev 1 notes",
    \\   "html_url": "https://evil.example/releases", "assets": []},
    \\  {"tag_name": "v1.0.9", "draft": false, "prerelease": false, "body": "1.0.9 notes", "assets": []}
    \\]
;

fn testPick(arena: std.mem.Allocator, current: []const u8, includes_prereleases: bool) !?Found {
    return pickNewest(arena, TEST_RELEASES, try parseTagVersion(current), includes_prereleases);
}

test "pickNewest skips drafts and prereleases off the dev channel, leaving one release's notes untagged" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const found = (try testPick(arena.allocator(), "1.0.9", false)) orelse return error.TestExpectedRelease;
    try testing.expectEqualStrings("v1.0.10", found.version);
    try testing.expectEqualStrings("1.0.10 notes", found.notes orelse return error.TestExpectedNotes);
}

test "pickNewest on the dev channel takes the newest prerelease, keeping stable notes but only its own dev notes" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const found = (try testPick(arena.allocator(), "1.0.9", true)) orelse return error.TestExpectedRelease;
    try testing.expectEqualStrings("v1.0.10-dev.2", found.version);
    try testing.expectEqualStrings("v1.0.10-dev.2\n\ndev 2 notes\n\nv1.0.10\n\n1.0.10 notes", found.notes orelse return error.TestExpectedNotes);
}

test "pickNewest offers a dev build the next release" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const found = (try testPick(arena.allocator(), "1.0.9-dev.1", false)) orelse return error.TestExpectedRelease;
    try testing.expectEqualStrings("v1.0.10", found.version);
}

test "pickNewest never offers a dev build the release it's numbered from" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    try testing.expectEqual(null, try testPick(arena.allocator(), "1.0.10-dev.2", false));
}

test "pickNewest finds nothing when the app is newest" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    try testing.expectEqual(null, try testPick(arena.allocator(), "1.0.10-dev.2", true));
}

test "orderVersions puts a dev build between its release and the next" {
    const release_version = try parseTagVersion("v1.0.9");
    const dev_3 = try parseTagVersion("v1.0.9-dev.3");
    const dev_10 = try parseTagVersion("v1.0.9-dev.10");
    const next_version = try parseTagVersion("v1.1.0");
    try testing.expectEqual(std.math.Order.gt, orderVersions(dev_3, release_version));
    try testing.expectEqual(std.math.Order.lt, orderVersions(dev_3, dev_10));
    try testing.expectEqual(std.math.Order.lt, orderVersions(dev_10, next_version));
    try testing.expectEqual(std.math.Order.eq, orderVersions(dev_3, try parseTagVersion("1.0.9-dev.3")));
}

test "pickNewest keeps only this repo's downloads" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const found = (try testPick(arena.allocator(), "1.0.9", false)) orelse return error.TestExpectedRelease;
    const installer = found.assets.installer orelse return error.TestExpectedInstaller;
    try testing.expectEqualStrings("eve-maj-preview-v1.0.10-windows-x64-setup.exe", installer.name);
    try testing.expectEqual(6000000, installer.size_bytes);
    try testing.expectEqual(null, found.assets.portable);
    const linux_archive = found.assets.linux_archive orelse return error.TestExpectedLinuxArchive;
    try testing.expectEqual(4100000, linux_archive.size_bytes);
    const macos_arm64_archive = found.assets.macos_arm64_archive orelse return error.TestExpectedMacosArchive;
    try testing.expectEqual(8200000, macos_arm64_archive.size_bytes);
    const macos_x86_64_archive = found.assets.macos_x86_64_archive orelse return error.TestExpectedMacosArchive;
    try testing.expectEqual(8800000, macos_x86_64_archive.size_bytes);
    try testing.expect(found.assets.sums != null);
    try testing.expect(found.assets.signature != null);
}

test "pickNewest ignores an asset whose name is a path" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const releases =
        \\[{"tag_name": "v2.0.0", "prerelease": false, "assets": [
        \\  {"name": "../../eve-maj-preview-v2.0.0-windows-x64-setup.exe", "size": 1,
        \\   "browser_download_url": "https://github.com/mrmjstc/eve-maj-preview/releases/download/v2.0.0/x-setup.exe"},
        \\  {"name": "..\\\\eve-maj-preview-v2.0.0-linux-x86_64.tar.gz", "size": 1,
        \\   "browser_download_url": "https://github.com/mrmjstc/eve-maj-preview/releases/download/v2.0.0/x-linux-x86_64.tar.gz"},
        \\  {"name": "../eve-maj-preview-v2.0.0-macos-arm64.tar.gz", "size": 1,
        \\   "browser_download_url": "https://github.com/mrmjstc/eve-maj-preview/releases/download/v2.0.0/x-macos-arm64.tar.gz"}
        \\]}]
    ;
    const found = (try pickNewest(arena.allocator(), releases, try parseTagVersion("1.0.0"), false)) orelse return error.TestExpectedRelease;
    try testing.expectEqual(null, found.assets.installer);
    try testing.expectEqual(null, found.assets.linux_archive);
    try testing.expectEqual(null, found.assets.macos_arm64_archive);
}

test "pickNewest ignores packages named for another release" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const releases =
        \\[{"tag_name": "v1.0.11", "prerelease": false, "assets": [
        \\  {"name": "eve-maj-preview-v1.0.9-windows-x64-setup.exe", "size": 1,
        \\   "browser_download_url": "https://github.com/mrmjstc/eve-maj-preview/releases/download/v1.0.11/eve-maj-preview-v1.0.9-windows-x64-setup.exe"},
        \\  {"name": "eve-maj-preview-v1.0.11-dev.1-windows-x64-portable.zip", "size": 1,
        \\   "browser_download_url": "https://github.com/mrmjstc/eve-maj-preview/releases/download/v1.0.11/eve-maj-preview-v1.0.11-dev.1-windows-x64-portable.zip"},
        \\  {"name": "eve-maj-preview-v1.0.11-linux-x86_64.tar.gz", "size": 1,
        \\   "browser_download_url": "https://github.com/mrmjstc/eve-maj-preview/releases/download/v1.0.11/eve-maj-preview-v1.0.11-linux-x86_64.tar.gz"},
        \\  {"name": "eve-maj-preview-v1.0.9-macos-arm64.tar.gz", "size": 1,
        \\   "browser_download_url": "https://github.com/mrmjstc/eve-maj-preview/releases/download/v1.0.11/eve-maj-preview-v1.0.9-macos-arm64.tar.gz"}
        \\]}]
    ;
    const found = (try pickNewest(arena.allocator(), releases, try parseTagVersion("1.0.10"), false)) orelse return error.TestExpectedRelease;
    try testing.expectEqual(null, found.assets.installer);
    try testing.expectEqual(null, found.assets.portable);
    const linux_archive = found.assets.linux_archive orelse return error.TestExpectedLinuxArchive;
    try testing.expectEqualStrings("eve-maj-preview-v1.0.11-linux-x86_64.tar.gz", linux_archive.name);
    try testing.expectEqual(null, found.assets.macos_arm64_archive);
}

test "isPackageFor needs the exact tag between the prefix and the suffix" {
    try testing.expect(isPackageFor("eve-maj-preview-v1.0.10-windows-x64-setup.exe", "v1.0.10", INSTALLER_SUFFIX));
    try testing.expect(!isPackageFor("eve-maj-preview-v1.0.10-windows-x64-setup.exe", "v1.0.1", INSTALLER_SUFFIX));
    try testing.expect(!isPackageFor("eve-maj-preview-v1.0.10-dev.2-windows-x64-setup.exe", "v1.0.10", INSTALLER_SUFFIX));
    try testing.expect(!isPackageFor("other-v1.0.10-windows-x64-setup.exe", "v1.0.10", INSTALLER_SUFFIX));
}

test "isPlainFileName refuses folders, drives and dot names" {
    try testing.expect(isPlainFileName("eve-maj-preview-v2.0.0-windows-x64-portable.zip"));
    try testing.expect(!isPlainFileName("sub/x.zip"));
    try testing.expect(!isPlainFileName("sub\\x.zip"));
    try testing.expect(!isPlainFileName("C:x.zip"));
    try testing.expect(!isPlainFileName(".."));
    try testing.expect(!isPlainFileName(""));
}

test "pickNewest opens the releases page in place of another site's" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const releases =
        \\[{"tag_name": "v2.0.0", "prerelease": false, "html_url": "https://evil.example/x", "assets": []}]
    ;
    const found = (try pickNewest(arena.allocator(), releases, try parseTagVersion("1.0.0"), false)) orelse return error.TestExpectedRelease;
    try testing.expectEqualStrings(RELEASES_URL, found.page_url);
    try testing.expectEqual(null, found.notes);
}

test "pickNewest refuses a reply that isn't a list" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    try testing.expectError(error.InvalidReleaseList, pickNewest(arena.allocator(), "{\"message\": \"rate limited\"}", try parseTagVersion("1.0.0"), false));
}

test "filesFor needs the copy's file, the checksums and their signature" {
    var found: Found = .{ .version = "v2.0.0", .page_url = RELEASES_URL, .notes = null, .assets = .{
        .installer = .{ .name = "x-setup.exe", .url = "u", .size_bytes = 1 },
    } };
    try testing.expectEqual(null, filesFor(found, .installed));
    found.assets.sums = .{ .name = SUMS_NAME, .url = "u", .size_bytes = 1 };
    found.assets.signature = .{ .name = SIGNATURE_NAME, .url = "u", .size_bytes = 1 };
    const files = filesFor(found, .installed) orelse return error.TestExpectedFiles;
    try testing.expectEqualStrings("x-setup.exe", files.asset.name);
    try testing.expectEqual(null, filesFor(found, .portable));
    try testing.expectEqual(null, filesFor(found, .macos_arm64_archive));
    found.assets.macos_arm64_archive = .{ .name = "x-macos-arm64.tar.gz", .url = "u", .size_bytes = 1 };
    const macos_files = filesFor(found, .macos_arm64_archive) orelse return error.TestExpectedFiles;
    try testing.expectEqualStrings("x-macos-arm64.tar.gz", macos_files.asset.name);
    try testing.expectEqual(null, filesFor(found, .macos_x86_64_archive));
}

test "isSameFolder ignores case and a trailing separator" {
    try testing.expect(isSameFolder("C:\\Users\\Pilot\\AppData\\Local\\Programs\\EVE-Maj Preview\\", "c:\\users\\pilot\\appdata\\local\\programs\\eve-maj preview"));
    try testing.expect(!isSameFolder("C:\\Programs\\EVE-Maj Preview", "C:\\Programs\\EVE-Maj Preview Old"));
}

test "Found.clone copies every string out of the reply" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const found = (try testPick(arena.allocator(), "1.0.9", false)) orelse return error.TestExpectedRelease;
    var copy_arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer copy_arena.deinit();
    const copy = try found.clone(copy_arena.allocator());
    try testing.expect(copy.version.ptr != found.version.ptr);
    const sums = found.assets.sums orelse return error.TestExpectedSums;
    const copied_sums = copy.assets.sums orelse return error.TestExpectedSums;
    try testing.expect(copied_sums.url.ptr != sums.url.ptr);
    try testing.expectEqualStrings(sums.url, copied_sums.url);
}
