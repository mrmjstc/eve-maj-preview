//! Signing a release's SHA256SUMS.txt and checking it against the key built into the app; no I/O.
const std = @import("std");

const Ed25519 = std.crypto.sign.Ed25519;
const Sha256 = std.crypto.hash.sha2.Sha256;

/// The public half of the key the Release workflow signs with; tools/update-signing-key.ps1 made it.
pub const PUBLIC_KEY: [Ed25519.PublicKey.encoded_length]u8 = hexBytes(Ed25519.PublicKey.encoded_length, "414755cfb98f0bc173b67b7a7eb51346fef68c325330e5276bf033375a87da4f");
pub const SEED_LENGTH = Ed25519.KeyPair.seed_length;
pub const SIGNATURE_HEX_LENGTH = Ed25519.Signature.encoded_length * 2;
pub const SEED_HEX_LENGTH = SEED_LENGTH * 2;
const DIGEST_HEX_LENGTH = Sha256.digest_length * 2;

pub const Digest = [Sha256.digest_length]u8;
pub const Seed = [SEED_LENGTH]u8;

/// `signature_text` is what sign wrote, with any surrounding whitespace.
pub fn verify(sums: []const u8, signature_text: []const u8, public_key: [Ed25519.PublicKey.encoded_length]u8) !void {
    const signature_hex = std.mem.trim(u8, signature_text, &std.ascii.whitespace);
    if (signature_hex.len != SIGNATURE_HEX_LENGTH) return error.InvalidSignature;
    var signature_bytes: [Ed25519.Signature.encoded_length]u8 = undefined;
    _ = std.fmt.hexToBytes(&signature_bytes, signature_hex) catch return error.InvalidSignature;
    const key = Ed25519.PublicKey.fromBytes(public_key) catch return error.InvalidPublicKey;
    Ed25519.Signature.fromBytes(signature_bytes).verify(sums, key) catch return error.SignatureMismatch;
}

/// The signature as the .sig file holds it: lowercase hex.
pub fn sign(sums: []const u8, seed: Seed) ![SIGNATURE_HEX_LENGTH]u8 {
    const key_pair = try Ed25519.KeyPair.generateDeterministic(seed);
    const signature = try key_pair.sign(sums, null);
    return std.fmt.bytesToHex(signature.toBytes(), .lower);
}

pub fn publicKeyOf(seed: Seed) ![Ed25519.PublicKey.encoded_length]u8 {
    const key_pair = try Ed25519.KeyPair.generateDeterministic(seed);
    return key_pair.public_key.toBytes();
}

/// From the hex the signing key is stored as, surrounding whitespace allowed.
pub fn parseSeed(text: []const u8) !Seed {
    const seed_hex = std.mem.trim(u8, text, &std.ascii.whitespace);
    if (seed_hex.len != SEED_HEX_LENGTH) return error.InvalidSeed;
    var seed: Seed = undefined;
    _ = std.fmt.hexToBytes(&seed, seed_hex) catch return error.InvalidSeed;
    return seed;
}

/// The hash `sums` lists for `file_name`, in sha256sum's "<hex>  <name>" lines; null if it lists none.
pub fn findDigest(sums: []const u8, file_name: []const u8) ?Digest {
    var lines = std.mem.splitScalar(u8, sums, '\n');
    while (lines.next()) |raw_line| {
        const line = std.mem.trimEnd(u8, raw_line, "\r");
        if (line.len <= DIGEST_HEX_LENGTH + 2) continue;
        // sha256sum marks a binary-mode hash with '*' in place of the second space.
        const separator = line[DIGEST_HEX_LENGTH .. DIGEST_HEX_LENGTH + 2];
        if (!std.mem.eql(u8, separator, "  ") and !std.mem.eql(u8, separator, " *")) continue;
        if (!std.mem.eql(u8, line[DIGEST_HEX_LENGTH + 2 ..], file_name)) continue;
        var digest: Digest = undefined;
        _ = std.fmt.hexToBytes(&digest, line[0..DIGEST_HEX_LENGTH]) catch return null;
        return digest;
    }
    return null;
}

fn hexBytes(comptime length: usize, comptime hex: []const u8) [length]u8 {
    @setEvalBranchQuota(10_000);
    if (hex.len != length * 2) @compileError("expected " ++ std.fmt.comptimePrint("{d}", .{length * 2}) ++ " hex digits");
    var bytes: [length]u8 = undefined;
    _ = std.fmt.hexToBytes(&bytes, hex) catch @compileError("not hex: " ++ hex);
    return bytes;
}

const testing = std.testing;

const TEST_SEED: Seed = @splat(7);
const TEST_SUMS = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef  eve-maj-preview-v1.0.10-windows-x64-portable.zip\r\n" ++
    "fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210  eve-maj-preview-v1.0.10-windows-x64-setup.exe\r\n";

test "verify accepts what sign wrote for the same key" {
    const signature_hex = try sign(TEST_SUMS, TEST_SEED);
    try verify(TEST_SUMS, &signature_hex ++ "\r\n", try publicKeyOf(TEST_SEED));
}

test "verify refuses sums changed after signing" {
    const signature_hex = try sign(TEST_SUMS, TEST_SEED);
    const changed = "1" ++ TEST_SUMS[1..];
    try testing.expectError(error.SignatureMismatch, verify(changed, &signature_hex, try publicKeyOf(TEST_SEED)));
}

test "verify refuses a signature made with another key" {
    const signature_hex = try sign(TEST_SUMS, @splat(9));
    try testing.expectError(error.SignatureMismatch, verify(TEST_SUMS, &signature_hex, try publicKeyOf(TEST_SEED)));
}

test "verify refuses a signature that isn't hex of the right length" {
    try testing.expectError(error.InvalidSignature, verify(TEST_SUMS, "abc", try publicKeyOf(TEST_SEED)));
}

test "parseSeed reads 64 hex digits and refuses anything else" {
    const seed_hex = std.fmt.bytesToHex(TEST_SEED, .lower);
    const seed = try parseSeed(" " ++ seed_hex ++ "\n");
    try testing.expectEqualSlices(u8, &TEST_SEED, &seed);
    try testing.expectError(error.InvalidSeed, parseSeed("07"));
    var not_hex = seed_hex;
    not_hex[0] = 'z';
    try testing.expectError(error.InvalidSeed, parseSeed(&not_hex));
}

test "findDigest reads the line for the name asked, ignoring CRLF" {
    const digest = findDigest(TEST_SUMS, "eve-maj-preview-v1.0.10-windows-x64-setup.exe") orelse return error.TestExpectedDigest;
    try testing.expectEqual(0xfe, digest[0]);
    try testing.expectEqual(0x10, digest[digest.len - 1]);
}

test "findDigest misses a name that only prefixes a listed one" {
    try testing.expectEqual(null, findDigest(TEST_SUMS, "eve-maj-preview-v1.0.10-windows-x64-setup"));
}

test "findDigest accepts sha256sum's binary-mode marker" {
    const zero_digest: Digest = @splat(0);
    const sums = std.fmt.bytesToHex(zero_digest, .lower) ++ " *app.zip\n";
    try testing.expect(findDigest(sums, "app.zip") != null);
}
