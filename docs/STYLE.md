# Zig Style Guide

How every file in `src/` should read. Where this guide and the [official Zig style guide](https://ziglang.org/documentation/master/#Style-Guide) disagree, this guide wins; each deviation is deliberate and noted.

`zig fmt` is the formatter. Nothing here overrides its output.

## 1. File layout

Every file follows this order:

```zig
//! One sentence: what this module owns or does.
const std = @import("std");
const folder_watch = @import("../platform/folder_watch.zig");
const config_mod = @import("../config.zig");
const lines = @import("lines.zig");
const log = @import("../log.zig");

const Config = config_mod.Config;
const slog = log.Scoped("chatlog");

pub const MAX_LINE_LENGTH = 4000;

pub const Monitor = struct { ... };

var g_monitor: ?*Monitor = null;

pub fn start(...) !void { ... }
fn helper(...) void { ... }

test "parseChatLine reads the system after the colon" { ... }
```

1. `//!` header: required, one line. Say what the module owns or is responsible for, not how it works.
2. Imports: `std`, then `platform/`, then project modules, with `log` last.
3. Aliases pulled out of imports (`const Config = config_mod.Config;`) and `slog`. Never pull a type straight out of an import line (`const Config = @import("config.zig").Config;`): import the module, then alias it here.
4. Constants, then types, then globals, then public functions, then private helpers.
5. `test` blocks at the bottom. An alias only the tests use (`const testing = std.testing;`) and the constants and helpers they share sit just above them, never between two tests.

Inside a type, its public methods come before its private ones too, apart from the files that group by API area (§8).

Re-exports (`pub const ThumbnailWindow = window_mod.ThumbnailWindow;`) go straight after the aliases, and only when callers really should reach the type through this module.

## 2. Naming

| Kind | Style | Example |
|---|---|---|
| Types, and functions returning `type` | `TitleCase` | `ProfileStore`, `Tracker(Window)` |
| Functions | `camelCase` | `parseGameLine` |
| Variables, parameters, fields | `snake_case` | `source_hwnd` |
| Module-level constants | `SCREAMING_SNAKE` | `HIDE_DEBOUNCE_TIMER_ID` |
| Mutable globals | `g_` + `snake_case` | `g_held_buffer` |
| Enum variants, error names | `snake_case` / `TitleCase` | `.jump`, `error.OpenFailed` |

- **Deviation: constants.** Upstream Zig uses `snake_case` for constants. This codebase uses `SCREAMING_SNAKE` for module-level values (numbers, strings, IDs) so they stand out from locals. Keep it consistent; don't mix. A `const` inside a type (`MapPanel.min_width`) or a function stays `snake_case`.
- **Deviation: style values.** `dialog/knots/style.zig`'s `Style` values and theme are named like what they style (`pub const section: Style`), not `SCREAMING_SNAKE`. The plain numbers and colours there still are (`CONTROL_HEIGHT`, `BORDER`).
- **Deviation: camelCase fields.** Only allowed where a struct mirrors another program's schema: Win32 struct definitions in `platform/windows/win32.zig`, or JSON another program writes, parsed straight into a struct. A file the app saves itself gets a `Wire` instead (config types, `clients/auto_colors.zig`'s `File`): `config/wire.zig` saves a field `start_x` as `startX` and an enum tag `top_left` as `TopLeft`. An enum saved by its exact tags declares `saves_tags_verbatim` (`Language`'s ISO codes).
- **Deviation: Win32 message parameters.** Parameters carrying a Win32 message or hook's raw values keep their Win32 names, `wParam`, `lParam` and `nCode`, wherever they're passed on (window procedures, hook and enum callbacks, and helpers they hand them to). Never `lparam` or `code`. Other parameters of those callbacks follow the normal rules (`hwnd`, `msg`, `id_object`).
- **Import aliases** use the file stem (`lines`, `wire`, `scout`). Only when the bare stem would clash with another import, or a field, local, parameter, capture, or declaration in that file, add `_mod` (`config_mod`, because `config` is a common field name) or a word saying which one it is (`activity_lines` beside `lines`). Do neither pre-emptively. The one exception is `platform/virtual_keys.zig`, imported as `vk` after the Win32 term (`VK_*`).
- **Allocators**: `allocator` for a general allocator, `arena` when the caller is expected to pass an arena and the callee never frees. Not `alloc` or `gpa`.
- **Log scope** is the file stem, prefixed by its folder when the stem alone is ambiguous (`"activity_tracker"`). Files in one feature may share a scope (`"config"`) when their messages belong together.
- Name booleans as statements: `is_`, `are_`, `has_`, `can_` or `should_` for a state (`is_visible`, `are_thumbnails_shown`, `has_focus`), past tense for a result of something that happened (`existed`, `added`), or a third-person verb (`wraps`, `shows_thumbnails`). A field mirroring an external API or the profile JSON keeps its name (knots' `.disabled`, config's `enabled`). Name counts `*_count` and indices `*_index`.
- A type's name doesn't repeat its namespace, which callers already write: `chatlog.Monitor`, not `chatlog.ChatlogMonitor`, and `config.Thumbnail`, not `config.ThumbnailConfig`. A type named exactly for its file (`config.Config`) is fine. Don't alias such a name back to a bare one that's vague alone (`const Global = config.Global;`): write `config.Global`.
- Name a function that returns a value for what it returns (`runningName()`, not `running()`). A plain noun is fine (`rect()`, `dpi()`), as in std, until a local in the file needs the name: Zig forbids shadowing. Never with a `get` prefix (`eveWindows()`, not `getWindows()`), even for a lookup or a wrapper over an API's `Get…`.
- A number used once, with a `///` saying why, may stay inline (`.min = 130`); a limit in a config type's `ranges` needs no `///` unless it's surprising. A number two places must agree on gets a named constant (`NUMBER_WIDTH`).
- Include units in names when the type doesn't carry them: `interval_ms`, `window_seconds`, `event_timestamp`.
- Spell words out. `thumbnail` not `thmb`, `character_name` not `cname`, `timestamp` not `ts`, `Context` not `Ctx`, `delta_x` not `dx`, `point` not `pt`, `dimensions` not `dims`, `properties` not `props`, `name_length` not `name_len`, `text_buffer` not `text_buf`, `argument` not `arg`, and `_pointer` not `_ptr` (std's own `key_ptr` and `value_ptr` stay). Win32's usual short names stay (`hwnd`, `hdc`, `rect`, and `hr` for an `HRESULT`). Single letters are fine only for loop captures (`i`, `it`), colour channels (`r`, `g`, `b`), the terms of a published formula (OKLab's `l`, `m`, `s`), and an `if (x) |v|` capture used within a line or two.
  - **Exception: saved settings.** `bg_color`, `text_bg_color`, `bg_corner_radius`, `custom_text_alt`, `merge_window_sec`, `kill_lifetime_min` and `shrink_sec` stay, since renaming the field renames its key in every profile, and code passing one on may keep its name. Spell out a new setting.
- A comparator's pair is `first` and `second`, never `a` and `b`.
- A null-terminated copy is `terminated_name`, not `name_z`.

## 3. Comments

Prefer clear code over comments. Do not comment code that is already self-explanatory.

Add a comment only when it explains why something is done, a non-obvious invariant, subtle Zig behavior, a workaround, or an important constraint. Before adding one, ask: "Would a competent Zig programmer understand the code without this?" If yes, leave it out.

- Never restate what the code does. No comments on obvious control flow, assignments, calls, or straightforward logic.
- Keep comments terse: one short sentence or less, judged by what it says, not its punctuation. No comment blocks, section headers (`// ==== Helpers ====`), or narrating the implementation.
- Short isn't cryptic. Write a plain sentence that reads right the first time: give it a subject and a verb, name what "it" or "that" means, and don't drop the words that connect the clauses. If a comment only fits by reading like a riddle, cut what it says rather than how it says it: `// Shown at the top, so it isn't mistaken for Close All Clients` rather than `// Top: seen, away from Close All`.
- Two clauses may share a sentence with `;`. A comment that needs a third is carrying too much: shrink the signature, or move each fact onto the field it belongs to.
- Don't add comments just because you changed nearby code. Remove or fix redundant or inaccurate comments in code you touch.
- Judge a comment against the whole file and its callers, not the lines around it: what it claims may have changed further down, or a caller may already do what it describes.
- A doc comment adds only what the name and signature don't say. On `fillTextBackground`, write `/// Clipped to the buffer.`, not `/// Fills a text run's background rect, clipped to the buffer.`
- If a comment exists only because the code is unclear, fix the code in its own change rather than explaining it.
- Spell comments and test names the British way (`colour`, `grey`, `centre`, `neighbour`). Code keeps American spelling (`accent_color`), and names shown to the user stay as shown (Blank Color).
- Quoted game text stays verbatim, however long.

### Which comment to use

| Form | Use for |
|---|---|
| `//!` | File header (required, one line). |
| `///` | A `pub` declaration or field whose contract isn't obvious from its name and type. |
| `//` | Why a specific line or block does something surprising. |

### What `///` is for

A doc comment states a contract the signature can't express. These are worth writing:

- **Ownership:** `/// Takes ownership of cfg, freeing it on failure.` or `/// Borrows from the parsed line.`
- **Thread or lock requirements:** `/// Worker thread only.` or `/// Caller holds mutex.`
- **Units and sentinels:** `/// YYYYMMDDHHMMSS, or 0 if unreadable.`
- **Lifetime and order:** `/// Must only be called after the worker thread has stopped.`
- **Shape of `anytype`:** `/// patch mirrors Config's nesting, e.g. .{ .display = .{ .start_x = 10 } }.`
- **Design choices a reader would otherwise "fix":** `/// Searched linearly: there are only ever a few dozen.`

Zig gives parameters no doc comments, so when several parameters or an `anytype`'s members each need a contract, give each, or each kind, its own line under an optional one-line summary: ``/// `covered`: only the first MAX_COVERED count.`` or ``/// `Window` methods: `redraw` and `toggleCollapsed`.`` Prefer an options struct whose fields carry their own docs when the signature can take one.

Don't write `/// Initializes the struct.` on `init`, `/// Returns the name.` on `getName`, or parameter-by-parameter lists.

Each field keeps its own ownership or thread doc. Don't merge them into one comment (`/// Both strings owned.`), which stops applying as soon as a field is added or moved.

### TODOs

Don't leave `TODO`/`FIXME` in committed code. Fix it, or track it outside the source.

## 4. Error handling

Always log before giving up on a failure. Whether "giving up" means `return err` (propagate) or `return` or a fallback (stop here) is set by the function's own return type, not a free choice. Never write a bare `catch {}` or an unlogged `catch return;` outside the three exceptions below.

- A `!T`-returning function propagates: `try`, or `catch |err| { slog.err(...); return err; }` when the call site has context worth adding before it bubbles up.
- Anything else (`void`, `?T`, WinEvent/extern callbacks that can't return an error) logs via `slog` and stops.
- If the callee's doc comment says it logs its own failures (e.g. `http_client.fetch`), a caller may `catch return` without logging again.
- **Exception, statically-safe formatting:** `catch unreachable` on a buffer that provably can't overflow asserts there's no failure; it isn't handling one. A float from the user or a file is never provably safe, since `{d}` can print hundreds of digits: format it into an arena with `allocPrint` instead.
- A logged fallback reads `catch |err| blk: { slog.warn("Failed to ...: {}", .{err}); break :blk fallback; }`, never a bare `catch fallback`.
- **Exception, teardown paths:** a destructor or shutdown path, or the logger's own write/rotate code, can't act on the failure, and logging would be circular or pointless. Silent `catch {}` is fine.
- **Exception, high-frequency formatting:** per-tick or per-row writes into a bounded writer (e.g. `list_view.zig`'s stat text), where a truncated fallback is visible on screen. Logging would spam, so silent `catch {}` is fine.
- **Error names:** default to `XxxFailed` for "an OS/API call didn't succeed." Use `MissingX`/`InvalidX` for validation or parsing failures where the reason matters. Give two errors from the same feature different shapes only when callers branch on the difference, and comment why.
- **`!T` vs `?T`:** prefer `!T` unless "no value" is a normal, expected outcome (a lookup allowed to miss).
- **Raw Win32 BOOL/handle returns:** check and log/propagate on first-time resource creation (`CreateWindowExA`, `SetTimer` at startup, `SetWindowsHookExA`). Discard with `_ =` for calls that reconfigure or tear down an already-valid resource (`ShowWindow`, `SetWindowPos`, `DestroyWindow`, `KillTimer`, `ReleaseDC`). Check the API's documented return first: some (`ShowWindow`) return the *previous* state, not success or failure.
- **`errdefer`** goes on the line right after the acquisition it undoes.
- No `@panic` and no `orelse unreachable` on values that come from the OS, files, or users.

### Log messages

- Start with `Failed to <verb> ...` for failures. Sentence case, no trailing period.
- An expected "nothing to do" outcome, e.g. a cycle hotkey with no character running, isn't a failure: log it at `info` or `debug`, without the prefix.
- A `warn` about a fallback the app took, where no call failed, says what it did instead of `Failed to`: `"'{s}' {d} out of range, clamping to {d}"`.
- In `warn` and `err` messages, quote names and paths with `'{s}'` so empty or space-padded values are visible.
- Put the error last: `slog.err("Failed to load profile '{s}': {}", .{ name, err });`
- Print the OS's error codes as std does: decimal for a Win32 error (`GetLastError`, a registry call's result) or an errno, `error {d}`, and lowercase hex after its kind for an `HRESULT` or other status, `HRESULT 0x{x}`.
- A returned error can't carry the OS's code, so a failed Windows call returns its error through `platform/windows/os_error.zig`, which logs the code at the level the caller logs the error: `orelse return os_error.last(.err, error.CreateWindowFailed)`. The few GDI calls that set no code (`GetDC`, `CreateCompatibleDC`) return theirs plain.
- Choose the level by what the user loses: `err` for lost data or a broken feature, `warn` for a degraded fallback, `info` for state changes worth seeing in a bug report, `debug` for everything else.
- Use `slog` only. `std.debug.print` belongs inside `log.zig`.
- Each root (`main_windows.zig`, `main_linux.zig`) sets `std_options.logFn = log.stdLogFn`, so std's and dependencies' `std.log` lines reach the log file.

## 5. Memory and ownership

- A type that owns resources has `pub fn init(...) T` (or `!T`) and `pub fn deinit(self: *T) void`. Heap-allocated singletons use `create`/`destroy`.
  - **Exception, one OS handle:** a type wrapping a single OS handle (a folder listing, a socket, a hook) opens with `open` and ends with `close`, as std's `File` and `Dir` do.
- `deinit` frees everything the type owns and never fails.
- Store an `allocator` field only when the struct owns allocations it has to free later. Otherwise take it as a parameter.
- `std.ArrayList` is unmanaged (since 0.16): pass the allocator to `append`/`deinit`, and don't wrap it to hide that.
- Hash maps are unmanaged too (`std.AutoHashMapUnmanaged`, `std.StringHashMapUnmanaged`, `std.array_hash_map`), as std's array hash maps already are: start from `.empty` and pass the allocator to `put`/`deinit`.
- Document ownership on every `[]const u8` or pointer field or return value that isn't obviously owned: "Borrows from X" or "Owned; freed in deinit".
- Use an arena for build-then-discard work (parsing an import, building a JSON reply). Free the arena, not its contents.
- Pair every allocation in a loop with `errdefer` or explicit cleanup on the `continue` path (see `SystemNameSnapshot.capture`).

## 6. Idioms

- **Decl literals:** prefer `.init`, `.empty`, `.{}` and `.fromMilliseconds(1)` where the result type is known: `.names = .init(allocator)`. For a local, put the type on the left so it is: `var arena: std.heap.ArenaAllocator = .init(allocator);`, not `var arena = std.heap.ArenaAllocator.init(allocator);`. The same goes for `try .init(...)` and struct literals (`const entry: PendingAutoMove = .{ ... }`).
  - **Exception, `catch` and `orelse`:** neither passes the result type to its left side, so `var session = Session.init() catch ...` and `var files = MatchingFiles.init(...) orelse ...` keep the type on the right.
  - **Deviation: knots UI.** Files importing `ui` build their trees from `const row = Rect{ ... }` literals; keep that form there for the UI's own types, but a type from another module (`config.`, `std.`) still goes on the left.
- **Deprecated std:** don't use what the standard library marks `/// Deprecated` (`std.fmt.bufPrint`, `std.mem.indexOf`, `std.StaticBitSet`, ...); use what its doc comment names. `style_check.py` reads them from the installed std.
- **`Self`:** use `const Self = @This();` only inside a type-returning function (generics). Everywhere else, name the type: `self: *ProfileStore`.
- **Receivers:** `self: *const T` for read-only methods, `self: *T` for mutating ones, `self: T` only for small value types. A type declared inside a method that already has `self` names its receiver for what it is (`context`), since Zig forbids the shadow.
- **Optionals:** unwrap with `orelse return`, `orelse continue`, or `if (x) |v|`. Avoid `.?` unless a line above proves it's non-null. `.?` on a comptime-known value is fine, since a null is a compile error rather than a crash.
- **`unreachable`** is fine where a `///` documents the precondition that rules the case out, e.g. "`position` must be below the total". Never for values from the OS, files or users.
- **Switches on project enums:** list every variant, no `else =>`, so adding a variant is a compile error at every site that needs updating.
- **Saturating and wrapping operators** (`-|`, `+%`) show intent. Use them rather than manual clamps.
- **`inline`** only where the code doesn't compile without it: Zig reserves it for semantics, not speed. An `inline for` over a tuple of plain values is a `for` over an array: `for ([_]u5{ 16, 8, 0 }) |shift|`.
- **Enum-keyed arrays** are `std.EnumArray(E, T)`, not `[n]T` indexed by `@backingInt(e)`. An array laid out by position, which an enum only sometimes picks from, stays an array.
- **A value whose meaning depends on a kind** is a tagged union (`union(enum) { node: NodeIndex, toggle: Toggle, ... }`), not a `kind` enum beside an integer holding whichever value it needs, so an enum never round-trips through an integer field.
- **Enums stay enums** between functions: return the tab, not its number. Convert an integer into one only at a boundary (a file, the OS, grid arithmetic), with `std.enums.fromInt` unless the integer is proven in range.
- **An index or ID with a type name** is its own type, `enum(u16) { _ }` with `fromInt` and `toInt` (as `universe.SystemIndex`), not an alias of an integer, so a region can't pass for a system or a count for either. A lookup returns that type, not a bare `?u16` (`Layout.nodeAt` returns a `NodeIndex`).
- **JSON is parsed into structs** whose fields are the JSON's names, with `.ignore_unknown_fields = true` for other programs' replies, or `std.json.ArrayHashMap` for an object of arbitrary keys. A `std.json.Value` is for JSON whose shape isn't known, or that's changed rather than read: `config/`'s field-by-field reading and migrations.
- **Rect extents** come from the type's methods: `rect.width()`, `rect.topLeft()`, `rect.size()`, `rect.center()`, `rect.containsPoint(point)`, and `Rect.fromSized` to build one from a corner and a size, never `rect.right - rect.left`. Any other type with edges gets its own `width()` and `height()`.
- **Zeroed arrays** are `@splat(0)`. `std.mem.zeroes` is for extern structs.
- **`anytype`:** for comptime reflection (config patches, generic writers), or to take any type with the members a function uses, as in std. Where only one type fits, name it. Document the expected shape with `///`, listing the fields and methods it needs.
- **Early returns** over nested `if`s. Guard clauses first.
- **Two or more `bool` parameters** become an options struct or an enum, so a call doesn't read `init(index, count, true, true)`.
- **Slices over pointers** plus lengths. Fixed buffers on the stack (`var buf: [256]u8 = undefined;`) for bounded formatting.
- **`comptime` checks** (`comptime std.debug.assert(...)`, `@compileError`) for invariants between types, such as a wire struct matching its config struct.

## 7. Globals and threads

- Keep globals to what Win32 callbacks and singletons need. Everything else goes through a struct.
- A global is private to its file, which offers functions for what others need of it. Only `app.g_app` is `pub`.
- Pointer globals set at startup are `?*T = null`, and unwrapped at the use site.
- Every field that more than one thread can reach has a doc comment naming its owning thread or the mutex that guards it. Declare the mutex next to the fields it guards.
- Data owned by one thread stays owned by that thread. Hand data over through a queue (`chatlog/queue.zig`) rather than sharing it under a lock.
  - **Exception, shared tables:** what one thread keeps adding to while another reads it in place is shared under a mutex (`activity/tracker.zig`, `chatlog/character_ids.zig`).
- A one-shot background thread starts through `util/background.zig`'s `Job` or `Queue`, and is handed what it works on plus a `Run`, never a pointer to its owner. A thread that needs state across runs gets it moved in and hands it back with its result (`map/zkill_feed.zig`'s `Progress`).
  - **Exception, progress:** a thread whose owner shows how far it has got may be given that owner, if App keeps the owner until exit and every field both threads reach is atomic (`update/install.zig`'s `Install`).

## 8. Platforms

### Facades

Shared code reaches the OS through a facade: a top-level `platform/` file that picks one backend for the OS it's built for.

```zig
const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/folder_watch.zig"),
    .linux => @import("linux/folder_watch.zig"),
    else => @compileError("Unsupported OS"),
};

pub const FolderWatch = struct {
    impl: impl.FolderWatch,

    /// False once the watch is lost, e.g. its folder was deleted.
    pub fn rearm(self: *FolderWatch) bool {
        return self.impl.rearm();
    }
};
```

- Backends live in `platform/windows/`, `platform/x11/` (the display) or `platform/linux/` (the rest of the OS); `platform/freetype/` is a library both OSes' text shares, and counts as a backend. A selector names both OSes and ends in `@compileError`, so another OS fails to build rather than silently getting Linux's backend.
- The facade declares the API and carries its docs; its functions and methods forward to `impl`. Don't re-export a backend's declaration (`pub const Window = impl.Window;`): wrap a type as a struct holding `impl` and a function as one that forwards. Constants and native handle types are the exceptions.
- A facade picks a module even when each function is a single call, so every facade reads the same.
- A top-level `platform/` file compiles and means something on every OS: a facade or a shared type (`WindowId`, `WindowEvent`, `virtual_keys`). Win32 and Xlib calls, and modules for one OS only, live in that OS's backend folder.
- Only `platform/`, the entry points (`main_windows.zig`, `main_linux.zig`) and `tests.zig` import a backend.
- Nothing outside a selector, the entry points and `tests.zig` tests `builtin.target.os.tag`. Code that does something on one OS only reads a capability constant the facade exports, which says why it differs (`cpu_priority.IS_SUPPORTED`).
- A feature whose OS code needs the app's types (`tray/`) keeps it in backend files named for the OS (`tray/windows.zig`, `tray/x11.zig`) and picks one with the same selector.
- Use std where it already covers both OSes; a facade is for what std doesn't.

### Declarations

- Win32 declarations live in `platform/windows/win32.zig`. The only exception is a library used by one module alone (winmm and Media Foundation in `platform/windows/sound_player.zig`, SAPI in `platform/windows/speech.zig`), which may declare its own `extern`s.
- Xlib's declarations live in `platform/x11/xlib.zig`, libxcb's in `platform/x11/xcb.zig`, FreeType's in `platform/freetype/freetype.zig`, libcurl's in `platform/linux/curl.zig` and libdbus's in `platform/linux/dbus.zig`; each keeps its library's own names (`PropertyNotify`, `xcb_connection_t`, `FT_Pos`, `CURLOPT_URL`, `DBusMessage`) and follows the rules for `win32.zig` below.
- `win32.zig` groups declarations by API area (messages, GDI, COM, ...) rather than §1's constants-types-functions order, so related declarations sit together.
- Wrap anything reused in more than one place in a small helper in `platform/`.
- `win32.zig` doesn't log. Its helpers report failure through their return value, and callers log.
- Each handle type is its own `*opaque {}` (`HWND`, `HDC`, `HINTERNET`), as in `std.os.windows`, so the compiler catches one passed for another. Only kernel objects that any wait or `CloseHandle` takes stay `HANDLE`. A handle type is never optional: write `?HWND` where it can be null.
- `HWND_TOP` as `@ptrFromInt(0)` doesn't compile against the non-`allowzero` `HWND`. Use `HWND_NOTOPMOST` with `SWP_NOZORDER` instead.
- Extern callbacks (`WNDPROC`, WinEvent hooks) use `callconv(.c)`, can't return errors, and so follow the log-and-stop rule.

## 9. Module organization

- Group modules in feature subfolders (`chatlog/`, `notifications/`, `config/`). A top-level `src/foo.zig` is for a feature's entry point or a genuinely cross-cutting module.
- Keep logic that needs no Win32, I/O or globals (parsing, layout math, formatting) in pure functions. When it's substantial or the host file imports `platform/`, give it its own file, e.g. `chatlog/lines.zig` ("no I/O"), so tests can import it without the app. "No I/O" means it reads no files, network or OS state; it may still use `platform/`'s types and log through `slog`, which stays silent in tests. Don't split a few trivial lines just to test them.
- Split a file when it has two unrelated reasons to change, not at a line count.
- Avoid import cycles through `main_windows.zig`. Pass what a module needs in, rather than reaching back up for it.
- `app.zig` never branches on a setting. The feature checks its own, and `App` calls it unconditionally (see ARCHITECTURE.md's `App` invariants).

## 10. Tests

- Pure modules carry `test` blocks at the bottom of the file and are listed in `src/tests.zig`.
- Name tests as a claim: `test "undock line with a station containing ' to ' uses the last one"`.
- Use `std.testing.allocator` so leaks fail the test.
- `expectEqual` gives both arguments one type, so write `expectEqual(2, count)`, not `expectEqual(@as(u8, 2), count)`. Keep `@as` only where the value has no type without it (`@intCast(...)`, `.{ ... }`).
- Test code doesn't touch Win32, the filesystem, or globals.

## Checklist for a file

- [ ] One-line `//!` header
- [ ] Imports ordered; `_mod` only where there's a clash; `slog` declared if the file logs
- [ ] Module-level constants `SCREAMING_SNAKE`, globals `g_`, fields and enum tags `snake_case` (unless mirroring Win32 or another program's JSON)
- [ ] No comment that restates code; every `///` states a contract
- [ ] Every comment is one sentence and still true of the code as it stands
- [ ] No comment refers to code that no longer exists, and no doc comment sits on the wrong declaration
- [ ] No bare `catch {}` or unlogged `catch return` outside the three exceptions
- [ ] Every owned resource has `deinit`; every acquisition that can leak has `errdefer`
- [ ] Borrowed slices and cross-thread fields are documented
- [ ] Exhaustive switches on project enums
- [ ] Pure logic split out and tested where practical
