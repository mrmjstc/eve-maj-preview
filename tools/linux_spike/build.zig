const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const exe = b.addExecutable(.{
        .name = "eve-maj-spike",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    for ([_][]const u8{ "X11", "Xcomposite", "Xrender", "Xdamage" }) |library| exe.root_module.linkSystemLibrary(library, .{});
    b.installArtifact(exe);
    const run = b.addRunArtifact(exe);
    b.step("run", "Run the spike").dependOn(&run.step);
}
