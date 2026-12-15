# Testing

- **Unit tests** cover pure logic: log parsing, hotkeys, layout math, formatting. They need only Zig and run in CI.
- **End-to-end and performance tests** run the real app against stand-in EVE clients in the test VMs, from their own repo (below).

## Unit tests

```powershell
zig build test
```

Tests sit at the bottom of the file they test, and each such file is listed in `src/tests.zig`. Only code with no Win32, file or global access can be tested this way, which is why that logic lives in files of its own ([STYLE.md](STYLE.md) §9, §10).

### Data races

On Linux, `-Dsanitize-thread` builds the tests and the app with ThreadSanitizer, which reports a data race or an inverted lock order as it happens. Windows has no runtime for it, but most threaded code is shared, so a race found on Linux is fixed for both. Run the app in the Linux VM with the feeds and dialog in use, reports going to a file:

```sh
zig build linux -Dtarget=native --search-prefix ~/linkprefix -Dsanitize-thread
TSAN_OPTIONS="log_path=/tmp/tsan" ./zig-out/bin/eve-maj-preview
```

libdbus reports an inverted lock order between opening and closing the session bus; both are on the main thread, so it can't deadlock.

## End-to-end and performance tests

These live in their own repo, [eve-maj-preview-testing](https://github.com/mrmjstc/eve-maj-preview-testing) (private): a stand-in EVE client for Windows and Linux, and a Python harness that runs the app against it in the test VMs. Every test measures the app's CPU, wakes and memory as it goes. It covers starting and switching between clients, idle, log traffic, each setting's cost, soak runs for leaks, and A/B comparisons between builds. Its README explains how to run it.
