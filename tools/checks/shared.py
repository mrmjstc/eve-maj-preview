"""What the checkers share: where the repo is, reading and tokenizing src/, allowlists and reporting findings."""
import os
import re
import sys
from dataclasses import dataclass

CHECKS = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.normpath(os.path.join(CHECKS, "..", ".."))
SRC = os.path.join(REPO, "src")
ALLOW_DIR = os.path.join(CHECKS, "allow")

DECL = re.compile(r"^\s*(pub\s+)?((?:export|extern(?:\s+\"\w*\")?|inline|noinline|threadlocal)\s+)*(fn|const|var)\s+(\w+)\b")
CONTAINER_OPEN = re.compile(r"\b(struct|opaque|enum|union)\s*(\([^)]*\))?\s*$")
KEYWORDS = {"pub", "fn", "const", "var", "comptime", "test", "usingnamespace", "extern", "export", "inline", "noinline", "threadlocal", "return", "if", "else", "switch", "for", "while", "defer", "errdefer", "try", "align", "callconv"}

TOKEN = re.compile(r"""
    (?P<comment>//[^\n]*)
  | (?P<multiline>(?:[ \t]*\\\\[^\n]*\n?)+)
  | (?P<string>"(?:\\.|[^"\\\n])*")
  | (?P<char>'(?:\\.|[^'\\\n])+')
  | (?P<ident>@?[A-Za-z_]\w*)
  | (?P<number>\d[\w.]*)
  | (?P<op>\+\+|=>|==|!=|<=|>=|\.\.|.)
""", re.VERBOSE | re.DOTALL)


@dataclass
class Finding:
    location: str  # as printed: "src/app.zig:12", or a file alone
    rule: str
    message: str
    is_advisory: bool = False

    def __str__(self):
        kind = "advisory" if self.is_advisory else "error"
        return f"{self.location}: {kind} [{self.rule}] {self.message}"


def code_only(line):
    """The line with string and char literal contents and any // comment removed."""
    line = re.sub(r'"(?:\\.|[^"\\])*"', '""', line)
    line = re.sub(r"'(?:\\.|[^'\\])'", "''", line)
    if line.lstrip().startswith("\\\\"):
        return ""
    cut = line.find("//")
    return line if cut < 0 else line[:cut]


def src_path(full):
    """A file's path under src/, with forward slashes."""
    return os.path.relpath(full, SRC).replace(os.sep, "/")


def read_text(full):
    with open(full, encoding="utf-8") as file:
        return file.read()


def zig_files():
    """Every .zig file under src/, as {path under src/: text}, in sorted order."""
    files = {}
    for directory, _, names in os.walk(SRC):
        for name in names:
            if name.endswith(".zig"):
                full = os.path.join(directory, name)
                files[src_path(full)] = read_text(full)
    return dict(sorted(files.items()))


def selected(paths, known):
    """The paths in `known` under any of the command line's files or folders; all of them when none were given."""
    chosen = set()
    for root in [os.path.abspath(p) for p in paths] or [SRC]:
        rel = src_path(root)
        chosen |= {p for p in known if rel == "." or p == rel or p.startswith(rel + "/")}
    return chosen


def allowlist(name):
    """The entries of allow/<name>.txt, each with its `  # reason` cut off; comment and blank lines skipped."""
    return [entry for _, entry in numbered_allowlist(name)]


def numbered_allowlist(name):
    """allowlist(name) as (line number, entry) pairs."""
    path = os.path.join(ALLOW_DIR, name + ".txt")
    if not os.path.exists(path):
        return []
    entries = []
    with open(path, encoding="utf-8") as file:
        for number, raw in enumerate(file, 1):
            entry = raw.split("  #", 1)[0].strip()
            if entry and not entry.startswith("#"):
                entries.append((number, entry))
    return entries


def stale_allowlist(name, used):
    """A stale-allow error for each entry of allow/<name>.txt not in `used`; only meaningful after a run over all of src/."""
    return [Finding(f"tools/checks/allow/{name}.txt:{number}", "stale-allow", f"'{entry}' no longer matches anything; remove it")
            for number, entry in numbered_allowlist(name) if entry not in used]


def report(findings, show_advisories=False):
    """Prints the findings and a summary on stderr; returns the exit code, 1 if any error was found."""
    # Findings quote source text, which a console's code page may not cover.
    sys.stdout.reconfigure(errors="replace")
    errors = advisories = 0
    for finding in findings:
        if finding.is_advisory:
            if not show_advisories:
                continue
            advisories += 1
        else:
            errors += 1
        print(finding)
    sys.stdout.flush()
    print(f"{errors} error(s)" + (f", {advisories} advisory(ies)" if show_advisories else ""), file=sys.stderr)
    return 1 if errors else 0


class Token:
    __slots__ = ("kind", "text", "line")

    def __init__(self, kind, text, line):
        self.kind, self.text, self.line = kind, text, line


def unescape(literal):
    """A Zig string literal's value."""
    body = literal[1:-1]
    escapes = {"n": "\n", "t": "\t", "r": "\r", '"': '"', "'": "'", "\\": "\\"}

    def one(m):
        code = m.group(1)
        if code[0] == "x":
            return chr(int(code[1:], 16))
        if code[0] == "u":
            return chr(int(code[2:-1], 16))
        return escapes.get(code, "\\" + code)

    return re.sub(r"\\(x[0-9a-fA-F]{2}|u\{[0-9a-fA-F]+\}|.)", one, body)


def tokenize(text):
    tokens, line = [], 1
    for m in TOKEN.finditer(text):
        kind = m.lastgroup
        value = m.group(kind)
        if kind == "string":
            tokens.append(Token("string", unescape(value), line))
        elif kind not in ("comment", "multiline") and not value.isspace():
            tokens.append(Token(kind if kind != "op" else value, value, line))
        line += value.count("\n")
    return tokens


def matching(tokens, start):
    """Index of the bracket closing tokens[start]."""
    pairs = {"(": ")", "[": "]", "{": "}"}
    depth = 0
    for k in range(start, len(tokens)):
        if tokens[k].kind in pairs:
            depth += 1
        elif tokens[k].kind in pairs.values():
            depth -= 1
            if depth == 0:
                return k
    return len(tokens) - 1


def statement_end(codes, start):
    """Index of the line that ends the declaration starting at `start`."""
    depth = 0
    for k in range(start, len(codes)):
        code = codes[k]
        depth += code.count("{") - code.count("}")
        if depth <= 0 and (";" in code or "}" in code):
            return k
    return len(codes) - 1


class Source:
    """A Zig file's declarations, imports, fields and enum tags, found line by line."""

    def __init__(self, path, text):
        self.path = path
        self.lines = text.split("\n")
        self.codes = [code_only(line) for line in self.lines]
        self.decls = []  # (name, line index, end index, is_pub, is_file_level, kind)
        self.in_test = [False] * len(self.lines)
        self.has_file_fields = False
        self.imports = set()
        self.import_aliases = {}  # alias -> imported file, for `const alias = @import("file.zig");`
        self.api_lines = set()  # pub fn signatures, container fields and pub var types, where a type is part of the file's API
        self.api_columns = {}  # line index -> the column span of a pub var or const's type annotation
        self.first_test = next((i for i, code in enumerate(self.codes) if re.match(r"^test\b", code)), len(self.lines))
        self.members = []  # (name, line index, column, container kind, container name or None)
        self.scan()
        self.scan_members()

    def scan(self):
        stack = []  # one of "container", "test", "block" per open brace
        for i, code in enumerate(self.codes):
            all_containers = all(kind == "container" for kind in stack)
            self.in_test[i] = "test" in stack
            m = DECL.match(code)
            if m and all_containers:
                kind = "export" if "export" in (m.group(2) or "") else m.group(3)
                self.decls.append((m.group(4), i, statement_end(self.codes, i), bool(m.group(1)), not stack, kind))
                if m.group(1) and m.group(3) == "fn":
                    k = i
                    while k < len(self.codes) - 1 and "{" not in self.codes[k] and ";" not in self.codes[k]:
                        k += 1
                    self.api_lines |= set(range(i, k + 1))
                elif m.group(1):
                    annotation = re.match(r"^\s*pub\s+(?:var|const)\s+\w+\s*:([^=]*)", code)
                    if annotation:
                        self.api_lines.add(i)
                        self.api_columns[i] = annotation.span(1)
            elif (not stack or stack[-1] == "container") and not m and re.match(r"^\s*[a-z_]\w*\s*:\s*[^=]+[,=]", code) and not re.match(r"^\s*test\b", code):
                self.api_lines.add(i)
                if not stack:
                    self.has_file_fields = True
            for imp in re.findall(r"@import\(\"([^\"]+\.zig)\"\)", self.lines[i]):
                target = os.path.normpath(os.path.join(os.path.dirname(self.path), imp)).replace(os.sep, "/")
                self.imports.add(target)
                alias = re.match(r"^\s*(?:pub\s+)?const\s+(\w+)\s*=\s*@import\(\"[^\"]+\"\);", self.lines[i])
                if alias:
                    self.import_aliases[alias.group(1)] = target
            for pos, ch in enumerate(code):
                if ch == "{":
                    before = code[:pos]
                    if CONTAINER_OPEN.search(before):
                        stack.append("container")
                    elif re.match(r"^\s*test\b", code):
                        stack.append("test")
                    else:
                        stack.append("block")
                elif ch == "}" and stack:
                    stack.pop()

    def scan_members(self):
        """Fields of structs and unions and tags of enums, from each container's own level; extern and packed structs keep a layout, so they're skipped."""
        stack = []  # per open brace: container kind ("struct", "enum", "union", "opaque", "skip") or "block"
        outer_parens = []  # the enclosing level's open-paren count, restored when its brace closes
        names = []  # per open brace, the container's declared name, or None
        text, start, parens = "", None, 0

        def flush():
            nonlocal text, start
            kind = stack[-1] if stack else "file"
            if start is not None and kind in ("struct", "enum", "union", "file"):
                pattern = r"^\s*(\w+)\s*(?:=[^=>]|,|$)" if kind == "enum" else r"^\s*(\w+)\s*(?::|,|$)"
                m = re.match(pattern, text)
                bare_name = not re.match(r"^\s*\w+\s*:", text)
                # `_` marks a non-exhaustive enum rather than naming a tag.
                if m and m.group(1) not in KEYWORDS and m.group(1) != "_" and not (bare_name and kind in ("struct", "file")):
                    self.members.append((m.group(1), start[0], start[1] + m.start(1), kind, names[-1] if names else None))
            text, start = "", None

        for i, code in enumerate(self.codes):
            for pos, ch in enumerate(code):
                at_member_level = not stack or stack[-1] != "block"
                if ch == "(":
                    parens += 1
                elif ch == ")":
                    parens -= 1
                if ch == "{":
                    if at_member_level:
                        flush()
                    container = CONTAINER_OPEN.search(code[:pos])
                    if container:
                        is_layout = re.search(r"\b(extern|packed)\s+(struct|union)\s*(\([^)]*\))?\s*$", code[:pos])
                        stack.append("skip" if is_layout else container.group(1))
                        declared = re.search(r"\b(\w+)\s*=\s*(?:extern\s+|packed\s+)?(?:struct|enum|union)\b", code[:pos])
                        names.append(declared.group(1) if declared else None)
                    else:
                        stack.append("block")
                        names.append(None)
                    outer_parens.append(parens)
                    parens = 0
                    continue
                if ch == "}":
                    if at_member_level:
                        flush()
                    if stack:
                        stack.pop()
                        names.pop()
                        parens = outer_parens.pop()
                    continue
                if not at_member_level:
                    continue
                if (ch == "," and parens <= 0) or ch == ";":
                    flush()
                    parens = 0
                    continue
                if start is None and not ch.isspace():
                    start = (i, pos)
                if start is not None:
                    text += ch
            if start is not None:
                text += " "
