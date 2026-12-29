"""Follows text in src/ back to where it's written: from an argument such as lang.text(row.label)'s to every string literal it can hold.

Not a checker itself; lang_keys.py asks it what gets translated. Flow.literals starts from expressions and works
backwards through the code, so no names of fields or helpers have to be listed by hand:

    title             a variable or constant: what it's set to, wherever that is; a parameter: what every call passes
    row.label         every `.label = ...` given to row's struct, and the field's default
    part.label()      every value the function returns, from each `switch` arm and `if` branch
    LABELS[i]         every element of the array or tuple, as for a `for` loop's capture, LABELS.get(key) and the like
    "a" ++ NAME       the joined text, when each piece is known at compile time

Zig isn't type-checked here. A value's struct is read from the types written beside it, and a `.{ ... }` without
one belongs to every struct its fields fit. When neither decides, every struct with such a field counts, so
text can be found that never gets there, but a literal in any of the forms above isn't missed.

Not followed: text built at run time, copies made by std (arena.dupe, print), @field, function pointers and
multiline strings. Test blocks are skipped.
"""
import functools
import os
import re
from collections import defaultdict
from dataclasses import dataclass, field
from typing import NamedTuple

from shared import matching, tokenize

OPENERS = {"(", "[", "{"}
CLOSERS = {")", "]", "}"}
CONTAINERS = ("struct", "union", "enum")
# What starts a declaration, rather than a field, at a container's own level.
DECLARATIONS = {"pub", "const", "var", "fn", "comptime", "inline", "extern", "export", "threadlocal"}
# What can stand before an expression without changing its text.
PREFIXES = {"try", "comptime", "inline", "return", "&"}
COMPARISONS = ("==", "!=", "<", ">", "<=", ">=", "and", "or")
# Builtins that name something in the source rather than passing an argument on.
NAMING_BUILTINS = {"@tagName", "@typeName", "@errorName", "@import", "@embedFile", "@field", "@src"}
# std's names for what a list or EnumArray holds.
STD_CONTENTS = {"items", "values"}
# List methods that add their last argument to the list.
ADDERS = {"append", "appendAssumeCapacity", "appendSlice"}


class Span(NamedTuple):
    """A run of one file's tokens, e.g. an expression or a type."""
    file: "File"
    start: int
    end: int


class Literal(NamedTuple):
    text: str
    file: "File"
    at: int  # its token

    def location(self):
        return f"src/{self.file.path}:{self.file.tokens[self.at].line}"


class Field(NamedTuple):
    at: int  # the name's token
    type: Span = None  # None for an enum's tag, and a union's without one
    default: Span = None


@dataclass(eq=False)
class Container:
    """A struct, union or enum."""
    file: "File"
    kind: str
    brace: int
    fields: dict = field(default_factory=dict)  # name -> Field


# What std's and the dependencies' types count as: known, but without any field of ours.
FOREIGN = Container(None, "struct", None)


@dataclass(eq=False)
class Function:
    file: "File"
    name: str
    parameters: list  # (name, type span)
    returns: Span  # the return type
    body: Span
    container: Container  # the one it's a method of, or None

    def returned(self):
        """What follows each of its `return`s."""
        file, start, end = self.body
        return [file.statement(k + 1) for k in range(start, end) if file.tokens[k].text == "return" and file.owners[k] is self]


def without_tests(tokens):
    kept, k = [], 0
    while k < len(tokens):
        if tokens[k].text == "test" and tokens[k].kind == "ident" and tokens[k + 1].kind in ("string", "{"):
            k = matching(tokens, k + 1 + (tokens[k + 1].kind == "string"))
        else:
            kept.append(tokens[k])
        k += 1
    return kept


class File:
    """A Zig file's tokens, which bracket closes which, and what it declares."""

    def __init__(self, path, text):
        self.path = path
        self.tokens = without_tests(tokenize(text))
        self.closing, self.opening = {}, {}  # bracket -> the one it pairs with
        self.around = []  # token -> the opening bracket it's directly inside, or None
        self.imports = {}  # alias -> the paths it imports: one, or a facade's one for each OS
        self.constants = defaultdict(list)  # name -> [(type span or None, value span)], for the file's and its containers' own
        self.containers = {}  # opening brace -> Container
        self.functions = []
        self.owners = [None] * len(self.tokens)  # token -> the innermost function it's in
        self.pair_brackets()
        self.read_containers()
        self.read_functions()
        self.read_constants()

    def pair_brackets(self):
        unclosed = []
        for k, token in enumerate(self.tokens):
            if token.kind in CLOSERS:
                self.opening[k] = unclosed.pop()
                self.closing[self.opening[k]] = k
            self.around.append(unclosed[-1] if unclosed else None)
            if token.kind in OPENERS:
                unclosed.append(k)

    def find(self, start, end, *wanted):
        """The first of `wanted` in [start, end), not looking inside brackets, or `end`."""
        k = start
        while k < end:
            token = self.tokens[k]
            if token.kind in wanted or (token.kind == "ident" and token.text in wanted):
                return k
            k = self.closing.get(k, k) + 1
        return end

    def split(self, start, end, *separators):
        """The spans of [start, end) between `separators`, not looking inside brackets."""
        pieces = []
        while start < end:
            stop = self.find(start, end, *separators)
            pieces.append(Span(self, start, stop))
            start = stop + 1
        return pieces

    def inside(self, bracket):
        """The comma-separated spans between a bracket and the one closing it."""
        return self.split(bracket + 1, self.closing[bracket], ",")

    def statement(self, start):
        """From `start` to the `;` or `,` ending the statement or switch arm it's in."""
        around = self.around[start]
        block_end = len(self.tokens) if around is None else self.closing[around]
        return Span(self, start, self.find(start, block_end, ";", ","))

    def after_capture(self, k):
        """Past the `|capture|` at `k`, if there's one."""
        return self.find(k + 1, len(self.tokens), "|") + 1 if k < len(self.tokens) and self.tokens[k].kind == "|" else k

    def read_containers(self):
        for brace in self.closing:
            if self.tokens[brace].kind != "{":
                continue
            keyword = brace - 1
            if self.tokens[keyword].kind == ")":  # union(enum)
                keyword = self.opening[keyword] - 1
            if self.tokens[keyword].text in CONTAINERS:
                self.containers[brace] = self.read_container(self.tokens[keyword].text, brace)

    def read_container(self, kind, brace):
        container = Container(self, kind, brace)
        k, end = brace + 1, self.closing[brace]
        while k < end:
            if self.tokens[k].text in DECLARATIONS:
                k = self.declaration_end(k, end) + 1
                continue
            stop = self.find(k, end, ",")
            equals = self.find(k, stop, "=")
            is_typed = self.tokens[k + 1].kind == ":"
            container.fields[self.tokens[k].text] = Field(k, Span(self, k + 2, equals) if is_typed else None, Span(self, equals + 1, stop) if equals < stop else None)
            k = stop + 1
        return container

    def containers_written(self, start, end):
        """The `struct { ... }` or the like that [start, end) spells out, if any."""
        brace = self.find(start, end, "{")
        return (self.containers[brace],) if brace in self.containers else ()

    def declaration_end(self, start, end):
        """The `;` or `}` ending the function, constant or comptime block at `start`."""
        k = self.find(start, end, "fn", "=", ";", "{")
        if k < end and self.tokens[k].text == "fn" and self.tokens[k + 1].kind == "ident":
            k = self.body_start(k)
        elif k < end and self.tokens[k].kind != "{":
            k = self.find(k, end, ";")
        return self.closing.get(k, k)

    def body_start(self, fn):
        """The `{` of the function whose `fn` is at `fn`, or the `;` of one without a body."""
        k = self.closing[fn + 2]
        while True:
            k = self.find(k + 1, len(self.tokens), "{", ";")
            if self.tokens[k - 1].text not in ("error", *CONTAINERS):  # one written out as its return type
                return k
            k = self.closing[k]

    def read_functions(self):
        tokens = self.tokens
        for k, token in enumerate(tokens):
            if token.text != "fn" or tokens[k + 1].kind != "ident":
                continue
            brace = self.body_start(k)
            if tokens[brace].kind == ";":
                continue
            parameters = []
            for _, start, end in self.inside(k + 2):
                start += tokens[start].text in ("comptime", "noalias")
                parameters.append((tokens[start].text, Span(self, start + 2, end)))
            body = Span(self, brace + 1, self.closing[brace])
            function = Function(self, tokens[k + 1].text, parameters, Span(self, self.closing[k + 2] + 1, brace), body, self.containers.get(self.around[k]))
            self.functions.append(function)
            self.owners[body.start:body.end] = [function] * (body.end - body.start)

    def read_constants(self):
        tokens = self.tokens
        for k, token in enumerate(tokens):
            if token.text not in ("const", "var") or not (self.around[k] is None or self.around[k] in self.containers) or tokens[k + 2].kind not in (":", "="):
                continue
            end = self.find(k, len(tokens), ";")
            equals = self.find(k, end, "=")
            name = tokens[k + 1].text
            if tokens[equals + 1].text == "@import" or name == "impl":
                named = [tokens[at + 2].text for at in range(equals, end) if tokens[at].text == "@import"]
                self.imports[name] = [os.path.normpath(os.path.join(os.path.dirname(self.path), path)).replace(os.sep, "/") for path in named]
            else:
                self.constants[name].append((Span(self, k + 3, equals) if equals > k + 2 else None, Span(self, equals + 1, end)))

    def constant_values(self, name):
        return [value for _, value in self.constants.get(name, ())]

    def initializer(self, span):
        """The brace of a `.{ ... }`, `T{ ... }` or `[_]T{ ... }`; None for any other expression."""
        brace = self.opening.get(span.end - 1)
        if brace is None or self.tokens[brace].kind != "{" or brace in self.containers:
            return None
        return brace

    def value_given(self, k):
        """The expression given to the variable or field named at `k`, or to an element of it, or added to its list; None where it's only read."""
        after = k + 1
        while self.tokens[after].kind == "[" or (self.tokens[after].kind == "." and self.tokens[after + 1].kind in ("*", "?")):
            after = self.closing.get(after, after + 1) + 1
        if self.tokens[after].kind == "=":
            return self.statement(after + 1)
        if self.tokens[after].kind == "." and self.tokens[after + 1].text in ADDERS:
            return self.inside(after + 2)[-1]
        return None

    def chain_start(self, end):
        """Where the name, call or indexing that ends before `end` starts, e.g. `a` of `a.b(c)[d]`."""
        k = end - 1
        while True:
            while self.tokens[k].kind in (")", "]") or (self.tokens[k].kind in ("*", "?") and self.tokens[k - 1].kind == "."):
                k = self.opening.get(k, k - 1) - 1
            if self.tokens[k].kind != "ident":
                return k + 1
            if self.tokens[k - 1].kind != ".":
                return k
            k -= 2

    def names_around(self, k):
        """The fields, constants, functions and containers that token `k` is written in, from the inside out."""
        names, tokens = [], self.tokens
        while k is not None:
            start = k
            while start > 0 and not self.is_declaration(start) and tokens[start - 1].kind not in (";", ",", *OPENERS):
                start = self.opening.get(start - 1, start - 1)
            if self.is_declaration(start) or (tokens[start].kind == "." and tokens[start + 2].kind == "="):
                names.append(tokens[start + 1].text)
            elif tokens[start + 1].kind == ":":
                names.append(tokens[start].text)
            k = self.around[k]
        return names

    def is_declaration(self, k):
        """Whether the token at `k` declares the name after it, unlike the `const` of a `[]const u8` or `*const T`."""
        return self.tokens[k].text in ("const", "var", "fn") and self.tokens[k + 1].kind == "ident" and self.tokens[k - 1].kind not in ("]", "*")

    def capture_bar(self, k):
        """The first `|` of the capture list the name at `k` is in, or None."""
        start, end = k, k
        while self.tokens[start].kind in ("ident", "*", ","):
            start -= 1
        while self.tokens[end].kind in ("ident", "*", ","):
            end += 1
        is_list = self.tokens[start].kind == self.tokens[end].kind == "|" and self.tokens[start - 1].text in (")", "=>", "else", "catch", "errdefer")
        return start if is_list else None

    def capture_end(self, k):
        """Where the block or expression using the capture at `k` ends."""
        body = self.after_capture(self.capture_bar(k))
        if self.tokens[body + 1].kind == ":":  # a labelled block
            body += 2
        return self.closing[body] if self.tokens[body].kind == "{" else self.statement(body).end


def without_field_name(piece):
    """An initializer's element, without the `.name =` before it."""
    file, start, end = piece
    is_named = end - start > 2 and file.tokens[start].kind == "." and file.tokens[start + 2].kind == "="
    return Span(file, start + 3, end) if is_named else piece


def without_indexing(span):
    """An expression without the `[i]`, `.?` and `.*` it ends in, since a list and its elements are followed alike."""
    file, start, end = span
    while end > start and file.tokens[end - 1].kind in ("]", "?", "*"):
        end = file.opening.get(end - 1, end - 2)
    return Span(file, start, end)


def constant_index(span):
    """The 1 of `row[1]`, or None for any other expression."""
    file, _, end = span
    is_index = file.tokens[end - 1].kind == "]" and file.opening[end - 1] == end - 3 and file.tokens[end - 2].text.isdigit()
    return int(file.tokens[end - 2].text) if is_index else None


def holds_text(kind):
    """Whether a type can hold text: a string, anything built from them, or a generic one."""
    file, start, end = kind
    return any(token.text in ("anytype", "@FieldType") or (token.text == "u8" and file.tokens[k - 1].text in ("]", "const"))
               for k, token in enumerate(file.tokens[start:end], start))


class Flow:
    """Where text comes from, across all of src/. `translators` is a tuple of files or folders whose functions end the search."""

    def __init__(self, texts, translators=()):
        self.files = {path: File(path, text) for path, text in texts.items()}
        self.translators = translators
        self.functions = defaultdict(list)  # name -> functions
        self.calls = defaultdict(list)  # name -> [(file, the name's token)]
        self.gifts = defaultdict(list)  # field -> [(file, the name's token, the value given to it there)]
        self.holders = defaultdict(list)  # field -> the containers with one of that name
        self.known_containers = {}  # expression or type -> containers_of it
        for file in self.files.values():
            for function in file.functions:
                self.functions[function.name].append(function)
            for container in file.containers.values():
                for name in container.fields:
                    self.holders[name].append(container)
            for k, token in enumerate(file.tokens[:-1]):
                if token.kind != "ident":
                    continue
                if file.tokens[k + 1].kind == "(" and file.tokens[k - 1].text != "fn" and not token.text.startswith("@"):
                    self.calls[token.text].append((file, k))
                elif file.tokens[k - 1].kind == ".":
                    value = file.value_given(k)
                    if value is not None:
                        self.gifts[token.text].append((file, k, value))

    def literals(self, spans):
        """Every string literal the expressions `spans` can hold."""
        found, seen, waiting = set(), set(), [(span, None) for span in spans]
        while waiting:
            span, index = waiting.pop()
            if (span, index) in seen:
                continue
            seen.add((span, index))
            if index is None:
                index = constant_index(span)
            sources = self.sources(span)
            if index is not None and span.file.initializer(span) is not None and not all(piece.file.initializer(piece) for piece in sources):
                # The row `row[1]` reads: only that element of it.
                sources, index = sources[index:index + 1], None
            found |= {source for source in sources if isinstance(source, Literal)}
            waiting += [(source, index) for source in sources if not isinstance(source, Literal)]
        return found

    # One step back from an expression, to the literal it is or the expressions its text comes from.

    def sources(self, span):
        branches = self.branches(span)
        if branches is not None:
            return branches
        file, start, end = span
        first = file.tokens[start]
        if file.find(start, end, *COMPARISONS) < end:
            return []
        pieces = file.split(start, end, "++")
        # A constant's own text is found where it's written, not where it's named.
        text = self.constant_text(span) if len(pieces) > 1 or file.tokens[end - 1].kind != "ident" else None
        if text is not None:
            return [Literal(text, file, start)]
        if len(pieces) > 1:
            return pieces
        brace = file.initializer(span)
        if brace is not None:
            return self.elements(file, brace)
        if first.text.startswith("@"):
            return file.inside(start + 1) if first.text not in NAMING_BUILTINS else []
        return self.chain_sources(span)

    def branches(self, span):
        """The expressions whose value this one takes: the arms of an `if` or `switch`, both sides of an `orelse`, a block's `break`s; None for a plain one."""
        file, start, end = span
        if start >= end:
            return []
        first = file.tokens[start]
        if first.text in PREFIXES and first.kind != "string":
            return [Span(file, start + 1, end)]
        if first.kind == "(" and file.closing[start] == end - 1:
            return [Span(file, start + 1, end - 1)]
        sides = file.split(start, end, "else", "orelse", "catch")
        if len(sides) > 1:
            return [Span(file, file.after_capture(side.start), side.end) for side in sides]
        if first.kind != "ident":
            return None
        if first.text == "if":
            return [Span(file, file.after_capture(file.closing[start + 1] + 1), end)]
        if first.text == "switch":
            arms = file.inside(file.closing[start + 1] + 1)
            return [Span(file, file.after_capture(file.find(arm.start, arm.end, "=>") + 1), arm.end) for arm in arms]
        is_loop = first.text in ("for", "while")
        if is_loop or (end > start + 2 and file.tokens[start + 1].kind == ":" and file.tokens[start + 2].kind == "{"):
            # A labelled block's values follow `break :label`, a loop's just `break`.
            past = 1 if is_loop else 3
            return [file.statement(k + past) for k in range(start, end) if file.tokens[k].text == "break" and (file.tokens[k + 1].kind == ":") != is_loop]
        return None

    def elements(self, file, brace):
        """What an initializer holds: a list's items or an EnumArray's values, but not a struct's fields, which are followed by name."""
        items = file.inside(brace)
        values = [without_field_name(item) for item in items]
        containers = self.containers_of_literal(file, brace) if values != items else ()
        return values if not containers or any(container.kind == "enum" for container in containers) else []

    def chain_sources(self, span):
        """sources of a name and what follows it: fields, calls and indexing."""
        file, start, end = without_indexing(span)
        if start >= end or file.chain_start(end) != start:
            return []
        last = end - 1
        if file.tokens[last].kind == ")":
            return self.call_sources(file, start, file.opening[last] - 1)
        if file.tokens[last].kind != "ident":
            return []
        name = file.tokens[last].text
        if last == start:
            return self.name_sources(file, last)
        base = Span(file, start, last - 1)
        imported = self.imported(base)
        if imported is not None:
            return [value for home in imported for value in home.constant_values(name)]
        containers = self.containers_of(base)
        declaring = [c for c in containers if name in c.fields]
        if not declaring:
            constants = [value for c in containers if c.file for value in c.file.constant_values(name)]
            if constants or name in STD_CONTENTS:
                return constants or [base]
            declaring = [] if containers else self.holders[name]
        return [source for container in declaring for source in self.field_sources(container, name)]

    def name_sources(self, file, k):
        kind, where = self.declaration(file, k)
        if kind == "parameter":
            return self.parameter_sources(*where)
        if kind == "variable":
            scope_end = file.closing[file.around[where]]
            declared = file.statement(where)
            return [Span(file, file.find(where, declared.end, "=") + 1, declared.end)] + self.assigned(file, file.tokens[k].text, declared.end, scope_end)
        if kind == "capture":
            return self.captured(file, where)
        return file.constant_values(file.tokens[k].text)

    def parameter_sources(self, function, index):
        return self.passed(function, index) if holds_text(function.parameters[index][1]) else []

    @functools.cache
    def passed(self, function, index):
        """What every call passes for a parameter."""
        passed = []
        for file, name in self.calls[function.name]:
            for target, offset in self.targets(file, name):
                arguments = file.inside(name + 1)
                if target is function and 0 <= index - offset < len(arguments):
                    passed.append(arguments[index - offset])
        return passed

    @functools.cache
    def field_sources(self, container, name):
        """A field's default, and every value given to it."""
        field = container.fields[name]
        if field.type is None or not holds_text(field.type):
            return []
        given = [value for file, k, value in self.gifts[name] if self.is_field_of(container, file, k)]
        return given + ([field.default] if field.default is not None else [])

    def call_sources(self, file, start, name):
        """What a call returns; for one into std or a dependency, what it's called on, or what an init is handed."""
        if file.tokens[name].kind != "ident":
            return []
        targets = self.targets(file, name)
        if any(function.file.path.startswith(self.translators) for function, _ in targets):
            return []
        if targets:
            return [value for function, _ in targets if holds_text(function.returns) for value in function.returned()]
        arguments = file.inside(name + 1)
        if file.tokens[name].text == "initComptime" and file.initializer(arguments[0]) is not None:
            # A StaticStringMap's rows, each a key and its value.
            rows = [file.initializer(row) for row in file.inside(file.initializer(arguments[0]))]
            return [value for row in rows if row is not None for value in file.inside(row)[1:]]
        if file.tokens[name].text.startswith("init"):
            return arguments
        return [Span(file, start, name - 1)]

    def assigned(self, file, name, start, end):
        """What's assigned to a variable or added to its list in [start, end), also through a loop's pointers into it."""
        values = []
        for k in range(start, end):
            if file.tokens[k].text != name or file.tokens[k].kind != "ident" or file.tokens[k - 1].kind == ".":
                continue
            value = file.value_given(k)
            if value is not None:
                values.append(value)
                continue
            parenthesis = file.around[k]
            if file.tokens[parenthesis].kind == "(" and file.tokens[parenthesis - 1].text == "for" and file.tokens[file.closing[parenthesis] + 1].kind == "|":
                index = next(i for i, piece in enumerate(file.inside(parenthesis)) if k < piece.end)
                bar = file.closing[parenthesis] + 1
                captures = file.split(bar + 1, file.after_capture(bar) - 1, ",")
                if index < len(captures) and file.tokens[captures[index].start].kind == "*":
                    values += self.assigned(file, file.tokens[captures[index].end - 1].text, captures[-1].end + 1, file.capture_end(captures[index].start))
        return values

    def captured(self, file, k):
        """What the capture at `k` holds: an element of what a `for` goes over, an optional's value or a union's payload."""
        bar = file.capture_bar(k)
        if file.tokens[bar - 1].kind == ")":
            index = len(file.split(bar + 1, k + 1, ",")) - 1
            return file.inside(file.opening[bar - 1])[index:index + 1]
        if file.tokens[bar - 1].kind != "=>":
            return []
        return [source for container, tag in self.payloads(file, bar - 1) for source in self.field_sources(container, tag)]

    def payloads(self, file, arrow):
        """The (union, tag) pairs a switch arm captures from, by the `=>` after its tags."""
        brace = file.around[arrow]
        unions = self.containers_of(Span(file, file.opening[brace - 1] + 1, brace - 1))
        pairs, k = [], arrow - 1
        while file.tokens[k].kind in ("ident", ".", ","):
            tag = file.tokens[k].text
            if file.tokens[k].kind == "ident" and file.tokens[k - 1].kind == ".":
                pairs += [(union, tag) for union in unions or self.holders[tag] if tag in union.fields]
            k -= 1
        return pairs

    # What names, calls and types refer to.

    def declaration(self, file, k):
        """How the name at `k` was declared: ("parameter", (function, index)), ("variable" or "capture", its token), or ("constant", None) at a file's or container's own level."""
        name, function = file.tokens[k].text, file.owners[k]
        outermost = k
        while file.around[outermost] is not None:
            outermost = file.around[outermost]
        for earlier in range(k - 1, outermost, -1):
            if file.tokens[earlier].text != name or file.tokens[earlier].kind != "ident":
                continue
            if file.tokens[earlier - 1].text in ("const", "var"):
                if file.closing[file.around[earlier]] > k and file.around[earlier] not in file.containers:
                    return "variable", earlier
            elif file.capture_bar(earlier) is not None and file.capture_end(earlier) > k:
                return "capture", earlier
        while function is not None:
            for index, (parameter, _) in enumerate(function.parameters):
                if parameter == name:
                    return "parameter", (function, index)
            function = file.owners[function.body.start - 1]
        return "constant", None

    def imported(self, span):
        """The files an import alias names, none of them for std or a dependency; None for any other expression."""
        file, start, end = span
        if end - start != 1 or file.tokens[start].text not in file.imports:
            return None
        return [self.files[path] for path in file.imports[file.tokens[start].text] if path in self.files]

    def exported(self, files, name):
        """The functions `files` have under a name, their own or another file's passed on with `pub const name = other.name;`."""
        found = [function for function in self.functions[name] if function.file in files and function.container is None]
        for value in [value for file in files for value in file.constant_values(name)]:
            imported = self.imported(Span(value.file, value.start, value.end - 2))
            if imported:
                found += self.exported(imported, value.file.tokens[value.end - 1].text)
        return found

    @functools.cache
    def targets(self, file, name):
        """The functions the call whose name is at `name` can reach, each with how many parameters come before its first argument: 1 for a method's self."""
        count = len(file.inside(name + 1))
        named = self.functions[file.tokens[name].text]
        if file.tokens[name - 1].kind != ".":
            in_reach = [f for f in named if f.file is file] or self.exported([file], file.tokens[name].text)
            return [(f, 0) for f in in_reach if len(f.parameters) == count]
        base = Span(file, file.chain_start(name - 1), name - 1)
        imported = self.imported(base)
        if imported is not None:
            return [(f, 0) for f in self.exported(imported, file.tokens[name].text) if len(f.parameters) == count]
        containers = self.containers_of(base) if base.start < base.end else self.containers_of_literal(file, name)
        return [(f, len(f.parameters) - count) for f in named if len(f.parameters) - count in (0, 1) and (f.container in containers if containers else f.container is not None)]

    def is_field_of(self, container, file, k):
        """Whether the field at `k`, in an initializer or an assignment, is that container's."""
        brace = file.around[k]
        if file.tokens[k - 2].kind not in ("{", ","):
            containers = self.containers_of(Span(file, file.chain_start(k - 1), k - 1))
            return container in containers or not containers
        containers = self.containers_of_literal(file, brace)
        if containers:
            return container in containers
        names = {file.tokens[piece.start + 1].text for piece in file.inside(brace)}
        missing = [field for name, field in container.fields.items() if name not in names and field.default is None]
        return names <= container.fields.keys() and (container.kind == "union" or not missing)

    def containers_of_literal(self, file, brace):
        """The containers a `T{ ... }` is by its type, or a `.{ ... }` by where it's written; empty when neither says."""
        if file.opening.get(brace - 1) in file.containers:  # [_]struct { ... }{ ... }
            return (file.containers[file.opening[brace - 1]],)
        if file.tokens[brace - 1].kind != ".":
            return self.containers_named(Span(file, file.chain_start(brace), brace))
        start = brace - 1
        start -= file.tokens[start - 1].kind == "&"
        before, around = file.tokens[start - 1], file.around[start]
        if before.text == "return" and file.owners[start]:
            return self.containers_named(file.owners[start].returns)
        if before.kind == "=":
            if file.tokens[start - 3].kind != "." or file.tokens[start - 4].kind not in ("{", ","):
                return self.containers_named(Span(file, file.chain_start(start - 1), start - 1))
            holders = self.containers_of_literal(file, around)
            if any(container.kind == "enum" for container in holders):  # an EnumArray, whose names are its enum's tags
                return {container for container in holders if container.kind != "enum"}
            return self.containers_of_field(holders, file.tokens[start - 2].text)
        if before.kind in ("{", ",") and file.tokens[around].kind == "{":
            return self.containers_of_literal(file, around)
        if before.kind in ("(", ",") and file.tokens[around].kind == "(" and file.tokens[around - 1].kind == "ident":
            return self.containers_of_argument(file, around - 1, len(file.split(around + 1, start, ",")))
        return ()

    def containers_of_argument(self, file, name, index):
        """The containers a call's parameter takes; for std's lists and maps, the ones they hold."""
        targets = self.targets(file, name)
        if targets:
            kinds = [function.parameters[index + offset][1] for function, offset in targets]
            return {container for kind in kinds for container in self.containers_named(kind)} or (FOREIGN,)
        start = file.chain_start(name - 1) if file.tokens[name - 1].kind == "." else name
        if start == name - 1:  # .init(.{ ... })
            return self.containers_of_literal(file, name)
        # arena.dupe(Row, &.{ ... }) names the type it takes.
        return self.containers_of(Span(file, start, name - 1)) | self.containers_named(file.inside(name + 1)[0])

    def containers_of(self, span):
        """The containers an expression's value, or a type, can be; empty when that isn't written down. A list of one, a pointer to it and the like count as it."""
        if span not in self.known_containers:
            self.known_containers[span] = frozenset()  # Ends a loop back to the same expression.
            self.known_containers[span] = frozenset(self.find_containers(span))
        return self.known_containers[span]

    def find_containers(self, span):
        branches = self.branches(span)
        if branches is not None:
            return self.containers_of_any(branches)
        brace = span.file.initializer(span)
        file, start, end = span = without_indexing(span if brace is None else Span(span.file, span.start, brace))
        if start >= end:
            return ()
        first, last = file.tokens[start], end - 1
        if first.text == "@This":
            return (file.containers[file.around[start]],) if file.around[start] in file.containers else ()
        if first.text in ("extern", "packed", *CONTAINERS):
            return file.containers_written(start, end)
        if first.kind != "ident" or first.text.startswith("@"):
            return self.containers_named(span)
        if file.chain_start(end) != start:
            return ()
        if file.tokens[last].kind == ")":
            name = file.opening[last] - 1
            targets = self.targets(file, name)
            if targets:
                return {container for function, _ in targets for container in self.containers_returned(function)}
            # A list's or map's item, or a type std was handed, as for std.enums.values(Part).
            return (self.containers_of(Span(file, start, name - 1)) if name > start else set()) | self.containers_named(Span(file, name + 2, last))
        if file.tokens[last].kind != "ident":
            return ()
        name = file.tokens[last].text
        if last > start:
            base = Span(file, start, last - 1)
            imported = self.imported(base)
            if imported is not None:
                return {container for home in imported for container in self.containers_of_constant(home, name)} if imported else (FOREIGN,)
            containers = self.containers_of(base)
            constant = {container for c in containers if c.file for container in self.containers_of_constant(c.file, name)}
            return self.containers_of_field(containers, name) or constant or containers
        kind, where = self.declaration(file, last)
        if kind == "parameter":
            _, start, end = written = where[0].parameters[where[1]][1]
            is_type = [token.text for token in file.tokens[start:end]] == ["type"]
            return {c for named in (self.passed(*where) if is_type else [written]) for c in self.containers_named(named)}
        if kind == "variable":
            declared = file.statement(where)
            equals = file.find(where, declared.end, "=")
            return self.containers_named(Span(file, where + 2, equals)) if equals > where + 1 else self.containers_of(Span(file, equals + 1, declared.end))
        if kind == "capture":
            bar = file.capture_bar(where)
            if file.tokens[bar - 1].kind == "=>":
                return {container for union, tag in self.payloads(file, bar - 1) for container in self.containers_of_field([union], tag)}
            return self.containers_of_any(self.captured(file, where))
        if name in file.imports:
            return (FOREIGN,)
        return self.containers_of_constant(file, name)

    def containers_of_any(self, spans):
        return {container for span in spans for container in self.containers_of(span)}

    def containers_of_field(self, containers, name):
        types = [c.fields[name].type for c in containers if name in c.fields]
        return {container for kind in types if kind for container in self.containers_named(kind)}

    def containers_of_constant(self, file, name):
        return {container for kind, value in file.constants.get(name, ()) for container in (self.containers_named(kind) if kind else self.containers_of(value))}

    def containers_returned(self, function):
        """For a function returning `type`, the types it returns."""
        returns_type = function.file.tokens[function.returns.start].text == "type"
        return self.containers_of_any(function.returned()) if returns_type else self.containers_named(function.returns)

    def containers_named(self, kind):
        """The containers named in a type, e.g. both of `std.EnumArray(Part, Row)`."""
        file, start, end = kind
        found = set()
        for k in range(start, end):
            if file.tokens[k].kind != "ident" or file.tokens[k].text.startswith("@") or file.tokens[k - 1].kind == ".":
                continue
            if file.tokens[k].text in CONTAINERS:
                return found.union(file.containers_written(k, end))
            stop = k + 1
            while stop < end and file.tokens[stop].kind in (".", "("):
                stop = file.closing.get(stop, stop + 1) + 1
            found |= self.containers_of(Span(file, k, min(stop, end)))
        return found

    def constant_text(self, span):
        """What an expression spells at compile time: a literal, a number, a constant holding one, or a join or comptimePrint of those; None for anything else."""
        file, start, end = span
        if start >= end:
            return None
        pieces = file.split(start, end, "++")
        if len(pieces) > 1:
            texts = [self.constant_text(piece) for piece in pieces]
            return None if None in texts else "".join(texts)
        last = file.tokens[end - 1]
        if end - start == 1 and last.kind in ("string", "number"):
            return last.text
        if last.kind == "ident":
            homes = [file] if end - start == 1 else self.imported(Span(file, start, end - 2)) or []
            values = [value for home in homes for value in home.constant_values(last.text)]
            return self.constant_text(values[0]) if len(values) == 1 else None
        if last.kind == ")" and file.tokens[file.opening[end - 1] - 1].text == "comptimePrint":
            template, arguments = file.inside(file.opening[end - 1])
            values = [self.constant_text(piece) for piece in file.inside(arguments.start + 1)]
            text = self.constant_text(template)
            if text is not None and None not in values:
                return re.sub(r"\{[ds]?\}", lambda _: values.pop(0) if values else "", text)
        return None
