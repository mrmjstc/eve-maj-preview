//! Builds the app, its tests and the release signing tool for Windows, Linux and macOS.
const std = @import("std");

/// The units deps/freetype/modules.h names, and the base they share.
const FREETYPE_SOURCES = [_][]const u8{
    "src/base/ftbase.c",
    "src/base/ftbitmap.c",
    "src/base/ftdebug.c",
    "src/base/ftinit.c",
    "src/base/ftmm.c",
    "src/base/ftsynth.c",
    "src/base/ftsystem.c",
    "src/autofit/autofit.c",
    "src/cff/cff.c",
    "src/psaux/psaux.c",
    "src/pshinter/pshinter.c",
    "src/psnames/psnames.c",
    "src/sfnt/sfnt.c",
    "src/smooth/smooth.c",
    "src/truetype/truetype.c",
};

/// AppKit and ScreenCaptureKit code, called from platform/macos/ through native.h.
const MACOS_SOURCES = [_][]const u8{ "app.m", "capture.m", "clients.m", "dialog.m", "input.m", "loop.m", "permissions.m", "screens.m", "services.m", "tray.m", "windows.m" };
const MACOS_FRAMEWORKS = [_][]const u8{ "AppKit", "ApplicationServices", "AVFoundation", "Carbon", "CoreMedia", "CoreText", "CoreVideo", "IOSurface", "QuartzCore", "ScreenCaptureKit", "ServiceManagement", "UniformTypeIdentifiers" };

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
    // A build without its version would always look out of date to Auto-Update.
    const version = blk: {
        // Zig 0.18 turns Build's root field into a method.
        const build_root = if (@hasField(std.Build, "root")) b.root else b.root();
        const version_path = build_root.joinString(b.allocator, "VERSION") catch @panic("OOM");
        const version_file = std.Io.Dir.cwd().readFileAlloc(
            b.graph.io,
            version_path,
            b.allocator,
            .limited(1024),
        ) catch |err| std.process.fatal("Failed to read '{s}': {t}", .{ version_path, err });
        break :blk std.mem.trim(u8, version_file, &std.ascii.whitespace);
    };
    const semantic_version = std.SemanticVersion.parse(version) catch |err|
        std.process.fatal("Failed to parse VERSION '{s}': {t}", .{ version, err });

    // The tests need knots' core alone; the Linux app's configuration window draws through its X11 backend.
    if (target.result.os.tag == .linux) {
        // ThreadSanitizer has no Windows runtime; a race it finds in shared code is Windows' too.
        const sanitize_thread = b.option(bool, "sanitize-thread", "Build the Linux app and tests with ThreadSanitizer, which reports data races as they happen") orelse false;
        const knots_core = b.dependency("knots", .{ .target = target, .optimize = optimize, .backend = .none });
        addTests(b, target, knots_core, sanitize_thread);
        // The app needs glibc, which knots' accessibility library is built for; the tests also run on musl.
        if (target.result.abi == .gnu) addLinuxApp(b, target, optimize, version, sanitize_thread);
        return;
    }

    if (target.result.os.tag == .macos) {
        const knots_core = b.dependency("knots", .{ .target = target, .optimize = optimize, .backend = .none });
        addTests(b, target, knots_core, false);
        addMacApp(b, target, optimize, version);
        return;
    }

    const exe = b.addExecutable(.{
        .name = "eve-maj-preview",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main_windows.zig"),
            .target = target,
            .optimize = optimize,
        }),
        .version = semantic_version,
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

    const version_header = b.addWriteFiles();
    _ = version_header.add("version.h", b.fmt(
        \\#define APP_VERSION_NUMBERS {d},{d},{d},0
        \\#define APP_VERSION_TEXT "{s}"
        \\
    , .{ semantic_version.major, semantic_version.minor, semantic_version.patch, version }));
    exe.root_module.addWin32ResourceFile(.{
        .file = b.path("app.rc"),
        .include_paths = &.{version_header.getDirectory()},
    });

    exe.root_module.linkSystemLibrary("advapi32", .{});
    exe.root_module.linkSystemLibrary("crypt32", .{});

    // Overlay text is drawn with FreeType (platform/freetype/).
    if (addFreetype(b, target, optimize)) |freetype| exe.root_module.linkLibrary(freetype);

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
    const check_step = b.step("check", "Type-check the app without building it");
    check_step.dependOn(&exe_check.step);

    addTests(b, target, knots, false);
}

fn addTests(b: *std.Build, target: std.Build.ResolvedTarget, knots: *std.Build.Dependency, sanitize_thread: bool) void {
    // Debug whatever -Doptimize says: only Debug fills undefined memory with 0xAA, so a read of it shows up.
    const tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/tests.zig"),
            .target = target,
            .optimize = .debug,
            // platform/clock.zig reads the local time through libc on Linux and macOS.
            .link_libc = target.result.os.tag != .windows,
            .sanitize_thread = sanitize_thread,
        }),
    });
    tests.root_module.addImport("ui", knots.module("ui"));
    if (target.result.os.tag == .macos) addMacSources(b, tests.root_module);
    const test_step = b.step("test", "Run the unit tests");
    test_step.dependOn(&b.addRunArtifact(tests).step);
}

/// Null until the lazy dependency is fetched, which the build runner does and then reruns the build.
fn addFreetype(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.lang.Optimize) ?*std.Build.Step.Compile {
    const source = b.lazyDependency("freetype", .{}) orelse return null;
    const module = b.createModule(.{ .target = target, .optimize = optimize, .link_libc = true });
    module.addIncludePath(b.path("deps/freetype"));
    module.addIncludePath(source.path("include"));
    module.addCMacro("FT2_BUILD_LIBRARY", "1");
    module.addCMacro("FT_CONFIG_MODULES_H", "<modules.h>");
    module.addCMacro("FT_CONFIG_OPTIONS_H", "<options.h>");
    module.addCSourceFiles(.{ .root = source.path("."), .files = &FREETYPE_SOURCES, .flags = &.{"-std=c99"} });
    return b.addLibrary(.{ .name = "freetype", .linkage = .static, .root_module = module });
}

/// Built on Linux alone, as it links the system's X11 libraries.
fn addLinuxApp(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.lang.Optimize, version: []const u8, sanitize_thread: bool) void {
    const knots = b.dependency("knots", .{ .target = target, .optimize = optimize, .linux_window = .x11 });
    const exe = b.addExecutable(.{ .name = "eve-maj-preview", .root_module = linuxAppModule(b, target, optimize, knots, version, sanitize_thread) });
    for ([_][]const u8{ "X11", "Xcomposite", "Xrender", "Xdamage", "Xfixes", "Xrandr", "xcb", "freetype", "curl", "dbus-1" }) |library| exe.root_module.linkSystemLibrary(library, .{});
    // A release pins an older glibc than the build machine's libraries need; users load their own at runtime.
    exe.linker_allow_shlib_undefined = true;
    const install = b.addInstallArtifact(exe, .{});
    const linux_step = b.step("linux", "Build the Linux app");
    linux_step.dependOn(&install.step);
    const run_cmd = b.addRunArtifact(exe);
    run_cmd.step.dependOn(&install.step);
    b.step("run", "Run the Linux app").dependOn(&run_cmd.step);
    // A module of its own without the X11 libraries, which the build looks up even for a check, so Windows can check the Linux app.
    const knots_unlinked = b.dependency("knots", .{ .target = target, .optimize = optimize, .linux_window = .x11, .x11_link = false });
    const exe_check = b.addExecutable(.{ .name = "eve-maj-preview", .root_module = linuxAppModule(b, target, optimize, knots_unlinked, version, sanitize_thread) });
    b.step("check", "Type-check the Linux app without building it").dependOn(&exe_check.step);
}

fn linuxAppModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.lang.Optimize, knots: *std.Build.Dependency, version: []const u8, sanitize_thread: bool) *std.Build.Module {
    const module = b.createModule(.{
        .root_source_file = b.path("src/main_linux.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .sanitize_thread = sanitize_thread,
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

fn addMacSources(b: *std.Build, module: *std.Build.Module) void {
    module.addCSourceFiles(.{ .root = b.path("src/platform/macos/native"), .files = &MACOS_SOURCES, .flags = &.{ "-fobjc-arc", "-Wall", "-Wextra" } });
    for (MACOS_FRAMEWORKS) |framework| module.linkFramework(framework, .{});
}

/// Built on macOS alone, as it links the system's frameworks; `-Dtarget=native` lets Zig find them.
fn addMacApp(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.lang.Optimize, version: []const u8) void {
    const knots = b.dependency("knots", .{ .target = target, .optimize = optimize });
    const module = b.createModule(.{
        .root_source_file = b.path("src/main_macos.zig"),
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
    addMacSources(b, module);
    module.linkSystemLibrary("curl", .{});
    if (addFreetype(b, target, optimize)) |freetype| module.linkLibrary(freetype);

    const exe = b.addExecutable(.{ .name = "eve-maj-preview", .root_module = module });
    const install = b.addInstallArtifact(exe, .{});
    const macos_step = b.step("macos", "Build the macOS app");
    macos_step.dependOn(&install.step);
    const exe_check = b.addExecutable(.{ .name = "eve-maj-preview", .root_module = module });
    b.step("check", "Type-check the macOS app without building it").dependOn(&exe_check.step);
}
