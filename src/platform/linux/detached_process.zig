//! Starting another program that outlives the call, as opening a link through xdg-open does, without leaving a zombie behind.
const std = @import("std");

// std.c declares execve alone, which doesn't search PATH.
extern "c" fn execvp(file: [*:0]const u8, argv: [*:null]const ?[*:0]const u8) c_int;

/// Starts `argv[0]`, found on PATH, in its own session, from `working_dir` unless it's null; doesn't log.
pub fn start(argv: [*:null]const ?[*:0]const u8, working_dir: ?[*:0]const u8) !void {
    // The grandchild writes errno here if chdir or exec fails; close-on-exec gives the parent end-of-file once exec succeeds.
    var exec_error: [2]std.c.fd_t = undefined;
    if (std.c.pipe2(&exec_error, .{ .CLOEXEC = true }) != 0) return error.PipeFailed;
    defer _ = std.c.close(exec_error[0]);
    const null_device = std.c.open("/dev/null", .{ .ACCMODE = .RDWR, .CLOEXEC = true });
    if (null_device < 0) {
        _ = std.c.close(exec_error[1]);
        return error.OpenFailed;
    }
    defer _ = std.c.close(null_device);

    const child = std.c.fork();
    if (child < 0) {
        _ = std.c.close(exec_error[1]);
        return error.ForkFailed;
    }
    // Forked twice so init reaps the program; only async-signal-safe calls run between fork and exec.
    if (child == 0) {
        const grandchild = std.c.fork();
        if (grandchild < 0) std.c._exit(1);
        if (grandchild == 0) {
            _ = std.c.setsid();
            // Otherwise the program's output lands in the app's terminal, and holds an ssh session open.
            for ([_]std.c.fd_t{ 0, 1, 2 }) |stream| _ = std.c.dup2(null_device, stream);
            const has_changed_dir = if (working_dir) |dir| std.c.chdir(dir) == 0 else true;
            if (has_changed_dir) _ = execvp(argv[0].?, argv);
            const code: c_int = std.c._errno().*;
            _ = std.c.write(exec_error[1], std.mem.asBytes(&code), @sizeOf(c_int));
            std.c._exit(127);
        }
        std.c._exit(0);
    }
    _ = std.c.close(exec_error[1]);
    var status: c_int = 0;
    if (std.c.waitpid(child, &status, 0) < 0) return error.WaitFailed;
    // A wait status of 0 is a normal exit with code 0.
    if (status != 0) return error.ForkFailed;

    var code: c_int = 0;
    if (std.c.read(exec_error[0], std.mem.asBytes(&code), @sizeOf(c_int)) > 0) return error.ExecFailed;
}
