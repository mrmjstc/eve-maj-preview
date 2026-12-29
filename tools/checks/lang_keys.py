"""Checks src/lang/en.json against the text the code shows, and each language file against en.json.

Usage, from the repo root:
    python tools/checks/lang_keys.py [--advisory]

English text is the key: lang.text("Save") looks "Save" up in the chosen language's file, and a string
missing there shows in English. Errors make the exit code 1. A deliberate exception goes in
tools/checks/allow/lang_keys.txt as `<rule> <text>  # reason`, where <text> is the whole text, or
`<path under src/>:<name>` for all of what that constant, function, enum or field there holds.
An entry that no longer matches anything is an error too.

Rules:
    missing-key     text the code translates that en.json lacks, so no language can translate it
    unused-key      an en.json key that nothing in the code translates
    untranslated    an en.json key a language file lacks
    raw-text        text written and drawn in the settings window or a menu that never goes through lang.text; an advisory when it's written elsewhere in src/

Text is followed from lang.text, lang.format and lang.write back to where it's written (see text_flow.py), so
a table needs no registering: its text is checked as soon as something translates what comes out of it. Any of
these will do, in any file, with the table read as KEYS[i].name, by a loop, by .get() or through a function:

    const KEYS = [_]Key{ .{ .code = VK_SPACE, .name = "Space" } };          a struct's field, or .{ VK_SPACE, "Space" }
    const LABELS: std.EnumArray(Part, []const u8) = .init(.{ .panel = "Panel" });
    fn label(self: Part) []const u8 { return switch (self) { .panel => "Panel" }; }

Every text in such a table needs a key. A struct's field is followed in all of its tables at once, so keep names
that are never translated in a table whose rows are of another type, or allow that table by its name.
Text made at run time isn't seen, and its key counts as unused: translate a whole string with {placeholders}.

Told apart without an exception: text without a word in it (a number, URL or path), and what a preview draws as
an example, which is written in a constant or field whose name starts with "sample". Panels, thumbnails and
alerts draw in English only, so their text is checked only once something translates it.
"""
import argparse
import json
import os
import re
import sys

from shared import SRC, Finding, allowlist, read_text, report, stale_allowlist, zig_files
from text_flow import Flow, Literal

LANG = os.path.join(SRC, "lang")
TRANSLATORS = "lang/"  # its functions translate their `english` parameter
LABELS = "dialog/knots/labels.zig"
# Where the settings window, the drag hints and the tray's and taskbar button's menus are drawn, and what draws their text.
UI_FILES = ("dialog/", "drag/", "tray/", "control/taskbar_menu.zig")
DRAWN_FIELDS = ("content", "label", "labels", "placeholder", "title")
DRAWING_CALLS = ("notify", "setAccessibilityName", "showError")
WORDLESS = re.compile(r"(https?://)?[\w-]+(\.[\w-]+)+(/\S*)?|[A-Z]:\\\S*")  # a URL or a Windows path
KEY = re.compile(r'\s*("(?:\\.|[^"\\])*"):')


def translated_text(flow):
    """Every literal that reaches an `english` parameter in src/lang/."""
    functions = [f for path, file in flow.files.items() if path.startswith(TRANSLATORS) for f in file.functions]
    parameters = [(f, index) for f in functions for index, (name, _) in enumerate(f.parameters) if name == "english"]
    return flow.literals(span for f, index in parameters for span in flow.parameter_sources(f, index))


def dropdown_labels(flow):
    """The words labels.zig's enumLabels makes of an enum's tags, for each enum a dropdown edits."""
    strings = [t.text for value in flow.files[LABELS].constant_values("OVERRIDES") for t in value.file.tokens[value.start:value.end] if t.kind == "string"]
    overrides = dict(zip(strings[::2], strings[1::2]))
    enums = set()
    for file, call in flow.calls["enumLabels"]:
        dropdown = file.owners[call]
        index = [name for name, _ in dropdown.parameters].index("field")
        for setting in flow.literals(flow.parameter_sources(dropdown, index)):
            enums |= {c for c in flow.containers_of_field(flow.holders[setting.text], setting.text) if c.kind == "enum"}
    labels = set()
    for enum in enums:
        name = enum.file.names_around(enum.brace)[0]
        for tag, field in enum.fields.items():
            saved = saved_tag(enum, tag)
            labels.add(Literal(overrides.get(f"{name}.{saved}", spell_out(saved)), enum.file, field.at))
    return labels


def saved_tag(enum, tag):
    """wire.jsonTag: a tag saves in TitleCase ("top_left" -> "TopLeft") unless its enum declares saves_tags_verbatim."""
    body = enum.file.tokens[enum.brace:enum.file.closing[enum.brace]]
    if any(token.text == "saves_tags_verbatim" for token in body):
        return tag
    return "".join(word[:1].upper() + word[1:] for word in tag.split("_"))


def spell_out(tag):
    """labels.zig's spellOut: "TopLeft" -> "Top Left", "EVEFocus" -> "EVE Focus", "next_profile" -> "Next profile"."""
    out = tag[0].upper()
    for i in range(1, len(tag)):
        c, previous = tag[i], tag[i - 1]
        starts_word = previous.islower() or (previous.isupper() and i + 1 < len(tag) and tag[i + 1].islower())
        if c == "_":
            out += " "
        elif c.isupper() and starts_word:
            out += " " + c
        else:
            out += c
    return out


def drawn_text(flow):
    """Every literal the UI files draw without translating it."""
    drawn = [value for name in DRAWN_FIELDS for file, _, value in flow.gifts[name] if file.path.startswith(UI_FILES)]
    drawn += [argument for name in DRAWING_CALLS for file, call in flow.calls[name] if file.path.startswith(UI_FILES) for argument in file.inside(call + 1)]
    return flow.literals(drawn)


def has_words(text):
    return any(c.isalpha() for c in re.sub(r"\{\w*\}", "", text)) and not WORDLESS.fullmatch(text)


def is_sample(literal):
    return any(name.lower().startswith("sample") for name in literal.file.names_around(literal.at))


def english_keys():
    """en.json's keys and the line each is on."""
    lines = enumerate(read_text(os.path.join(LANG, "en.json")).splitlines(), 1)
    return {json.loads(key.group(1)): number for number, line in lines if (key := KEY.match(line))}


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--advisory", action="store_true", help="also report heuristics a reviewer has to judge")
    args = parser.parse_args()

    # What labels.zig derives from an enum's tags is spelled out by dropdown_labels instead.
    flow = Flow(zig_files(), translators=(TRANSLATORS, LABELS))
    translated = translated_text(flow) | dropdown_labels(flow)
    english = english_keys()
    allowed, used, kept = [entry.split(" ", 1) for entry in allowlist("lang_keys")], set(), []

    def add(rule, location, message, names, is_advisory=False):
        """`names` are what an allowlist entry can call it by."""
        entries = [f"{r} {name}" for r, name in allowed if r == rule and name in names]
        used.update(entries)
        if not entries:
            kept.append(Finding(location, rule, message, is_advisory))

    def add_literal(rule, literal, message, is_advisory=False):
        names = [f"{literal.file.path}:{name}" for name in literal.file.names_around(literal.at)]
        add(rule, literal.location(), f"'{literal.text}' {message}", [literal.text, *names], is_advisory)

    for literal in sorted(translated, key=lambda t: (t.file.path, t.at)):
        if literal.text not in english and has_words(literal.text):
            add_literal("missing-key", literal, "is translated but missing from en.json")

    produced = {literal.text for literal in translated}
    for key, line in english.items():
        if key not in produced:
            add("unused-key", f"src/lang/en.json:{line}", f"'{key}' is translated nowhere in src/", [key])

    catalogs = {n[:-5]: json.loads(read_text(os.path.join(LANG, n))) for n in sorted(os.listdir(LANG)) if n.endswith(".json") and n != "en.json"}
    for key, line in english.items():
        lacking = [language for language, catalog in catalogs.items() if key not in catalog]
        if lacking:
            add("untranslated", f"src/lang/en.json:{line}", f"'{key}' has no translation in {', '.join(lacking)}", [key])

    for literal in sorted(drawn_text(flow) - translated, key=lambda t: (t.file.path, t.at)):
        if has_words(literal.text) and not is_sample(literal):
            add_literal("raw-text", literal, "is drawn without lang.text", not literal.file.path.startswith(UI_FILES))

    kept += stale_allowlist("lang_keys", used)
    return report(kept, args.advisory)


if __name__ == "__main__":
    sys.exit(main())
