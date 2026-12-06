//! Signs a release's SHA256SUMS.txt for the app's updater, or makes a signing key; run through `zig build sign-sums`.
const std = @import("std");
const signature = @import("signature");

/// Holds the private key as hex, from the GitHub secret or tools/update-signing-key.ps1.
const KEY_VARIABLE = "UPDATE_SIGNING_KEY";
const MAX_SUMS_BYTES = 64 * 1024;
const USAGE = "usage: zig build sign-sums -- keygen | sign <SHA256SUMS.txt>";

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len == 2 and std.mem.eql(u8, args[1], "keygen")) return keygen(init.io);
    if (args.len == 3 and std.mem.eql(u8, args[1], "sign")) return signFile(init, args[2]);
    std.log.err(USAGE, .{});
    return error.InvalidArguments;
}

/// Prints "<private hex> <public hex>" for tools/update-signing-key.ps1 to store, never to a terminal.
fn keygen(io: std.Io) !void {
    const key_pair = std.crypto.sign.Ed25519.KeyPair.generate(io);
    const seed_hex = std.fmt.bytesToHex(key_pair.secret_key.seed(), .lower);
    const public_hex = std.fmt.bytesToHex(key_pair.public_key.toBytes(), .lower);
    var buffer: [256]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(io, &buffer);
    try stdout.interface.print("{s} {s}\n", .{ &seed_hex, &public_hex });
    try stdout.interface.flush();
}

/// Writes `<sums_path>.sig`; refuses a key the app doesn't trust, since every update would then fail to verify.
fn signFile(init: std.process.Init, sums_path: []const u8) !void {
    const io = init.io;
    const allocator = init.arena.allocator();
    const key_text = init.environ_map.get(KEY_VARIABLE) orelse {
        std.log.err("Failed to sign '{s}': {s} isn't set", .{ sums_path, KEY_VARIABLE });
        return error.MissingKey;
    };
    const seed = signature.parseSeed(key_text) catch |err| {
        std.log.err("Failed to sign '{s}': {s} isn't 64 hex digits: {}", .{ sums_path, KEY_VARIABLE, err });
        return err;
    };
    const public_key = try signature.publicKeyOf(seed);
    if (!std.mem.eql(u8, &public_key, &signature.PUBLIC_KEY)) {
        std.log.err("Failed to sign '{s}': {s} isn't the key src/update/signature.zig trusts", .{ sums_path, KEY_VARIABLE });
        return error.UntrustedKey;
    }

    const sums = try std.Io.Dir.cwd().readFileAlloc(io, sums_path, allocator, .limited(MAX_SUMS_BYTES));
    const signature_hex = try signature.sign(sums, seed);
    try signature.verify(sums, &signature_hex, signature.PUBLIC_KEY);
    const signature_path = try allocator.print("{s}.sig", .{sums_path});
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = signature_path, .data = &signature_hex });
    std.log.info("Signed '{s}' as '{s}'", .{ sums_path, signature_path });
}
