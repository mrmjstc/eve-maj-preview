"""Mechanical checks for the rules in docs/STYLE.md that a script can decide.

Usage, from the repo root:
    python tools/checks/style_check.py [--advisory] [path ...]

Errors are rule violations and make the exit code 1. Advisories (--advisory) are
heuristics a reviewer has to judge. A deliberate exception goes in
tools/checks/allow/style_check.txt as `<rule> <path under src/ or *> <text on the line>  # reason`;
a run over all of src/ also fails on an entry that no longer matches anything.
Each check names the STYLE.md section it enforces.

Left to the reviewer, since a script can't decide them: whether a comment restates the code, stale or
misplaced docs, ownership docs on fields that aren't obviously owned, cross-thread docs, exhaustive
switches on project enums (needs types), errdefer placement, numbers or strings two files must agree on,
a float formatted into a fixed buffer, whether pure logic has been split out, and whether related
declarations (a colour among the palette, a global beside the one it works with) sit together.
"""
import argparse
import os
import re
import subprocess
import sys

from shared import SRC, Finding, allowlist, code_only, read_text, report, src_path, stale_allowlist

# §8: modules allowed their own externs, for a library only they use.
EXTERN_FILES = {"platform/windows/win32.zig", "platform/x11/xlib.zig", "platform/x11/xcb.zig", "platform/freetype/freetype.zig", "platform/linux/curl.zig", "platform/linux/dbus.zig", "platform/windows/sound_player.zig", "platform/windows/speech.zig", "platform/http_client.zig", "platform/linux/clock.zig", "platform/linux/image.zig", "platform/linux/detached_process.zig", "platform/linux/debug_terminal.zig"}
# §2: letters a capture may keep however long its block: an index, positions, colour channels and OKLab's terms.
SINGLE_LETTER_CAPTURES = set("ixyrgblms_")
# §2: abbreviations STYLE.md spells out, as a whole name or a name part.
BANNED_NAMES = {"ts", "cnt", "ctx", "idx", "tmp", "exe", "cfg", "mgr", "num", "val", "btn", "wnd", "str", "pos", "ptr", "buf", "len", "dx", "dy", "pt", "bmi", "nid", "fmt", "attrs", "iter"}
BANNED_PARTS = {"ts", "cnt", "ctx", "idx", "tmp", "exe", "cfg", "mgr", "btn", "wnd", "dims", "props", "procs", "bufs", "buf", "ptr", "arg", "attrs", "iter"}
# §2: abbreviations that only read as one at a name's end: `z` alone is an axis, `w` alone a width.
BANNED_SUFFIXES = ("_len", "_z", "_w")
# §8: files mirroring a C header's names and grouping, which keep its constants' case and its order.
HEADER_FILES = {"platform/windows/win32.zig", "platform/x11/xlib.zig", "platform/x11/xcb.zig", "platform/freetype/freetype.zig", "platform/linux/curl.zig", "platform/linux/dbus.zig"}
# §1: the last line of a type's opening, as zig fmt leaves it.
TYPE_OPENING = re.compile(r"\b(?:struct|enum|union|opaque)(?:\([\w.()]*\))? \{$")
# §2: Win32 message parameters keep their Win32 spelling.
WIN32_PARAM_MISSPELLINGS = {"lparam": "lParam", "wparam": "wParam", "ncode": "nCode", "l_param": "lParam", "w_param": "wParam"}
WIN32_PARAM_NAMES = {"wParam", "lParam", "nCode"}
# §2: files whose fields, parameters or enum tags mirror an external schema: Win32 and COM structs.
SCHEMA_FILES = ("platform/windows/win32.zig", "platform/x11/xlib.zig", "platform/x11/xcb.zig", "platform/freetype/freetype.zig", "platform/linux/curl.zig", "platform/linux/dbus.zig", "platform/windows/sound_player.zig", "platform/windows/speech.zig", "platform/windows/image.zig", "platform/http_client.zig")
# §8: folders, or a feature's file stems, holding one OS's code behind a facade.
BACKEND_NAMES = {"windows", "x11", "linux", "freetype"}
# §8: each OS's startup and every OS's tests, which may import a backend or test the OS.
OS_ROOT_FILES = {"main_windows.zig", "main_linux.zig", "tests.zig"}
OS_SELECTOR = re.compile(r"^const impl = switch \(builtin\.target\.os\.tag\) \{$")
SINGLE_LETTERS_ALLOWED = set("ixyrgbalms") | {"it"}
BOOL_PREFIXES = ("is_", "are_", "has_", "should_", "was_", "were_", "can_", "needs_", "uses_", "wants_", "shows_", "allows_", "keeps_", "any_", "did_")
UNIT_SUFFIX = re.compile(r"(_ms|_ns|_us|_seconds|_minutes|_hours|_bytes|_mb|_kb|_percent|_px|_count|_index|_length|_width|_height|_id|_size)$")
TIME_WORDS = re.compile(r"^(?:.*_)?(delay|interval|timeout|duration|elapsed|age|period|now|until|since|deadline|expiry|ttl|throttle|cooldown|retention|volume)$")
# §3: a doc line giving a parameter's or member's contract, `name`: ... or `Window` methods: ...
DOC_ITEM = re.compile(r"^///\s*`[^`]+`[^:`]{0,20}:\s")
# §3: where a one-sentence comment has started doing a paragraph's work.
MAX_COMMENT_LENGTH = 150
# §3: American spellings of words this codebase's comments use. Capitalised ones are left alone past a comment's first
# word, since they name something: a setting (Blank Color) or a type (Center). So are parts of an identifier or a path.
AMERICAN_WORD = re.compile(r"(?<![\w.])(?:(?:color|gray|center|neighbor|favorite)(?:s|ed|ing|ful|less|ish|hood)?|behaviors?|(?:label|cancel|travel|model)(?:ed|ing))(?!\w|\.\w)")
# §3: British spellings in a name, except one from win32.zig, which keeps Windows' own (ERROR_CANCELLED).
BRITISH_NAME = re.compile(r"(?<!\bwin32\.)\b\w*?(?:colour|grey|centre|centring|neighbour|favourite|behaviour|labelled|labelling|cancelled|cancelling|travelled|modelled)\w*", re.I)
# §6: std's enum containers under the longer of their two names.
LONG_ENUM_CONTAINER = re.compile(r"\bstd\.enums\.(Enum(?:Array|Map|Set))\b")
# §6: deprecated std methods and builtin declarations, which std_deprecations can't find by path, and what replaces each.
DEPRECATED_STD = {
    r"\.getLastOrNull\(\)": ".last()",
    r"builtin\.(?:os|cpu|abi|object_format)\b": "builtin.target's field of the same name",
}
# §6: what an `@as` wraps that has no type without it.
NEEDS_RESULT_TYPE = ("@intCast", "@floatFromInt", "@intFromFloat", "@truncate", "@floatCast", "@enumFromInt", "@fromBackingInt",
                     "@bitCast", "@ptrCast", "@ptrFromInt", "@splat", "@alignCast", "@errorCast", ".{", "undefined", "@as(")
# §7: the modules that start threads for the rest, and what starting one directly looks like.
THREAD_STARTERS = {"util/background.zig", "util/detached.zig", "util/threads.zig"}
# Config.is_simple_mode's setter and its methods, and the tray, whose menu is laid out for Simple Mode rather than one feature.
SIMPLE_MODE_READERS = {"config.zig", "config/store.zig", "tray/menu.zig"}
THREAD_SPAWN = re.compile(r"\b(?:detached|threads|std\.Thread)\.spawn\(")
# §4: a failed Windows call's error returned as it is, right after the call, its last line or its HRESULT's test; win32.zig never logs.
DROPPED_OS_CODE = re.compile(r"(?:win32\.[A-Z]\w+\(.*|^\s*|< 0)\) (?:orelse )?return error\.\w+Failed\b|< 0\) return error\.")
OS_ERROR_EXEMPT = {"platform/windows/win32.zig"}
# §4: GDI calls that set no error code.
CODELESS_CALLS = re.compile(r"win32\.(?:GetDC|CreateCompatibleDC|SelectObject|CreateSolidBrush|GetFontData)\(")
# §4: an errno, or a local holding one, which std names when it's logged with {}.
ERRNO_CALL = re.compile(r"\bstd\.c\.errno\(")
ERRNO_LOCAL = re.compile(r"\bconst (\w+) = std\.c\.errno\(")
# §4: the roots, which route std.log into the log file.
ROOT_FILES = {"main_windows.zig", "main_linux.zig"}
MAX_TAG_LIST_LENGTH = 120
# §6: read from the installed std by main; see std_deprecations.
STD_DEPRECATIONS = {}
# §6: read from src/ by main; see constructors.
CONSTRUCTORS = {}
# §6: which arguments, by position, these calls take as anytype, where a decl literal has no type to take.
ANYTYPE_ARGUMENTS = {"expectEqual": {0, 1}, "expectEqualDeep": {0, 1}, "expectError": {1}, "eql": {0}}
# §6: what can stand before a `(` that isn't a call's.
KEYWORDS = {"if", "while", "for", "switch", "return", "try", "catch", "orelse", "and", "or", "fn"}
# A tag list's parts are a few words each; a longer one is a clause.
MAX_TAG_WORDS = 4
# §6: field calls that don't change the field, so a method making only these reads self.
READ_ONLY_CALLS = {"get", "contains", "count", "items", "slice", "len", "hash", "eql", "dupe", "dupeZ", "dupeSentinel", "alloc", "create", "free", "destroy", "print", "allocPrint", "keyIterator", "valueIterator"}
# §6: anytype parameters whose shape their name already says.
SELF_EXPLAINING_ANYTYPE = {"args", "writer", "value", "self", "json_writer", "jw", "source", "options"}
# §9: a setting read inside a condition; a profile or the global settings lent with `&` isn't one.
SETTING_READ = re.compile(r"(?<![&\w.])(?:self\.)?(?:store\.(?:live|saved)|global_settings|settings)\.\w")


class Source:
    """One file under check: its lines, what the checks share about them, and what they found."""

    def __init__(self, path, text, allowed, used):
        self.path = path
        self.text = text
        self.lines = text.split("\n")
        self.codes = [code_only(line) for line in self.lines]
        self.functions = function_spans(self.lines)
        self.first_test = next((i for i, line in enumerate(self.lines) if line.startswith("test \"")), len(self.lines))
        self.has_tests = self.first_test < len(self.lines)
        self.imports = set(re.findall(r"^(?:pub\s+)?const\s+(\w+)\s*=\s*@import\(", text, re.M))
        self.findings = []
        self._allowed = allowed
        self._used = used

    def add(self, i, rule, message, is_advisory=False):
        line_text = self.lines[i] if i < len(self.lines) else ""
        for allowed_rule, allowed_path, text in self._allowed:
            if allowed_rule == rule and allowed_path in (self.path, "*") and text in line_text:
                self._used.add(f"{allowed_rule} {allowed_path} {text}")
                return
        self.findings.append((i + 1, Finding(f"src/{self.path}:{i + 1}", rule, message, is_advisory)))


def function_spans(lines):
    """(name, first line index, last line index, signature text) for every fn with a body."""
    spans = []
    i = 0
    while i < len(lines):
        m = re.match(r"^\s*(?:pub\s+)?(?:inline\s+)?fn\s+(\w+)\(", lines[i])
        if not m:
            i += 1
            continue
        signature = lines[i]
        j = i
        while "{" not in code_only(lines[j]) and not code_only(lines[j]).rstrip().endswith(";") and j + 1 < len(lines):
            j += 1
            signature += lines[j]
        if code_only(lines[j]).rstrip().endswith(";"):
            i = j + 1
            continue
        depth = 0
        k = j
        while k < len(lines):
            code = code_only(lines[k])
            depth += code.count("{") - code.count("}")
            if depth <= 0 and ("{" in code_only(signature) or k > j):
                break
            k += 1
        spans.append((m.group(1), i, k, signature))
        i += 1
    return spans


def block_spans(lines, start_pattern):
    """(first line index, last line index) of every block whose first line matches start_pattern."""
    spans = []
    for i, line in enumerate(lines):
        if not re.match(start_pattern, line):
            continue
        depth = 0
        for j in range(i, len(lines)):
            code = code_only(lines[j])
            depth += code.count("{") - code.count("}")
            if depth <= 0 and "{" in "".join(code_only(l) for l in lines[i:j + 1]):
                spans.append((i, j))
                break
    return spans


def statement_text(codes, start):
    """The statement starting on line `start`, up to the `;` that closes it outside any brackets."""
    depth = 0
    parts = []
    for code in codes[start:start + 40]:
        parts.append(code)
        for char in code:
            if char in "([{":
                depth += 1
            elif char in ")]}":
                depth -= 1
        if depth <= 0 and code.rstrip().endswith(";"):
            break
    return "\n".join(parts)


def reads_as_statement(name):
    """Whether a boolean's name says what's true, as §2 asks."""
    bare = name[2:] if name.startswith("g_") else name
    words = bare.split("_")
    return (
        bare.startswith(BOOL_PREFIXES + ("are_", "had_"))
        or words[0].endswith(("s", "ed"))
        or words[-1].endswith("ed")
        or any(w in ("is", "has", "are", "was", "needs", "uses") for w in words[1:])
    )


def repeats_namespace(name, file_path):
    """Whether a type's name starts with its file's (history_panel.zig's HistoryPanelWindow), or one in config/ ends in Config."""
    stem = "".join(word.capitalize() for word in file_path.rsplit("/", 1)[-1].removesuffix(".zig").split("_"))
    if name != stem and name.startswith(stem) and name[len(stem)].isupper():
        return True
    return file_path.startswith("config/") and re.search(r"Configs?$", name) is not None and name != "Config"


def import_category(file_path, import_path):
    if not import_path.endswith(".zig"):
        return 0
    if import_path.split("/")[-1] == "log.zig":
        return 3
    target = os.path.normpath(os.path.join(os.path.dirname(file_path), import_path)).replace(os.sep, "/")
    if target.startswith("platform/"):
        return 1
    return 2


def top_level_kind(line, import_names):
    """The §1 ordering class of a column-0 declaration, or None when the line starts no declaration."""
    if line.startswith("test "):
        return "test"
    m = re.match(r"^(pub\s+)?(inline\s+)?fn\s", line)
    if m:
        return "pub_fn" if m.group(1) else "fn"
    if re.match(r"^(pub\s+)?extern\b", line):
        return "constant"
    if re.match(r"^(pub\s+)?var\s", line):
        return "global"
    m = re.match(r"^(pub\s+)?const\s+(\w+)(?:\s*:\s*[^=]+)?\s*=\s*(.*)$", line)
    if not m:
        return None
    name, value = m.group(2), m.group(3)
    if "@import(" in value:
        return "import"
    if name == "testing":
        return "test_alias"
    if name == "slog":
        return "alias"
    # A type read off an import's own by reflection (@typeInfo(@FieldType(ui.Style, "grid")).optional.child) is an alias too.
    reflected = re.match(r"^(?:@(?:typeInfo|FieldType)\()+(\w+)\b", value)
    if reflected and reflected.group(1) in import_names and name[0].isupper() and not name.isupper():
        return "import_type"
    source = re.match(r"^(\w+)\.", value)
    if source and source.group(1) in import_names and not re.search(r"\b(struct|enum|union)\s*\{", value):
        # A plain path is a re-export or alias; a call or expression builds a type or a constant.
        if re.match(r"^[\w.]+;$", value):
            return "import_type" if name.isupper() else "alias"
        return "import_type" if name[0].isupper() and not name.isupper() else "constant"
    # `*opaque {}` is a handle type, however it's capitalized (HWAVEOUT).
    if re.match(r"^(packed\s+|extern\s+|\*)?(struct|enum|union|opaque)\b", value) or (name[0].isupper() and not name.isupper()):
        return "type"
    return "constant"


def check_layout(s):
    """§1: the header, imports, slog, and the order of what follows them."""
    lines, codes = s.lines, s.codes
    if not lines or not lines[0].startswith("//!"):
        s.add(0, "header", "file must start with a one-line //! header")
    elif len(lines) > 1 and lines[1].startswith("//!"):
        s.add(1, "header", "the //! header must be one line")
    elif len(lines) > 1 and lines[1].strip() == "":
        s.add(1, "header", "no blank line between the //! header and the imports")

    last_category = -1
    in_import_block = True
    for i, code in enumerate(codes):
        if re.match(r"^\s*(?:pub\s+)?const\s+\w+\s*=\s*@import\(\"[^\"]*\"\)\.\w+", lines[i]):
            s.add(i, "import-type", "import the module, then alias the type on its own line")
        m = re.match(r"^(?:pub\s+)?const\s+\w+\s*=\s*@import\(\"([^\"]+)\"\);", lines[i])
        if m and in_import_block and s.path != "log.zig":
            category = import_category(s.path, m.group(1))
            if category < last_category:
                s.add(i, "import-order", "imports go std, then platform/, then project modules, then log")
            last_category = max(last_category, category)
        elif i > 0 and code.strip() and not m:
            in_import_block = False

    for i, line in enumerate(lines):
        m = re.match(r"^const (\w+) = (?:@import\(|[a-z_]+(?:\.[a-z_]+)*\.[A-Z]\w*;)", line)
        if m and not any(re.search(r"\b" + m.group(1) + r"\b", code) for j, code in enumerate(codes) if j != i):
            s.add(i, "unused-import", f"'{m.group(1)}' is never used")

    uses_slog = any(re.search(r"\bslog\.(debug|info|warn|err)\(", c) for c in codes)
    top_slog = any(re.match(r"^const slog = log\.Scoped\(", l) for l in lines)
    for i, line in enumerate(lines):
        if re.match(r"^\s+const slog = ", line):
            s.add(i, "slog", "declare slog at file level, after the imports")
    if uses_slog and not top_slog and s.path != "log.zig":
        s.add(0, "slog", "the file logs but declares no file-level `const slog = log.Scoped(...)`")

    for i in range(s.first_test, len(lines)):
        if re.match(r"^pub (fn|const|var) ", lines[i]):
            s.add(i, "tests-last", "test blocks go at the bottom of the file")
            break
    for i in range(s.first_test, len(lines)):
        if re.match(r"^(const|var|fn)\s", lines[i]):
            s.add(i, "test-scaffold", "what the tests share goes above the first test, after const testing")

    # Imports, aliases, constants, types, globals, public functions, private functions, tests; header files group by API area (§8).
    if s.path in HEADER_FILES:
        return
    rank = {"import": 0, "alias": 1, "constant": 2, "type": 3, "global": 4, "pub_fn": 5, "fn": 6, "test": 7}
    seen_highest = None
    alias_sources = {"std", "builtin"} | s.imports
    type_names = set()
    for i, line in enumerate(lines):
        kind = top_level_kind(line, alias_sources)
        if kind is None:
            continue
        if kind == "type":
            type_names.add(re.match(r"^(?:pub\s+)?const\s+(\w+)", line).group(1))
        # From the tests' own alias down is the test section, which test-scaffold checks.
        if kind == "test_alias":
            break
        if kind in ("alias", "import_type"):
            alias_sources.add(re.match(r"^(?:pub\s+)?const\s+(\w+)", line).group(1))
        # A type built from an import (session.Ref(Config)) reads as an alias in the alias block, and as a type after it.
        if kind == "import_type":
            is_constant = re.match(r"^(?:pub\s+)?const\s+([A-Z0-9_]+)\b", line) is not None
            kind = "alias" if seen_highest in (None, "import", "alias") else ("constant" if is_constant else "type")
        # After a test, tests-last and test-scaffold have already said where it goes.
        if seen_highest is not None and seen_highest != "test" and rank[kind] < rank[seen_highest]:
            if kind == "constant" and seen_highest == "type":
                # A constant built from a type above it (`[_]Move{`, `[n]Replayed`) sits with that type.
                if not any(re.search(rf"\b{name}\b", statement_text(codes, i)) for name in type_names):
                    s.add(i, "decl-order", "constants go before types, unless this one is built from a type above it", True)
            else:
                s.add(i, "decl-order", f"a {kind.replace('_', ' ')} after a {seen_highest.replace('_', ' ')}: the order is imports, aliases, constants, types, globals, public functions, private functions, tests")
        if seen_highest is None or rank[kind] > rank[seen_highest]:
            seen_highest = kind


def check_method_order(s):
    """§1: a type's public methods come before its private ones; header files group by API area (§8)."""
    if s.path in HEADER_FILES:
        return
    # Each type open here: how far it's indented, and its first private method's name.
    open_types = []
    for i, code in enumerate(s.codes):
        if not code.strip():
            continue
        indent = len(code) - len(code.lstrip())
        while open_types and indent <= open_types[-1][0]:
            open_types.pop()
        m = re.match(r"^\s+(pub )?(?:inline |export )?fn (\w+)\(", code)
        if m and open_types and indent == open_types[-1][0] + 4:
            if not m.group(1):
                open_types[-1][1] = open_types[-1][1] or m.group(2)
            elif open_types[-1][1]:
                s.add(i, "method-order", f"public method '{m.group(2)}' after the private '{open_types[-1][1]}': a type's public methods come first (§1)")
        if TYPE_OPENING.search(code.rstrip()):
            open_types.append([indent, None])


def check_names(s):
    """§2: case, abbreviations, units, booleans, counts, and names that clash; §3: British names."""
    lines, codes, path = s.lines, s.codes, s.path
    is_schema_file = path.startswith(SCHEMA_FILES)

    for i, line in enumerate(lines):
        m = re.match(r"^(?:pub\s+)?const\s+(\w+)(?:\s*:\s*[^=]+)?\s*=\s*(-?\d|\")", line)
        if m and re.search(r"[a-z]", m.group(1)) and path not in HEADER_FILES:
            s.add(i, "constant-case", f"module-level constant '{m.group(1)}' should be SCREAMING_SNAKE")
        m = re.match(r"^\s+(?:pub\s+)?const\s+([A-Z][A-Z0-9_]+)\b(?!\s*=\s*(?:packed\s+|extern\s+)?(?:struct|enum|union|opaque)\b)", line)
        if m and not is_schema_file:
            s.add(i, "constant-case", f"constant '{m.group(1)}' is inside a type or function, so it's snake_case")
        m = re.match(r"^(?:pub\s+)?var\s+(\w+)", line)
        if m and not m.group(1).startswith("g_"):
            s.add(i, "global-prefix", f"mutable global '{m.group(1)}' needs the g_ prefix")
        m = re.match(r"^(?:pub )?const ([A-Z]\w*) = (?:extern |packed )?(?:struct|enum|union)\b", line)
        if m and repeats_namespace(m.group(1), path):
            s.add(i, "namespace-repeat", f"'{m.group(1)}' repeats its namespace, which callers already write: drop it from the name (§2)")

    declared = set()
    for i, code in enumerate(codes):
        names = re.findall(r"\b(?:const|var)\s+(\w+)", code)
        names += re.findall(r"[(,]\s*(?:comptime\s+|noalias\s+)?(\w+)\s*:", code)
        for capture in re.findall(r"\|([^|]+)\|", code):
            names += [n.strip().lstrip("*") for n in capture.split(",")]
        field = re.match(r"^\s+(\w+)\s*:\s*[^=]", code)
        if field and not code.strip().startswith("."):
            names.append(field.group(1))
        for name in names:
            # SCREAMING_SNAKE constants are held to the same spelled-out words, read in lower case.
            if name and re.match(r"^[A-Z][A-Z0-9]*(?:_[A-Z0-9]+)+$", name):
                lowered = name.lower()
                if any(p in BANNED_PARTS for p in lowered.split("_")) or lowered.endswith(BANNED_SUFFIXES):
                    s.add(i, "abbreviation", f"'{name}': spell the word out (§2)")
                continue
            if not name or not re.match(r"^[a-z_]\w*$", name):
                continue
            declared.add(name)
            parts = name.split("_")
            if name in BANNED_NAMES or any(p in BANNED_PARTS for p in parts) or name.endswith(BANNED_SUFFIXES):
                s.add(i, "abbreviation", f"'{name}': spell the word out (§2)")
            if name.lower() in WIN32_PARAM_MISSPELLINGS and name != WIN32_PARAM_MISSPELLINGS[name.lower()]:
                s.add(i, "win32-param", f"'{name}' keeps its Win32 spelling, {WIN32_PARAM_MISSPELLINGS[name.lower()]}")
            if name in ("alloc", "gpa"):
                s.add(i, "allocator-name", f"'{name}': call it allocator, or arena if it's one")
        if re.search(r"fn \w+\(code:\s*c_int,\s*wParam", code):
            s.add(i, "win32-param", "a hook's first parameter is nCode")

    for i, code in enumerate(codes):
        m = re.search(r"\bfn ([a-z]{1,2})\(", code)
        if m:
            s.add(i, "short-fn-name", f"function '{m.group(1)}': spell the word out (§2)")
        m = re.search(r"\bfn (\w+Len)\(", code)
        if m and "extern" not in code:
            s.add(i, "abbreviation", f"function '{m.group(1)}': spell the word out, Length (§2)")
        m = re.search(r"\bfn (get[A-Z]\w*)\(", code)
        if m and "extern" not in code:
            s.add(i, "get-prefix", f"function '{m.group(1)}': name it for what it returns, without get (§2)")

    # Once per name: a rename fixes every use.
    british_names = set()
    for i, code in enumerate([] if is_schema_file else codes):
        for name in BRITISH_NAME.findall(code):
            if name not in british_names:
                british_names.add(name)
                s.add(i, "british-name", f"'{name}': names in code are spelled the American way (§3)")

    # _mod only when the bare stem would clash.
    for i, line in enumerate(lines):
        m = re.match(r"^const (\w+)_mod = @import\(\"(?:[^\"]*/)?(\w+)\.zig\"\);", line)
        if m and m.group(1) == m.group(2) and m.group(1) not in declared and not re.search(r"\bfn " + m.group(1) + r"\b", s.text):
            s.add(i, "mod-alias", f"'{m.group(1)}_mod': nothing named '{m.group(1)}' clashes, so drop _mod")

    # An alias may add a folder or _mod to the stem, but keeps the stem, so a reader can find the file; vk is STYLE.md's one exception.
    for i, line in enumerate(lines):
        m = re.match(r"^(?:pub )?const (\w+) = @import\(\"(?:[^\"]*/)?(\w+)\.zig\"\);", line)
        if m and m.group(2) not in m.group(1) and (m.group(1), m.group(2)) != ("vk", "virtual_keys"):
            s.add(i, "import-alias", f"'{m.group(1)}': name the import for its file, {m.group(2)}, or {m.group(2)}_mod where that clashes")

    # An import named like a field compiles but reads as the field, so the import takes _mod.
    imported = set(re.findall(r"^const (\w+) = @import\(\"[^\"]+\.zig\"\);", s.text, re.M))
    for i, code in enumerate(codes):
        m = re.match(r"^\s+(\w+)\s*:\s*[^=:]", code)
        if m and m.group(1) in imported and not code.strip().startswith("."):
            s.add(i, "import-clash", f"field '{m.group(1)}' clashes with the import, so name the import {m.group(1)}_mod")

    # A block label named like an import reads as the module inside the block it labels.
    import_aliases = {m.group(1) for line in lines for m in [re.match(r"^const (\w+) = @import\(", line)] if m}
    for i, code in enumerate(codes):
        for m in re.finditer(r"(?<![.\w])(\w+):\s*(?:\{|while\b|for\b|switch\b|inline\b)|\b(?:break|continue) :(\w+)", code):
            label = m.group(1) or m.group(2)
            if label in import_aliases:
                s.add(i, "label-clash", f"label '{label}' shares its name with an import: name it for what the block does")

    # A single-letter capture is fine within a line or two; x and y are positions, whatever the length.
    for i, line in enumerate(lines):
        m = re.search(r"\|([^|]+)\|(?: \w+:)? \{\s*$", codes[i])
        for name in (n.strip().lstrip("*") for n in (m.group(1).split(",") if m else ())):
            if len(name) != 1 or name.isupper() or name in SINGLE_LETTER_CAPTURES:
                continue
            indent = len(line) - len(line.lstrip())
            end = next((j for j in range(i + 1, len(lines)) if lines[j].strip() and len(lines[j]) - len(lines[j].lstrip()) <= indent), len(lines))
            if any(re.search(r"\b" + name + r"\b", codes[j]) for j in range(i + 3, end)):
                s.add(i, "capture-letter", f"capture '{name}' is used past the next two lines: spell it out (§2)")

    # A comparator's pair is first and second; a and b stay colour channels, beside a g.
    for i, code in enumerate(codes):
        if "extern" in code or re.search(r"\bfn \w+\(", code) is None:
            continue
        params = re.findall(r"[(,]\s*(\w+)\s*:", code)
        if ("a" in params or "b" in params) and "g" not in params:
            s.add(i, "comparator-pair", "a comparator's pair is first and second, not a and b")
    for i, code in enumerate(codes):
        m = re.match(r"^\s+(?:const|var)\s+([ab])\s*[:=]", code)
        if m and not any(re.search(r"\b(?:const|var)\s+g\s*[:=]", c) for c in codes[max(0, i - 3):i + 4]):
            s.add(i, "comparator-pair", f"'{m.group(1)}': a comparator's pair is first and second, not a and b")

    for name, start, end, signature in s.functions:
        body = codes[start:end + 1]
        declared_here = {}
        for i in range(start, end + 1):
            m = re.match(r"^\s+var (\w+)\s*:\s*(?:usize|u\d+|i\d+|c_int)\s*=\s*0;", codes[i])
            if m and not re.search(r"(count|index|total|sum|depth|offset|position|length|width|height|size)$", m.group(1)) and m.group(1) not in ("i", "j", "k", "x", "y"):
                uses = [c for c in body if re.search(r"\b" + m.group(1) + r"\s*(\+=|-=|=)(?!=)", c)]
                # A cursor into something goes up by one too, but it's an index.
                is_cursor = any(re.search(r"\[[^\]]*\b" + m.group(1) + r"\b[^\]]*\]", c) for c in body)
                if uses and not is_cursor and all(re.search(r"\b" + m.group(1) + r"\s*\+= 1\b", c) for c in uses):
                    s.add(i, "count-name", f"'{m.group(1)}' counts something, so it's {m.group(1)}_count", True)
            m = re.match(r"^\s+(?:const|var)\s+(\w+)\s*=", codes[i])
            if m:
                declared_here.setdefault(m.group(1), i)
        # A local with no bool annotation, told apart only by its use as a condition.
        conditions = set()
        for code in body:
            conditions.update(re.findall(r"\bif \(!?(\w+)\)(?!\s*\|)", code))
        for local in conditions & set(declared_here):
            if not reads_as_statement(local):
                s.add(declared_here[local], "bool-name", f"'{local}': name a boolean as a statement (is_, has_, should_, a past tense or a third-person verb)", True)

    for i, code in enumerate(codes):
        if "extern" in code:
            continue
        for m in re.finditer(r"\b(?:const|var)\s+(\w+)\s*:\s*([iuf]\d+|usize|isize|c_int)\b|[(,]\s*(\w+)\s*:\s*([iuf]\d+|usize|isize|c_int)\s*[,)]", code):
            name = m.group(1) or m.group(3)
            if name and TIME_WORDS.search(name) and not UNIT_SUFFIX.search(name):
                s.add(i, "unit", f"'{name}': include its unit in the name", True)
        for m in re.finditer(r"\b(?:const|var)\s+(\w+)\s*:\s*bool\b|[(,]\s*(\w+)\s*:\s*bool\s*[,)]|^\s+(\w+)\s*:\s*bool\s*[,=]", code):
            name = m.group(1) or m.group(2) or m.group(3)
            if not name or name == "_" or not name.islower() and "_" not in name and any(c.isupper() for c in name):
                continue
            # Config fields are the profile JSON's names, which keep their spelling.
            if m.group(3) and path.startswith("config/"):
                continue
            if not reads_as_statement(name.lower()):
                s.add(i, "bool-name", f"'{name}': name a boolean as a statement (is_, has_, should_, a past tense or a third-person verb)", True)

    for i, code in enumerate(codes):
        if re.search(r"\bextern\b", code):
            continue
        m = re.search(r"\bfn ([a-z]\w*)\([^)]*\)\s*\??type\s*\{", code)
        if m:
            s.add(i, "type-fn-case", f"'{m.group(1)}' returns a type, so it's TitleCase")
        m = re.search(r"\bfn (\w+)\(", code)
        if m and not re.search(r"\)\s*\??type\s*\{", code):
            name = m.group(1)
            if "_" in name.strip("_"):
                s.add(i, "fn-case", f"function '{name}' is camelCase")
            elif name[0].isupper():
                s.add(i, "fn-case", f"function '{name}' is camelCase; TitleCase is for types and functions returning one")
        m = re.match(r"^\s+(?:const|var)\s+([a-z][a-z0-9]*[A-Z]\w*)\b", code)
        if m and not is_schema_file and m.group(1) not in WIN32_PARAM_NAMES:
            s.add(i, "local-case", f"'{m.group(1)}' is snake_case")
        m = re.match(r"^\s*(?:pub\s+)?const\s+([a-z]\w*)\s*=\s*(?:packed\s+|extern\s+)?(struct|enum|union|opaque)\b", code)
        if m and path != "dialog/knots/style.zig" and not is_schema_file:
            s.add(i, "type-case", f"type '{m.group(1)}' is TitleCase")
        for name in re.findall(r"\berror\.([a-z]\w*)", code):
            s.add(i, "error-case", f"error.{name} is TitleCase")
        m = re.match(r"^\s+([a-z][a-z0-9]*[A-Z]\w*)\s*:\s*[^=]", code)
        if m and not is_schema_file and m.group(1) not in WIN32_PARAM_NAMES and not code.strip().startswith("."):
            s.add(i, "field-case", f"field '{m.group(1)}' is snake_case, unless it mirrors the profile JSON or a Win32 struct")
        if re.search(r"\bfn \w+\(", code) and not is_schema_file:
            for name in re.findall(r"[(,]\s*(?:comptime\s+)?([a-z][a-z0-9]*[A-Z]\w*)\s*:", code):
                if name not in WIN32_PARAM_NAMES:
                    s.add(i, "param-case", f"parameter '{name}' is snake_case")
        if re.search(r"\b(?:const|var)\s+[a-z]\s*[:=]", code) or re.search(r"\bfn \w+\(.*[(,]\s*[a-z]\s*:", code):
            for name in re.findall(r"\b(?:const|var)\s+([a-z])\s*[:=]", code) + re.findall(r"[(,]\s*([a-z])\s*:", code if "fn " in code else ""):
                if name not in SINGLE_LETTERS_ALLOWED:
                    s.add(i, "single-letter", f"'{name}': single letters are for loop captures, colour channels, formula terms and short if-captures", True)

    if not is_schema_file:
        for i, code in enumerate(codes):
            m = re.search(r"=\s*enum\b[^{]*\{(.*)$", code)
            if not m:
                continue
            if "}" in m.group(1):
                members = [(i, m.group(1).split("}")[0])]
            else:
                members, depth, j = [], 1, i + 1
                while j < len(codes) and depth > 0:
                    if depth == 1:
                        members.append((j, codes[j]))
                    depth += codes[j].count("{") - codes[j].count("}")
                    j += 1
            if any("saves_tags_verbatim" in text for _, text in members):
                continue
            for j, text in members:
                for tag in re.findall(r"(?:^\s*|[{,]\s*)([A-Z]\w*)\s*(?:=\s*[^,}]+)?(?=\s*,|\s*$)", text):
                    s.add(j, "tag-case", f"enum tag '{tag}' is snake_case, unless the enum declares saves_tags_verbatim")

    for i, line in enumerate(lines):
        m = re.match(r"^const (\w+) = @import\(\"[^\"]*virtual_keys\.zig\"\);", line)
        if m and m.group(1) != "vk":
            s.add(i, "vk-alias", "platform/virtual_keys.zig is imported as vk")
        m = re.match(r"^const slog = log\.Scoped\(\"(\w+)\"\);", line)
        if m:
            stem = path.split("/")[-1][:-4]
            scope = m.group(1)
            folders = path.split("/")[:-1]
            if scope != stem and stem not in scope and not any(f in scope or scope in f for f in folders):
                s.add(i, "log-scope", f"scope '{scope}': use the file stem, prefixed by its folder when ambiguous, or the feature's shared scope", True)

    # A fraction or a format string written out twice has to be kept in step by hand; log and status messages may repeat.
    floats = {}
    for i, code in enumerate(codes[:s.first_test]):
        for literal in re.findall(r"(?<![\w.])(\d+\.\d+)(?![\w.])", code):
            if float(literal) < 1 and literal not in ("0.5", "0.0"):
                floats.setdefault(literal, []).append(i)
    for literal, at in floats.items():
        if len(at) > 1:
            s.add(at[1], "repeated-number", f"{literal} also on line {at[0] + 1}: give it a named constant", True)
    formats = {}
    for i, line in enumerate(lines[:s.first_test]):
        if line.strip().startswith("//") or re.search(r"\b(slog\.\w+|status\.show|std\.debug\.print)\(", line):
            continue
        for literal in re.findall(r'"((?:\\.|[^"\\])*)"', line):
            if re.search(r"\{[^}]*\}", literal) and len(literal) >= 8 and re.search(r"[A-Za-z]{3}", re.sub(r"\\u\{\w+\}", "", literal)):
                formats.setdefault(literal, []).append(i)
    for literal, at in formats.items():
        if len(at) > 1:
            s.add(at[1], "repeated-format", f"\"{literal}\" also on line {at[0] + 1}: give it a named constant", True)


def comment_of(line):
    """The line's comment without its slashes, or None; `//` inside a string doesn't start one."""
    if line.lstrip().startswith("\\\\"):
        return None
    blanked = re.sub(r"'(?:\\.|[^'\\])'", lambda found: " " * len(found.group()), line)
    blanked = re.sub(r'"(?:\\.|[^"\\])*"', lambda found: " " * len(found.group()), blanked)
    start = blanked.find("//")
    return None if start < 0 else line[start:].lstrip("/!").strip()


def american_word(prose):
    """The first American spelling in a comment or test name, outside `code` and "quotes", or None."""
    prose = re.sub(r"`[^`]*`|\"[^\"]*\"", "", prose)
    found = AMERICAN_WORD.search(prose[:1].lower() + prose[1:])
    return found.group() if found else None


def check_comments(s):
    """§3: TODOs, section headers, American spelling, and comments doing more than one short sentence's work."""
    for i, line in enumerate(s.lines):
        stripped = line.strip()
        test_name = re.match(r'test "(.*)" \{', line)
        american = american_word(test_name.group(1) if test_name else comment_of(line) or "")
        if american:
            s.add(i, "spelling", f"'{american}': comments and test names are spelled the British way")
        if re.search(r"\b(TODO|FIXME|XXX)\b", line):
            s.add(i, "todo", "no TODO/FIXME in committed code")
        if re.match(r"//\s*(=|-|\*){3,}", stripped):
            s.add(i, "section-header", "no section-header comments")
        if stripped.startswith("///") and i > 0 and s.lines[i - 1].strip().startswith("///") and not DOC_ITEM.match(stripped):
            s.add(i, "doc-length", "a doc comment is one short sentence, on one line, or one `name`: line per parameter or member")
        if re.match(r"///\s*(Initializes|Initialises|Deinitializes|Creates a new)\b", stripped):
            s.add(i, "doc-restates", "a doc comment states a contract the signature can't, not what the function does", True)

        if stripped.startswith("///"):
            comment = stripped[3:]
        elif stripped.startswith("//") and not stripped.startswith("//!"):
            comment = stripped[2:]
        else:
            continue
        # Abbreviations aren't sentence breaks, and a comment quoting game text is data.
        comment = re.sub(r"\b(e\.g|i\.e|etc|vs)\.", "", comment)
        if comment.strip().startswith('"'):
            continue
        # STYLE.md's own contract tags may follow a description: "Owned; freed in deinit", "Borrows from X", "Caller holds mutex".
        comment = re.sub(r"\.\s+(Owned|Borrows|Caller|Logs every|Main thread|Worker thread|Copied into)\b.*$", ".", comment)
        if re.search(r"[A-Za-z)`'\"]\.\s+[A-Z`]", comment):
            s.add(i, "comment-sentences", "a comment is one short sentence", True)
        if len(comment.strip()) > MAX_COMMENT_LENGTH:
            s.add(i, "comment-length", f"over {MAX_COMMENT_LENGTH} characters: say less, or shrink what it documents", True)
        # Short tag lists like "Owned; freed in deinit; static." are contracts, not chained thoughts.
        if comment.count(";") >= 2:
            is_tag_list = len(comment.strip()) <= MAX_TAG_LIST_LENGTH and all(len(part.split()) <= MAX_TAG_WORDS for part in comment.split(";"))
            if not is_tag_list:
                s.add(i, "comment-clauses", "three clauses in one comment: shrink the signature or move facts onto fields", True)


def check_errors(s):
    """§4: giving up without logging, log message shape, and unchecked resource creation."""
    lines, codes = s.lines, s.codes
    for i, code in enumerate(codes):
        if "std.debug.print" in code and s.path != "log.zig":
            s.add(i, "debug-print", "log with slog; std.debug.print belongs in log.zig")
        if "@panic(" in code:
            s.add(i, "panic", "no @panic")
        if re.search(r"\borelse unreachable\b", code):
            s.add(i, "orelse-unreachable", "no orelse unreachable on a value from the OS, a file or a user")
        if re.search(r"\bcatch\s*\{\s*\}", code) or re.search(r"\bcatch\s+return\s*;", code):
            s.add(i, "bare-catch", "log before giving up, unless this is a teardown, logger or high-frequency formatting path")
        fallback = re.search(r"\bcatch\s+(null|false|true|-?\d+|\"\"|\.\w+|\w+)\s*[;,)]", code)
        is_fallback = fallback and fallback.group(1) not in ("return", "continue", "break", "unreachable")
        # `catch return error.X` hands the failure on under another name, so it isn't dropped.
        drops_error = re.search(r"\bcatch\s+(?:return\s+(?!error\.)[^\s;]|continue\b|break\b)|\belse\s*\|_\|\s*\{\s*\}", code)
        if is_fallback or drops_error:
            s.add(i, "catch-fallback", "a fallback after a failure is logged: catch |err| blk: { ... break :blk fallback; }", True)
        if re.search(r"_\s*=\s*win32\.(CreateWindowEx\w*|SetTimer|SetWindowsHookEx\w*|RegisterHotKey|CreateEvent\w*|CreateMutex\w*|CreateFile\w*|SetWinEventHook|setWinEventHook\w*)\(", code):
            s.add(i, "unchecked-create", "check and log a first-time resource creation")
        if s.path not in OS_ERROR_EXEMPT and "win32" in s.imports and DROPPED_OS_CODE.search(code) and not CODELESS_CALLS.search(code):
            s.add(i, "dropped-os-code", "a returned error can't carry the OS's code: return it through os_error.last, withCode or check")
        if "slog." in code and re.search(r'\{\}", \.\{', s.lines[i]):
            errno_names = [found[1] for earlier in codes[max(0, i - 3):i] if (found := ERRNO_LOCAL.search(earlier))]
            if ERRNO_CALL.search(code) or any(re.search(rf"\b{name} \}}\)|\{{{name}\}}", code) for name in errno_names):
                s.add(i, "errno-name", "print an errno as its number: error {d}")
        # A session Ref's append logs a failure and returns null, so the list may still be empty after it.
        if re.search(r"\b\w+\.append(?:String)?\(\"\"", code):
            for j in range(i + 1, min(i + 4, len(codes))):
                if re.search(r"\.items\.len - 1\b", codes[j]):
                    s.add(j, "append-last", "append can fail and leave the list empty: use the item it returns")
                    break

    if s.path in ROOT_FILES and not re.search(r"^pub const std_options\b.*\.logFn = log\.stdLogFn", s.text, re.M):
        s.add(0, "std-options", "a root sets std_options.logFn = log.stdLogFn, so std.log lines reach the log file (§4)")

    for i, line in enumerate(lines):
        m = re.search(r"slog\.err\(\"([^\"]*)", line)
        if m and not m.group(1).startswith("Failed to"):
            s.add(i, "message", "an err message starts 'Failed to <verb>'", True)
        if re.search(r"\b(?:slog\.\w+|log\.writeCrashLine)\(\"", line):
            if re.search(r"\berror \{\}|GetLastError=", line):
                s.add(i, "message-error-code", "an OS error code prints in decimal: 'error {d}'")
            if re.search(r"\b(?:HRESULT|status) 0x\{X", line):
                s.add(i, "message-error-code", "an HRESULT or status prints in lowercase hex: 'HRESULT 0x{x}'")
        m = re.search(r"\bslog\.(debug|info|warn|err)\(\"((?:\\.|[^\"\\])*)\"", line)
        if not m:
            continue
        level, message = m.group(1), m.group(2)
        if message.endswith("."):
            s.add(i, "message-period", "log messages have no trailing period")
        if re.match(r"^[a-z]", message):
            s.add(i, "message-case", "log messages are sentence case")
        args = re.search(r"\.\{\s*([^{}]*?)\s*\}\s*\)\s*;", line)
        if not args:
            continue
        parts = [p.strip() for p in args.group(1).split(",") if p.strip()]
        if "err" in parts and not parts[-1].endswith("err"):
            s.add(i, "message-error-last", "put the error last")
        if level in ("warn", "err"):
            placeholders = re.findall(r"'?\{[^{}]*\}'?", message)
            for placeholder, arg in zip(placeholders, parts):
                if placeholder == "{s}" and re.search(r"(name|path|dir|url|title|file)\b", arg, re.I) and not re.search(r"@\w+Name|\w\(", arg):
                    s.add(i, "message-quote", f"quote '{arg}' in a warn/err message: '{{s}}'", True)


def needs_left_type(type_name, is_ui_file):
    """§6's knots deviation covers the UI's own types, written bare (Rect) or through ui; any other module's type goes on the left."""
    return not is_ui_file or ("." in type_name and not type_name.startswith("ui."))


def check_idioms(s):
    """§5, §6 and §7: Self, receivers, unwrapping, bool parameters, unreachable, decl and struct literals, deprecated std, anytype and pointer globals."""
    lines, codes = s.lines, s.codes
    is_ui_file = '@import("ui")' in s.text
    type_fn_depth = []
    depth = 0
    for i, code in enumerate(codes):
        if re.search(r"\)\s*\??type\s*\{", code):
            type_fn_depth.append(depth)
        if re.search(r"\bconst Self = @This\(\);", code) and not type_fn_depth:
            s.add(i, "self-alias", "name the type instead of Self outside a type-returning function")
        depth += code.count("{") - code.count("}")
        while type_fn_depth and depth <= type_fn_depth[-1]:
            type_fn_depth.pop()
        if re.search(r"&\(\s*[\w.]+\s+orelse\b", code):
            s.add(i, "orelse-pointer", "unwrap with if (x) |*v| ... else, not &(x orelse ...)")
        split = re.search(r"\bvar (\w+) = std\.mem\.(?:split|tokenize)\w*\(", code)
        if split:
            # Only the iterator's first next(), before anything else has advanced it.
            for j in range(i, min(i + 4, len(codes))):
                later = codes[j] if j > i else code[split.end():]
                if re.search(r"\b" + split.group(1) + r"\.next\(\)\.\?", later):
                    s.add(j, "first-split", "a fresh split iterator's first part is .first(), which can't be null")
                    break
                if re.search(r"\b" + split.group(1) + r"\.next\(", later):
                    break
        if "HWND_TOP" in code and "HWND_TOPMOST" not in code:
            s.add(i, "hwnd-top", "HWND_TOP doesn't compile against HWND; use HWND_NOTOPMOST with SWP_NOZORDER")
        # `try` passes the result type through, and a generic's arguments are part of its name; `catch` and `orelse` don't, so they're left out below.
        m = re.search(r"^\s*(?:pub\s+)?(?:var|const) (\w+) = (?:try\s+)?((?:std\.)?(?:\w+\.)*[A-Z]\w*(?:\([^()]*\))?)\.(\w+)\b", code)
        m = m if m and is_constructor(m.group(2), m.group(3)) and is_whole_value(code, m.end(3)) else None
        if m and not re.search(r"\b(catch|orelse)\b", statement_text(codes, i)):
            optional = CONSTRUCTORS.get(constructed_type(m.group(2)), {}).get(m.group(3), "")
            s.add(i, "decl-literal", f"'{m.group(1)}': write `{m.group(1)}: {optional}{m.group(2)} = .{m.group(3)}...` (§6)")
        # A typed declaration, a field, a pointer's target or a variable already has its type.
        typed = None if m else re.search(r"(?:^\s*(?:pub\s+)?(?:var|const) \w+: [^=]+|^\s*[\w.\[\]]+(?:\.\*)?|[{,]\s*\.\w+) = (?:try\s+)?((?:\w+\.)*[A-Z]\w*(?:\([^()]*\))?)\.(\w+)\b", code)
        if typed and is_constructor(typed.group(1), typed.group(2)) and is_whole_value(code, typed.end(2)) and not re.search(r"\b(catch|orelse)\b", statement_text(codes, i)):
            s.add(i, "decl-literal", f"the left side gives the type: write `= .{typed.group(2)}...`, not {typed.group(1)}.{typed.group(2)} (§6)")
        for argument in re.finditer(r"[(,]\s*(?:try\s+)?((?:\w+\.)*[A-Z]\w*(?:\([^()]*\))?)\.(\w+)\(", code):
            if is_constructor(argument.group(1), argument.group(2)) and ends_argument(code, argument.end(2)) and is_typed_argument(code, argument.start()):
                s.add(i, "decl-literal", f"the parameter gives the type: write `.{argument.group(2)}(...)`, not {argument.group(1)}.{argument.group(2)} (§6)")
        if re.search(r"\bfn deinit\(self: (?:\*const |[A-Z])", code):
            s.add(i, "deinit-receiver", "deinit takes self: *T, as std's do, so it can end the value (§5)")
        if re.search(r"\bstd\.ArrayList\([^)]*\)\.init\(", code):
            s.add(i, "managed-list", "std.ArrayList is unmanaged: start from .empty and pass the allocator to each call")
        # config/ reads profiles field by field, so one bad setting doesn't drop the rest, and migrates them as trees.
        if re.search(r"\bparseFrom\w+\((?:std\.json\.)?Value\b", code) and not s.path.startswith("config/"):
            s.add(i, "json-value", "parse into a struct with .ignore_unknown_fields = true, not a std.json.Value walked by hand (§6)")
        managed_map = re.search(r"\bstd\.(AutoHashMap|StringHashMap|HashMap)\(", code)
        if managed_map:
            s.add(i, "managed-map", f"hash maps are unmanaged: use std.{managed_map.group(1)}Unmanaged, start from .empty and pass the allocator (§5)")
        if re.match(r"^\s*(?:pub\s+)?inline\s+fn\s", code):
            s.add(i, "inline-fn", "inline is for semantics: drop it unless the function doesn't compile without it (§6)")
        tuple = re.search(r"\binline for \(\.\{([^{}]*)\}\)", code)
        if tuple and all(re.fullmatch(r"\s*(true|false|-?[\d_.]+|0x[\dA-Fa-f_]+)\s*", part) for part in tuple.group(1).split(",")):
            s.add(i, "inline-tuple", "nothing here needs a comptime value: iterate an array, for ([_]T{ ... }) (§6)")
        if re.search(r"\bstd\.mem\.zeroes\(\[", code):
            s.add(i, "zeroes-array", "a zeroed array is @splat(0); std.mem.zeroes is for extern structs (§6)")
        if re.search(r"@fromBackingInt\((?:@intCast\()?[\w.]+\.\w+\)", code):
            s.add(i, "enum-in-int", "an enum kept in an integer field: store the enum, or make what holds it a tagged union (§6)")
        elif re.search(r"@fromBackingInt\(@intCast\((?!@backingInt\()", code):
            s.add(i, "enum-from-int", "an integer forced into an enum: keep the value an enum, or convert at a boundary with std.enums.fromInt (§6)")
        alias = re.match(r"^\s*(?:pub\s+)?const ([A-Z]\w*(?:Index|Id|ID))\s*=\s*([ui]\d+);", code)
        if alias:
            s.add(i, "index-alias", f"'{alias.group(1)}' is its own type, enum({alias.group(2)}) {{ _ }} with fromInt and toInt, so another integer can't pass for it (§6)")
        # A usize is a plain slice position; one narrowed to fit a stored list is an index worth a type.
        lookup = re.match(r"^\s*pub fn (\w+(?:At|Of))\(.*\) \?([ui](?:8|16|32)) \{", code)
        if lookup:
            s.add(i, "index-return", f"'{lookup.group(1)}' returns a place as a bare ?{lookup.group(2)}: give the index its own type, enum({lookup.group(2)}) {{ _ }} with fromInt and toInt (§6)")
        if re.search(r"\[@backingInt\(", code):
            s.add(i, "enum-index", "key the array by the enum with std.EnumArray, unless it's laid out by position (§6)")
        found = LONG_ENUM_CONTAINER.search(code)
        if found:
            s.add(i, "enum-container", f"std.{found.group(1)}, its shorter name (§6)")
        reported = False
        for pattern, replacement in DEPRECATED_STD.items():
            found = re.search(r"(?<![\w.])" + pattern, code)
            if found:
                s.add(i, "deprecated-std", f"'{found.group(0)}' is deprecated: use {replacement} (§6)")
                reported = True
        for chain in ([] if reported else re.findall(r"(?<![\w.])std(?:\.\w+)+", code)):
            parts = chain.split(".")
            name = next((".".join(parts[:n]) for n in range(len(parts), 1, -1) if ".".join(parts[:n]) in STD_DEPRECATIONS), None)
            if name:
                s.add(i, "deprecated-std", f"'{name}' is deprecated: {STD_DEPRECATIONS[name]} (§6)")
                break
        # knots UI files build their trees from `Rect{...}` literals by convention, but a type from another module still goes on the left there.
        literal = re.search(r"^\s*(?:var|const) (\w+) = ((?:[a-z_]\w*\.)*[A-Z]\w*)\{", code)
        if literal and needs_left_type(literal.group(2), is_ui_file):
            s.add(i, "struct-literal", f"'{literal.group(1)}': write `{literal.group(1)}: {literal.group(2)} = .{{...}}` (§6)")
        # A typed declaration passes its type through orelse and catch to the fallback, so the literal needs no name.
        fallback_literal = re.search(r"^\s*(?:var|const) (\w+) = .*\b(orelse|catch)\s+(?:\|\w+\|\s*)?((?:[a-z_]\w*\.)*[A-Z]\w*)\{", code)
        if fallback_literal and needs_left_type(fallback_literal.group(3), is_ui_file):
            s.add(i, "struct-literal", f"'{fallback_literal.group(1)}': write `{fallback_literal.group(1)}: {fallback_literal.group(3)} = ... {fallback_literal.group(2)} .{{...}}` (§6)")
        for field_literal in re.finditer(r"[{,]\s*\.(\w+)\s*=\s*((?:[a-z_]\w*\.)*[A-Z]\w*)\{", code):
            if needs_left_type(field_literal.group(2), is_ui_file):
                s.add(i, "struct-literal", f"'.{field_literal.group(1)}' already has its type: write `.{field_literal.group(1)} = .{{...}}`, not {field_literal.group(2)}{{...}} (§6)")

    for name, start, end, signature in s.functions:
        sig = code_only(signature)
        if "callconv" not in sig and "extern" not in sig:
            params = re.findall(r"(\w+)\s*:\s*(\??bool)\b", sig.split("{", 1)[0])
            if len(params) >= 2:
                s.add(start, "bool-params", f"{name} takes {len(params)} bool parameters; use an options struct or enum")
        for i in range(start, end + 1):
            freed = re.search(r"\bfor \((\w+)(?:\.items)?\) \|\*?\w+\| (?:\w+\.free|\w+\.deinit)\(", codes[i])
            if re.search(r"\bwhile \(\w+\.next\(\)\) \|\w+\| \w+\.free\(", codes[i]):
                freed = re.search(r"= (\w+)\.(?:key|value)Iterator\(\)", codes[i - 1])
            is_deferred = freed and (re.match(r"\s*(?:err)?defer\b", codes[i]) or any(re.match(r"\s*(?:err)?defer \{", code) for code in codes[max(start, i - 2):i]))
            # A test frees what the code it tests hands over, item by item where each is owned.
            if is_deferred and "testing.allocator" not in codes[i] and any(re.search(r"\b(?:var|const) " + freed.group(1) + r"\b", code) for code in codes[start:i]):
                s.add(i, "list-arena", f"'{freed.group(1)}' is built and thrown away here: give it an arena and free that, not each item (§5)")
        for i in range(start, end + 1):
            m = re.search(r"\breturn (?:try\s+)?((?:\w+\.)*([A-Z]\w*))\.(\w+)\b", codes[i])
            if m and is_constructor(m.group(1), m.group(3)) and is_whole_value(codes[i], m.end(3)) and re.search(r"\)\s*[!?]*(?:\w+\.)*" + m.group(2) + r"\s*\{", sig) and not re.search(r"\b(catch|orelse)\b", statement_text(codes, i)):
                s.add(i, "decl-literal", f"the return type gives the type: write `return .{m.group(3)}...`, not {m.group(1)}.{m.group(3)} (§6)")
        # unreachable states what rules the case out, on its function or the line above.
        has_doc = start > 0 and lines[start - 1].strip().startswith("///")
        for i in range(start, end + 1):
            is_formatting = re.search(r"\b(print|bufPrint|printSentinel|allocPrint)\w*\(", codes[i])
            if not re.search(r"(^|\s)unreachable;|=>\s*unreachable\b|\bcatch unreachable\b", codes[i]) or is_formatting:
                continue
            if not has_doc and not (i > 0 and lines[i - 1].strip().startswith("//")):
                s.add(i, "unreachable-doc", "say what rules this case out, in a /// on the function or a // above it", True)

    check_receivers(s)

    for i, line in enumerate(lines):
        if re.search(r"\bfn \w+\(", line) and "anytype" in line:
            names = [n for n in re.findall(r"(\w+):\s*anytype", line) if n not in SELF_EXPLAINING_ANYTYPE]
            doc = lines[i - 1] if i > 0 else ""
            if names and not doc.strip().startswith("///"):
                s.add(i, "anytype-doc", f"document the shape '{names[0]}: anytype' expects with a ///", True)
        if re.match(r"^(pub\s+)?var\s+g_\w+\s*:\s*\*[^=]*=\s*undefined", line) or re.match(r"^(pub\s+)?var\s+g_\w+\s*:\s*\?\*[\w.]+\s*=\s*undefined", line):
            s.add(i, "pointer-global", "a pointer global set at startup is ?*T = null")


def std_deprecations():
    """Each top-level std declaration whose doc comment says it's deprecated, as {"std.mem.copyForwards": doc}, read from
    the installed Zig's std; empty, with a note, when zig isn't on PATH."""
    try:
        env = subprocess.run(["zig", "env"], capture_output=True, text=True, check=True).stdout
    except (OSError, subprocess.CalledProcessError):
        print("note: zig isn't on PATH, so deprecated-std checks only its own list", file=sys.stderr)
        return {}
    std_dir = re.search(r'\.std_dir\s*=\s*"([^"]+)"', env).group(1).replace("\\\\", "\\")
    found = {}
    for directory, _, names in os.walk(std_dir):
        for file_name in names:
            if not file_name.endswith(".zig"):
                continue
            path = os.path.join(directory, file_name)
            relative = os.path.relpath(path, std_dir).replace(os.sep, "/")[:-4]
            prefix = "std" if relative == "std" else "std." + relative.replace("/", ".")
            with open(path, encoding="utf-8", errors="replace") as f:
                lines = f.read().split("\n")
            doc = []
            for line in lines:
                if line.startswith("///"):
                    doc.append(line[3:].strip())
                    continue
                m = re.match(r"pub\s+(?:inline\s+)?(?:const|fn|var)\s+(\w+)", line)
                text = " ".join(doc)
                if m and re.search(r"\bdeprecated\b", text, re.I):
                    found[f"{prefix}.{m.group(1)}"] = re.search(r"[^.]*deprecated.*", text, re.I).group(0).strip()
                doc = []
    return found


def constructors():
    """Each type declared in src/, as {"Config": {"init": "", "defaultsWithProfile": "", ...}}, with its functions that
    return the type itself, an error union of it or an optional ("?"), which a decl literal can call; generic types aren't read."""
    found = {}
    for directory, _, names in os.walk(SRC):
        for file_name in names:
            if not file_name.endswith(".zig"):
                continue
            # (type name, the brace depth of its body) for each type enclosing the line.
            enclosing = []
            depth = 0
            for line in read_text(os.path.join(directory, file_name)).split("\n"):
                code = code_only(line)
                fn = re.match(r"^\s*(?:pub\s+)?fn (\w+)\(.*\)\s*(?:[\w.]*!)?(\??)([A-Z]\w*)\s*\{", code)
                if fn and enclosing and enclosing[-1] == (fn.group(3), depth):
                    found.setdefault(fn.group(3), {})[fn.group(1)] = fn.group(2)
                declared = re.match(r"^\s*(?:pub\s+)?const ([A-Z]\w*) = (?:extern |packed )?(?:struct|union|enum)\b[^{]*\{", code)
                if declared:
                    enclosing.append((declared.group(1), depth + 1))
                depth += code.count("{") - code.count("}")
                while enclosing and depth < enclosing[-1][1]:
                    enclosing.pop()
    return found


def is_whole_value(code, end):
    """Whether the declaration or call ending at `end` in `code` is the whole value, not something read off it (`.now().ms`)."""
    rest = code[end:]
    if rest.startswith("("):
        depth = 0
        for index, char in enumerate(rest):
            depth += {"(": 1, ")": -1}.get(char, 0)
            if depth == 0:
                rest = rest[index + 1:]
                break
        else:
            # The arguments run onto later lines, and what follows them there isn't read.
            return True
    return not re.match(r"\s*[.\[]", rest)


def ends_argument(code, end):
    """Whether the call ending at `end` in `code` is a whole argument: its arguments close on this line, then the argument does."""
    rest = code[end:]
    depth = 0
    for index, char in enumerate(rest):
        depth += {"(": 1, ")": -1}.get(char, 0)
        if depth == 0:
            return bool(re.match(r"\s*[,)]", rest[index + 1:]))
    return False


def is_typed_argument(code, position):
    """Whether the argument after `code[position]`, a `(` or `,`, goes to a parameter with a type: a call's, not a tuple's,
    a grouping paren's, a builtin's or ANYTYPE_ARGUMENTS'; false when its call opens on an earlier line."""
    opener, commas, depth = None, 0, 0
    if code[position] == "(":
        opener = position
    else:
        commas = 1
        for index in range(position - 1, -1, -1):
            char = code[index]
            if char in ")]}":
                depth += 1
            elif char in "([{":
                if depth == 0:
                    opener = index
                    break
                depth -= 1
            elif char == "," and depth == 0:
                commas += 1
    if opener is None or code[opener] != "(":
        return False
    callee = re.search(r"(@?[\w.]+)\s*$", code[:opener])
    if not callee or callee.group(1).startswith("@"):
        return False
    name = callee.group(1).split(".")[-1]
    return name not in KEYWORDS and commas not in ANYTYPE_ARGUMENTS.get(name, ())


def is_constructor(type_text, name):
    """Whether `name`, called on the type `type_text` names (`config_mod.Config`, `Tracker(Window)`), returns that type."""
    if re.fullmatch(r"init\w*|empty|fromWire", name):
        return True
    return name in CONSTRUCTORS.get(constructed_type(type_text), {})


def constructed_type(type_text):
    """The type `type_text` names, without its namespace or a generic's arguments: `Tracker(Window)` is Tracker."""
    return re.search(r"([A-Z]\w*)(?:\([^()]*\))?$", type_text).group(1)


def check_receivers(s):
    """§6: a *T method that never writes through self takes *const T, and one type's read-only methods agree (advisories)."""
    by_type = {}
    for name, start, end, signature in s.functions:
        m = re.search(r"\(self:\s*(\*const |\*)?([A-Z]\w*)", signature)
        if m:
            by_type.setdefault(m.group(2), []).append((name, start, end, m.group(1) == "*"))
    writes = [
        re.compile(r"self\.[\w.\[\]?]+\s*(=|\+=|-=|\|=|&=|\*=|\+%=|-\|=)(?!=)"),
        re.compile(r"\(self\.[\w.]+\)\s*\|\*"),
        re.compile(r"&self\.\w+"),
        re.compile(r"=\s*self\s*[,}]"),
        re.compile(r"[(,]\s*self\s*[,)]"),
        re.compile(r"\bself\.\*"),
    ]
    for type_name, methods in by_type.items():
        method_names = [m[0] for m in methods]
        mutating = set()
        changed = True
        while changed:
            changed = False
            for name, start, end, is_mutable in methods:
                if name in mutating:
                    continue
                body = "\n".join(s.codes[start + 1:end + 1])
                field_calls = re.findall(r"self\.\w+(?:\.\w+)*\.(\w+)\(", body)
                direct = any(p.search(body) for p in writes) or any(c not in READ_ONLY_CALLS for c in field_calls) or writes_through_capture(body)
                calls_mutating = any(c in mutating or c not in method_names for c in re.findall(r"\bself\.(\w+)\(", body))
                if direct or calls_mutating:
                    mutating.add(name)
                    changed = True
        for name, start, end, is_mutable in methods:
            is_teardown = name.startswith(("deinit", "destroy", "free")) or name == "close"
            if is_mutable and name not in mutating and not is_teardown and name not in ("init", "run", "setGlobalInstance"):
                s.add(start, "receiver", f"{type_name}.{name} only reads self; take *const {type_name}", True)

    receivers = {}
    for i, line in enumerate(s.lines):
        m = re.search(r"\bfn \w+\(self:\s*(\*const |\*)?([A-Z]\w*)\b", line)
        if m and m.group(1) != "*":
            receivers.setdefault(m.group(2), {}).setdefault("*const" if m.group(1) else "value", i)
    for type_name, kinds in receivers.items():
        if len(kinds) > 1:
            s.add(max(kinds.values()), "receiver-mix", f"{type_name}'s read-only methods mix self: {type_name} and self: *const {type_name}", True)


def writes_through_capture(body):
    """Whether `body` writes through a pointer capture of something reached from self, e.g. `for (self.items) |*item| item.x = 1`."""
    for line in body.split("\n"):
        if "self" not in line:
            continue
        for name in re.findall(r"[|,]\s*\*(\w+)", line):
            if re.search(rf"\b{name}\.[\w.\[\]]+\s*(=|\+=|-=|\|=|&=|\*=|\+%=|-\|=)(?!=)|\b{name}\.\*\s*=(?!=)|&{name}\.\w+|[(,]\s*{name}\s*[,)]", body):
                return True
    return False


def check_win32(s):
    """§8: where Win32 declarations live, handle types, win32.zig not logging, and window procedures' calling convention."""
    if s.path not in EXTERN_FILES:
        for i, code in enumerate(s.codes):
            if re.search(r"\bextern\s+(\"\w*\"\s+)?fn\b", code):
                s.add(i, "extern", "Win32 declarations live in platform/windows/win32.zig")
    if s.path in EXTERN_FILES:
        for i, code in enumerate(s.codes):
            m = re.match(r"^(?:pub\s+)?const\s+(\w+)\s*=\s*(\??)\s*(\*anyopaque|(?:win32\.)?HANDLE|\*opaque\s*\{\s*\})\s*;", code)
            if not m or m.group(1) == "HANDLE" or not re.search(r"(?:^|_)H[A-Z]", m.group(1)):
                continue
            if m.group(2):
                s.add(i, "handle-type", f"'{m.group(1)}' builds the optional in: declare it non-optional and write ?{m.group(1)} where it can be null")
            elif not m.group(3).startswith("*opaque"):
                s.add(i, "handle-type", f"declare '{m.group(1)}' as its own *opaque {{}}, so the compiler catches another handle passed for it")
    if s.path == "platform/x11/xlib.zig":
        for i, code in enumerate(s.codes):
            alias = re.match(r"^(?:pub\s+)?const\s+(\w+)\s*=\s*XID\s*;", code)
            if alias:
                s.add(i, "handle-type", f"declare '{alias.group(1)}' as its own enum(XID) {{ none = 0, _ }}, so the compiler catches another handle passed for it")
    if s.path == "platform/windows/win32.zig":
        for i, code in enumerate(s.codes):
            if re.search(r"\bslog\.", code):
                s.add(i, "win32-logging", "win32.zig doesn't log; its helpers report failure through their return value")
    if s.path != "platform/windows/win32.zig":
        for i, code in enumerate(s.codes):
            m = re.search(r"\bwin32\.(RECT|POINT|SIZE|USER_DEFAULT_SCREEN_DPI|rectWidth|rectHeight|rectCenter|rectContains|clampRect|dpiToScale|scalePixels)\b", code)
            if m:
                s.add(i, "win32-geometry", f"'{m.group(1)}' is util/geometry.zig's: write geometry.Rect, Point, Size, DEFAULT_DPI or the Rect method")
    for i, line in enumerate(s.lines):
        if re.search(r"\bfn \w+\(\s*hwnd:\s*(win32\.)?HWND,\s*msg:\s*(win32\.)?UINT,\s*wParam", line) and "callconv(.c)" not in line:
            s.add(i, "callconv", "a window procedure uses callconv(.c)")


RECT_EXPRESSION = r"[A-Za-z_]\w*(?:\.[A-Za-z_]\w*)*"
RECT_EXTENTS = (
    (re.compile(rf"(?<![\w.])({RECT_EXPRESSION})\.right - \1\.left(?![\w(])"), "width()"),
    (re.compile(rf"(?<![\w.])({RECT_EXPRESSION})\.bottom - \1\.top(?![\w(])"), "height()"),
)
RECT_HELPERS = (
    (re.compile(rf"\.\{{ \.x = ({RECT_EXPRESSION})\.left, \.y = \1\.top \}}"), "topLeft()"),
    (re.compile(rf"\.\{{ \.width = ({RECT_EXPRESSION})\.width\(\), \.height = \1\.height\(\) \}}"), "size()"),
    (re.compile(rf"@divTrunc\(({RECT_EXPRESSION})\.left \+ \1\.right, 2\)"), "center().x"),
    (re.compile(rf"@divTrunc\(({RECT_EXPRESSION})\.top \+ \1\.bottom, 2\)"), "center().y"),
    (re.compile(rf"(?<![\w.])({RECT_EXPRESSION}) >= ({RECT_EXPRESSION})\.left and \1 < \2\.right and ({RECT_EXPRESSION}) >= \2\.top and \3 < \2\.bottom(?![\w.(])"), "containsPoint"),
)
RECT_EDGE = re.compile(r"\.(left|top|right|bottom) = ([^,{}]+?)\s*(?=,|$)")


def leading_operand(expression):
    m = re.match(r"[\w.]+(?:\(\))?", expression)
    return m.group(0) if m else expression


def is_sized_edge(low, high):
    """Whether `high` is `low` plus a size (`y - 1` to `y + h + 1` too), rather than a mirror round a centre or a shift of two edges."""
    if high.startswith(low + " + "):
        return True
    lead = leading_operand(low)
    offset = low[len(lead):].strip()
    if not high.startswith(lead + " + ") or not offset.startswith("- "):
        return False
    return offset != "- " + high[len(lead) + 3:].strip()


def rect_literals(codes):
    """Each `.{ ... }` literal that sets all four edges, with the line it starts on, joined onto one line."""
    for i, code in enumerate(codes):
        for start in [m.start() for m in re.finditer(r"\.\{", code)]:
            depth, parts = 0, []
            for j in range(i, min(i + 12, len(codes))):
                text = codes[j][start:] if j == i else codes[j]
                for k, char in enumerate(text):
                    depth += char in "([{"
                    depth -= char in ")]}"
                    if depth == 0 and char == "}":
                        parts.append(text[: k + 1])
                        break
                else:
                    parts.append(text)
                    continue
                break
            literal = " ".join(part.strip() for part in parts)
            inner = literal[2:-1]
            if re.search(r"\.\{", inner):
                continue
            edges = dict(RECT_EDGE.findall(inner.strip()))
            if len(edges) == 4:
                yield i, edges


def check_geometry(s):
    """§6: a rect's extent comes from its methods, which every type with edges has, rather than arithmetic on its edges."""
    if s.path == "util/geometry.zig":
        return
    for i, code in enumerate(s.codes):
        for pattern, method in RECT_EXTENTS:
            for m in pattern.finditer(code):
                before = code[: m.start()].rstrip()
                after = code[m.end() :].lstrip()
                # Inside `a - r.right - r.left` or `r.right - r.left * 2` the subtraction isn't the extent.
                if m.group(1) == "self" or before.endswith(("-", "*", "/", "%")) or after.startswith(("*", "/", "%")):
                    continue
                s.add(i, "rect-extent", f"write {m.group(1)}.{method}")
        for pattern, helper in RECT_HELPERS:
            for m in pattern.finditer(code):
                if helper == "containsPoint":
                    s.add(i, "rect-extent", f"write {m.group(2)}.containsPoint")
                elif helper.startswith("center"):
                    s.add(i, "rect-extent", f"write {m.group(1)}.{helper}")
                else:
                    s.add(i, "rect-extent", f"write {helper}")
    for i, edges in rect_literals(s.codes):
        if is_sized_edge(edges["left"], edges["right"]) and is_sized_edge(edges["top"], edges["bottom"]):
            s.add(i, "rect-extent", "write Rect.fromSized: this rect is a corner and a size")


def is_backend(path):
    """Whether a path under src/ is one OS's code: under a windows/, x11/ or linux/ folder, or a feature's file named for its OS."""
    return any(part in BACKEND_NAMES for part in path.removesuffix(".zig").split("/"))


def check_platform(s):
    """§8: shared code reaches the OS through facades; only backends call the OS, and only a selector tests which OS it is."""
    is_os_root = s.path in OS_ROOT_FILES
    if not s.path.startswith("platform/") and not is_os_root and not is_backend(s.path):
        for i, line in enumerate(s.lines):
            if "@import(" not in s.codes[i]:
                continue
            for m in re.finditer(r'@import\("([^"]+\.zig)"\)', line):
                target = os.path.normpath(os.path.join(os.path.dirname(s.path), m.group(1))).replace(os.sep, "/")
                if target.startswith("platform/") and is_backend(target.removeprefix("platform/")):
                    s.add(i, "backend-import", f"reach {target} through its platform/ facade")
    for i, code in enumerate(s.codes):
        if "builtin.target.os.tag" not in code:
            continue
        if not OS_SELECTOR.match(s.lines[i].strip()):
            if not is_os_root:
                s.add(i, "os-branch", "test the OS only in a `const impl = switch (builtin.target.os.tag)` selector; elsewhere call the facade or read its capability constant")
            continue
        arms = []
        for line in s.codes[i + 1:]:
            if line.strip().startswith("}"):
                break
            arms.append(line.strip())
        has_compile_error = any(re.match(r"else\s*=>\s*@compileError\(", arm) for arm in arms)
        if not (any(arm.startswith(".windows") for arm in arms) and any(arm.startswith(".linux") for arm in arms) and has_compile_error):
            s.add(i, "os-selector", "name .windows and .linux, and end with else => @compileError(\"Unsupported OS\"), so no other OS silently gets Linux's backend")
    if any(OS_SELECTOR.match(line) for line in s.lines):
        for i, code in enumerate(s.codes):
            m = re.match(r"pub const (\w+) = impl\.\w+;", code.strip())
            if m and not re.fullmatch(r"[A-Z][A-Z0-9_]*", m.group(1)):
                s.add(i, "facade-reexport", "wrap the backend's declaration: a type as a struct holding `impl: impl.X` whose methods forward, a function as one that forwards, so the facade carries the API and its docs")
    if re.fullmatch(r"platform/[^/]+\.zig", s.path):
        for i, code in enumerate(s.codes):
            # A facade compiles on every OS, so it reaches a backend only through its selector.
            if "@import(" in code and re.search(r'@import\("(?:windows|x11|linux)/', s.lines[i]) and not re.match(r"\.\w+\s*=>", code.strip()):
                s.add(i, "facade-backend-import", "import the backend only in the facade's selector; a conversion to one OS's handle lives in that backend")
            if re.search(r"\b(?:win32\.[A-Z]\w*|xlib\.X\w*)\(", code):
                s.add(i, "facade-os-call", "Win32 and Xlib calls belong in a backend under platform/windows/ or platform/x11/")


def check_globals(s):
    """§7: a mutable global is private to its file, so no other file or thread can change it unseen."""
    for i, code in enumerate(s.codes[:s.first_test]):
        if re.match(r"^pub (?:threadlocal )?var ", code):
            s.add(i, "public-global", "keep the global private and offer functions for what others need of it, or let App own the state and lend it")


def check_threads(s):
    """§7: a one-shot thread starts through util/background.zig, so it's handed a counted cell rather than a pointer to its owner."""
    if s.path in THREAD_STARTERS:
        return
    for i, code in enumerate(s.codes[:s.first_test]):
        if THREAD_SPAWN.search(code):
            s.add(i, "thread-spawn", "start the run with a util/background.zig Job or Queue, so the thread can't outlive what it points at; a long-lived worker goes in the allow file with its reason")


def check_app(s):
    """§9: app.zig branches on no setting; the feature it calls checks its own."""
    if s.path != "app.zig":
        return
    # Locals of the function being read that hold a setting; testing one is the same branch, but comparing it with what's running isn't.
    held = set()
    for i, code in enumerate(s.codes):
        if re.match(r"^\s*(?:pub )?fn ", code):
            held = set()
        local = re.match(r"^\s*(?:const|var) (\w+)(?::[^=]*)? = ((?:self\.)?(?:store\.(?:live|saved)|global_settings)(?:\.\w+)+);", code)
        if local:
            held.add(local.group(1))
        for m in re.finditer(r"\b(?:if|while|switch)\s*\(", code):
            condition = parenthesized(code, m.end())
            if SETTING_READ.search(condition) or any(re.search(r"(?:^|\b(?:and|or)\b|[!(])\s*" + name + r"(?:\.\w+\([^()]*\))?\s*(?:$|\)|\b(?:and|or)\b)", condition) for name in held):
                s.add(i, "app-setting-branch", "App doesn't branch on a setting: let the feature check it, and call the feature unconditionally")


def check_simple_mode(s):
    """Features ask Config's allows methods, so config.zig lists everything Simple Mode turns off."""
    if s.path in SIMPLE_MODE_READERS:
        return
    # A test may set the flag up.
    for i, code in enumerate(s.codes[:s.first_test]):
        if re.search(r"\.is_simple_mode\b", code):
            s.add(i, "simple-mode-read", "ask a Config allows method instead, adding one if the feature has none, so config.zig lists everything Simple Mode turns off")


def parenthesized(code, start):
    """What a `(` just before `start` encloses, up to the end of the line if it isn't closed on it."""
    depth = 0
    for i in range(start, len(code)):
        if code[i] == "(":
            depth += 1
        elif code[i] == ")":
            if depth == 0:
                return code[start:i]
            depth -= 1
    return code[start:]


def check_tests(s, tests_imports):
    """§10: tests run under zig build test, pure modules have them, and each is a named claim on the testing allocator without I/O."""
    if s.has_tests and s.path not in tests_imports and s.path != "tests.zig":
        s.add(0, "tests-listed", "this file has tests but tests.zig doesn't import it, so they never run")
    if s.lines and "no I/O" in s.lines[0] and not s.has_tests:
        s.add(0, "pure-untested", "a module whose header says 'no I/O' carries test blocks")
    first_test = next((i for i, line in enumerate(s.lines) if re.match(r"^(?:const testing\b|test \")", line)), len(s.lines))
    for i, line in enumerate(s.lines[:first_test]):
        m = re.match(r"^const (\w+) = @import\(", line)
        if m is None or m.group(1) == "std" or s.path == "tests.zig":
            continue
        uses = re.compile(r"(?<![.\w])" + m.group(1) + r"\b")
        if any(uses.search(code) for code in s.codes[first_test:]) and not any(uses.search(code) for j, code in enumerate(s.codes[:first_test]) if j != i):
            s.add(i, "test-only-import", f"only the tests use '{m.group(1)}': import it just above them (§1)")
    for start, end in block_spans(s.lines, r"^test \""):
        name = re.match(r"^test \"([^\"]*)\"", s.lines[start]).group(1)
        if " " not in name.strip():
            s.add(start, "test-name", "name a test as a claim", True)
        body = "\n".join(s.codes[start + 1:end])
        if re.search(r"\b(page_allocator|GeneralPurposeAllocator|DebugAllocator|c_allocator)\b", body):
            s.add(start, "test-allocator", "tests use std.testing.allocator, so leaks fail them")
        if re.search(r"\bwin32\.[A-Z]\w*\(|\bstd\.fs\.|\bIo\.Dir\.|\bcwd\(\)", body):
            s.add(start, "test-io", "test code doesn't touch Win32, the filesystem or globals")
    for i, code in enumerate(s.codes):
        for m in re.finditer(r"\bexpectEqual\(\s*@as\(", code):
            value = as_value(code, m.end())
            if value is not None and not value.startswith(NEEDS_RESULT_TYPE):
                s.add(i, "redundant-as", f"expectEqual gives both arguments one type: write {value[:30]} without the @as (§10)")


def as_value(code, start):
    """What `@as(T, value)` wraps, its `(` just before `start`; None when it runs onto another line."""
    depth = 0
    comma = -1
    for i in range(start, len(code)):
        char = code[i]
        if char in "([{":
            depth += 1
        elif char in ")]}":
            if depth == 0:
                return code[comma + 1:i].strip() if comma >= 0 else None
            depth -= 1
        elif char == "," and depth == 0 and comma < 0:
            comma = i
    return None


def check_file(path, text, tests_imports, allowed, used):
    """The findings for one file, in line order; adds the allowlist entries that hid one to `used`."""
    s = Source(path, text, allowed, used)
    check_layout(s)
    check_method_order(s)
    check_names(s)
    check_comments(s)
    check_errors(s)
    check_idioms(s)
    check_win32(s)
    check_geometry(s)
    check_platform(s)
    check_globals(s)
    check_threads(s)
    check_app(s)
    check_simple_mode(s)
    check_tests(s, tests_imports)
    return [finding for _, finding in sorted(s.findings, key=lambda entry: entry[0])]


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--advisory", action="store_true", help="also report heuristics a reviewer has to judge")
    parser.add_argument("paths", nargs="*", help="files or folders under src/ (default: all of src/)")
    args = parser.parse_args()

    targets = []
    for root in [os.path.abspath(p) for p in args.paths] or [SRC]:
        if os.path.isfile(root):
            targets.append(root)
        else:
            for directory, _, names in os.walk(root):
                targets += [os.path.join(directory, n) for n in names if n.endswith(".zig")]

    tests_imports = set(re.findall(r"@import\(\"([^\"]+)\"\)", read_text(os.path.join(SRC, "tests.zig"))))
    allowed = [tuple(entry.split(" ", 2)) for entry in allowlist("style_check")]
    allowed = [entry for entry in allowed if len(entry) == 3]

    global STD_DEPRECATIONS, CONSTRUCTORS
    STD_DEPRECATIONS = std_deprecations()
    CONSTRUCTORS = constructors()
    findings, used = [], set()
    for target in sorted(targets):
        findings += check_file(src_path(target), read_text(target), tests_imports, allowed, used)
    if not args.paths:
        findings += stale_allowlist("style_check", used)
    return report(findings, args.advisory)


if __name__ == "__main__":
    sys.exit(main())
