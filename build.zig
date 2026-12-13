const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{
        .default_target = .{
            .cpu_arch = .x86_64,
            .os_tag = .windows,
            .abi = .gnu,
        },
    });

    const optimize = b.standardOptimizeOption(.{ .preferred_optimize_mode = .safe });

    b.dependOnFileContents(b.path("VERSION"));
    const version = blk: {
        const version_file = std.Io.Dir.cwd().readFileAlloc(
            b.graph.io,
            "VERSION",
            b.allocator,
            .limited(1024),
        ) catch "0.0.0";
        break :blk std.mem.trim(u8, version_file, &std.ascii.whitespace);
    };

    // The tests need knots' core alone; the Linux app's configuration window draws through its X11 backend.
    if (target.result.os.tag == .linux) {
        const knots_core = b.dependency("knots", .{ .target = target, .optimize = optimize, .backend = .none });
        addTests(b, target, knots_core);
        // The app needs glibc, which knots' accessibility library is built for; the tests also run on musl.
        if (target.result.abi == .gnu) addLinuxApp(b, target, optimize, version);
        return;
    }

    const exe = b.addExecutable(.{
        .name = "eve-maj-preview",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
        }),
        .version = std.SemanticVersion.parse(version) catch .{ .major = 0, .minor = 0, .patch = 0 },
        .win32_manifest = null,
    });

    // Windows subsystem hides the console window; log.openDebugConsole opens one when logLevel is debug.
    exe.subsystem = .windows;

    // Default Windows stack size is often too small.
    exe.stack_size = 16 * 1024 * 1024;

    const options = b.addOptions();
    options.addOption([]const u8, "version", version);
    exe.root_module.addOptions("build_options", options);
    // Embedded for What's New, which shows the sections an update brought.
    exe.root_module.addAnonymousImport("changelog", .{ .root_source_file = b.path("docs/CHANGELOG.md") });

    exe.root_module.linkSystemLibrary("c", .{});
    exe.root_module.linkSystemLibrary("user32", .{});
    exe.root_module.linkSystemLibrary("gdi32", .{});
    exe.root_module.linkSystemLibrary("dwmapi", .{});
    exe.root_module.linkSystemLibrary("psapi", .{});
    exe.root_module.linkSystemLibrary("pdh", .{});
    exe.root_module.linkSystemLibrary("shell32", .{});
    exe.root_module.linkSystemLibrary("ole32", .{});
    exe.root_module.linkSystemLibrary("oleaut32", .{});
    exe.root_module.linkSystemLibrary("dbghelp", .{});
    exe.root_module.linkSystemLibrary("shcore", .{});
    exe.root_module.linkSystemLibrary("winmm", .{});
    exe.root_module.linkSystemLibrary("mfplat", .{});
    exe.root_module.linkSystemLibrary("mfreadwrite", .{});
    exe.root_module.linkSystemLibrary("winhttp", .{});
    exe.root_module.linkSystemLibrary("iphlpapi", .{});

    exe.root_module.addWin32ResourceFile(.{
        .file = b.path("app.rc"),
    });

    exe.root_module.linkSystemLibrary("advapi32", .{});
    exe.root_module.linkSystemLibrary("crypt32", .{});

    // The configuration window is drawn with knots (src/dialog/knots/).
    const knots = b.dependency("knots", .{ .target = target, .optimize = optimize });
    exe.root_module.addImport("knots", knots.module("knots"));
    exe.root_module.addImport("ui", knots.module("ui"));

    b.installArtifact(exe);
    // The bundled alert sounds, which the sound picker opens on.
    b.installDirectory(.{ .source_dir = b.path("sounds"), .install_dir = .bin, .install_subdir = "sounds" });

    const run_cmd = b.addRunArtifact(exe);
    run_cmd.step.dependOn(b.getInstallStep());

    run_cmd.addPassthruArgs();

    const run_step = b.step("run", "Run the app");
    run_step.dependOn(&run_cmd.step);

    const config_run = b.addRunArtifact(exe);
    config_run.addArg("--config");
    config_run.step.dependOn(b.getInstallStep());

    const config_step = b.step("config", "Run the app with the configuration window open");
    config_step.dependOn(&config_run.step);

    // Stands in for EVE clients, so the app can be tested without the game.
    const sim = b.addExecutable(.{
        .name = "eve-maj-sim",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/sim.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    sim.subsystem = .windows;
    sim.stack_size = 16 * 1024 * 1024;
    for ([_][]const u8{ "c", "user32", "gdi32", "dwmapi", "shell32", "ole32", "advapi32" }) |library| sim.root_module.linkSystemLibrary(library, .{});
    sim.root_module.addWin32ResourceFile(.{ .file = b.path("sim.rc") });
    sim.root_module.addImport("knots", knots.module("knots"));
    sim.root_module.addImport("ui", knots.module("ui"));
    b.installArtifact(sim);
    const sim_run = b.addRunArtifact(sim);
    sim_run.step.dependOn(b.getInstallStep());
    const sim_step = b.step("sim", "Build and run the client simulator");
    sim_step.dependOn(&sim_run.step);

    // Signs a release's SHA256SUMS.txt for the updater; tools/release/publish.ps1 runs it.
    const sign_sums = b.addExecutable(.{
        .name = "sign-sums",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/release/sign_sums.zig"),
            .target = b.graph.host,
            .optimize = .safe,
        }),
    });
    sign_sums.root_module.addImport("signature", b.createModule(.{ .root_source_file = b.path("src/update/signature.zig") }));
    const sign_sums_run = b.addRunArtifact(sign_sums);
    sign_sums_run.addPassthruArgs();
    const sign_sums_step = b.step("sign-sums", "Sign a release's SHA256SUMS.txt, or make a signing key");
    sign_sums_step.dependOn(&sign_sums_run.step);

    // ZLS runs this on save; a separate, uninstalled artifact lets Zig skip code generation.
    const exe_check = b.addExecutable(.{
        .name = "eve-maj-preview",
        .root_module = exe.root_module,
    });
    // Zig skips code nothing references, so the simulator needs its own check to catch breaks in sim-only files.
    const sim_check = b.addExecutable(.{
        .name = "eve-maj-sim",
        .root_module = sim.root_module,
    });
    const check_step = b.step("check", "Type-check the app and the simulator without building them");
    check_step.dependOn(&exe_check.step);
    check_step.dependOn(&sim_check.step);

    addTests(b, target, knots);
}

fn addTests(b: *std.Build, target: std.Build.ResolvedTarget, knots: *std.Build.Dependency) void {
    // Debug whatever -Doptimize says: only Debug fills undefined memory with 0xAA, so a read of it shows up.
    const tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/tests.zig"),
            .target = target,
            .optimize = .debug,
            // platform/clock.zig reads the local time through libc on Linux.
            .link_libc = target.result.os.tag == .linux,
        }),
    });
    tests.root_module.addImport("ui", knots.module("ui"));
    const test_step = b.step("test", "Run the unit tests");
    test_step.dependOn(&b.addRunArtifact(tests).step);
}

/// Built on Linux alone, as it links the system's X11 libraries.
fn addLinuxApp(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, version: []const u8) void {
    const knots = b.dependency("knots", .{ .target = target, .optimize = optimize, .linux_window = .x11 });
    const exe = b.addExecutable(.{ .name = "eve-maj-preview", .root_module = linuxAppModule(b, target, optimize, knots, version) });
    for ([_][]const u8{ "X11", "Xcomposite", "Xrender", "Xdamage", "Xfixes", "Xrandr", "freetype", "curl", "dbus-1" }) |library| exe.root_module.linkSystemLibrary(library, .{});
    const install = b.addInstallArtifact(exe, .{});
    const linux_step = b.step("linux", "Build the Linux app");
    linux_step.dependOn(&install.step);
    const run_cmd = b.addRunArtifact(exe);
    run_cmd.step.dependOn(&install.step);
    b.step("run", "Run the Linux app").dependOn(&run_cmd.step);
    // A module of its own without the X11 libraries, which the build looks up even for a check, so Windows can check the Linux app.
    const knots_unlinked = b.dependency("knots", .{ .target = target, .optimize = optimize, .linux_window = .x11, .x11_link = false });
    const exe_check = b.addExecutable(.{ .name = "eve-maj-preview", .root_module = linuxAppModule(b, target, optimize, knots_unlinked, version) });
    b.step("check", "Type-check the Linux app without building it").dependOn(&exe_check.step);
}

fn linuxAppModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, knots: *std.Build.Dependency, version: []const u8) *std.Build.Module {
    const module = b.createModule(.{
        .root_source_file = b.path("src/main_linux.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    const options = b.addOptions();
    options.addOption([]const u8, "version", version);
    module.addOptions("build_options", options);
    module.addAnonymousImport("changelog", .{ .root_source_file = b.path("docs/CHANGELOG.md") });
    module.addImport("knots", knots.module("knots"));
    module.addImport("ui", knots.module("ui"));
    // Portraits and alliance logos, which WIC decodes on Windows.
    module.addCSourceFile(.{ .file = b.path("deps/stb/stb_image.c"), .flags = &.{"-std=c99"} });
    return module;
}
