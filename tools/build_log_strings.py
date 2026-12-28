#!/usr/bin/env python3
"""Rebuild src/chatlog/log_strings.zig from the localization tables in an EVE install, after a game update changes its wording.

Usage: python tools/build_log_strings.py [EVE folder]

The folder defaults to C:\\CCP\\EVE Online, and must hold tq/resfileindex.txt and ResFiles/. Run it by hand: the build
never needs EVE installed. Each table is a pickle of plain data, read with an unpickler that refuses anything else.
"""
import io
import pathlib
import pickle
import re
import sys

DEFAULT_FOLDER = pathlib.Path(r"C:\CCP\EVE Online")
OUTPUT = pathlib.Path(__file__).resolve().parents[1] / "src" / "chatlog" / "log_strings.zig"
# The languages a Tranquility client can be set to, English first so its strings are tried first.
LANGUAGES = ["en-us", "de", "es", "fr", "ja", "ko", "ru", "zh"]
PLACEHOLDER = re.compile(r"\{[^{}]*\}")

# Plain strings: (constant, doc comment, message IDs).
WORDS = [
    ("LISTENER_LABELS", "A gamelog header's label before the character's name, e.g. \"Listener\".", [59426]),
    ("SYSTEM_SPEAKERS", "Who EVE's own chat lines come from, e.g. \"EVE System\".", [239090]),
]
# Sentences: (constant, doc comment, message IDs, the placeholder to capture).
SENTENCES = [
    ("LOCAL_CHANGES", "The Local channel's line on entering a system; captures \"Local : Jita\".", [247444], "{channelName}"),
    ("JUMPS", "A gamelog's stargate jump; captures the destination.", [239314], "{[location]system.name}"),
    ("UNDOCKS", "A gamelog's undock; captures the system.", [238851], "{[location]toSystem.name}"),
    ("CONDUITS", "A gamelog's conduit jump, by its activator or a passenger; captures the destination.", [583382, 583383], "{[location]toSolarsystemID.name}"),
]
# Prefixes the game writes a sentence's subject after, matched as a template capturing the rest: by constant, message IDs.
# Japanese and Korean Local changes read "変更後のチャンネル名 : ローカル : ジタ", from this rather than the sentence above.
PREFIXES = {"LOCAL_CHANGES": [246577]}
# Patterns for the lines hand-written rules read in English, so only for the other languages: (constant, doc comment,
# message IDs, the role of each placeholder that matters, by its variable name); other placeholders match anything.
PATTERNS = [
    ("FLEET_INVITES", "A fleet invite; source is who sent it.", [259613, 259615, 260379], {"name": "source"}),
    ("FLEET_FOLLOWS", "Warping with the fleet; source is the leader.", [259617], {"leader": "source"}),
    ("FLEET_REGROUPS", "Regrouping to the fleet; source is the leader.", [259616], {"leader": "source"}),
    ("FLEET_DISBANDS", "The fleet disbanding.", [1008510, 1008511], {}),
    ("CLONE_JUMPS", "A clone jump starting.", [636240], {}),
    ("COMPRESSIONS", "Ore compressed; source is the ore, target the result.", [595773, 595774], {"sourceTypeID.name": "source", "outputQuantity": "target", "outputTypeID.name": "target"}),
    ("ASTEROIDS_DEPLETED", "A miner stopping on an empty asteroid; source is the module.", [259462], {"modulename": "source"}),
    ("CARGO_FULL", "A miner stopping on a full hold; source is the module.", [259434], {"modulename": "source"}),
    ("PULSE_DECLOAKS", "A cloak dropped by a pulse; source is what sent it.", [581232, 581395], {"emitterTypeID.name": "source", "trapTypeID.name": "source"}),
    ("PROXIMITY_DECLOAKS", "A cloak dropped by something nearby; source is what.", [581396, 581419], {"proximityTypeID.name": "source"}),
    ("CLOAK_FAILURES", "A cloak that can't activate this close to something.", [260140], {}),
    ("CRYSTALS_BROKEN", "A module stopping as its crystal breaks; source is the module, target the crystal.", [259420, 259684], {"module.name": "source", "type.name": "target"}),
    ("MINING_RANGES", "A miner stopping as its ship drifts out of range; source is the module.", [259422], {"module.name": "source"}),
    ("MODULES_OUT_OF_CHARGES", "A module out of charges; source is the module.", [259200], {"launcher": "source"}),
    ("CAPACITOR_SHORTFALLS", "Too little capacitor for a module or a jump; source is the module.", [259233, 259415], {"effectname": "source"}),
    ("ANSIBLEX_SHORTFALLS", "An Ansiblex gate with too little capacitor of its own to jump you.", [1051773], {}),
    ("FUEL_SHORTAGES", "Too little fuel for a module or a jump; source is the module, target the fuel.", [259407, 259417, 259419, 257973], {"fueled": "source", "fuel": "target", "typeName.name": "target"}),
    ("SELF_DESTRUCTS", "Your own ship's self-destruct starting.", [257708], {}),
    ("SELF_DESTRUCT_ABORTS", "Your own ship's self-destruct aborted.", [258024], {}),
    ("DOCKING_REFUSALS", "An action refused while docking.", [258735], {}),
    ("WAYPOINTS_REACHED", "The autopilot reaching its waypoint.", [260333, 504759], {}),
    ("AUTOPILOT_APPROACHES", "The autopilot approaching its target.", [260329], {}),
    ("JUMP_RANGES", "Too far from a stargate to jump.", [259222], {}),
    ("WARP_PATH_BUBBLES", "A warp refused as something lies across its path; source is what.", [256744], {"object": "source"}),
    ("WARP_BUBBLES", "Held in a warp disruption zone; source is what holds you.", [258023, 258928], {"pilot.nameWithPossessive": "source", "pilot.genitiveName": "source", "pilot.name": "source", "ship.name": "source", "object": "source"}),
    ("AGGRESSION_JUMPS", "A stargate refusing a jump after aggression.", [260097], {}),
    ("CLOAKED_WARPS", "A warp refused while cloaked.", [260058], {}),
    ("WARP_SCRAMBLES", "A warp scramble aimed at you; source is who.", [258954], {"attacker": "source"}),
    ("WARP_DISRUPTIONS", "A warp disruption aimed at you; source is who.", [519384], {"attacker": "source"}),
    ("JAMS", "An ECM jam on you; source is who, target the module.", [517846], {"specialObject": "source", "type.name": "target"}),
    ("TARGET_LOCKS_BROKEN", "A burst jammer breaking your locks; source is who, target the module.", [517443, 517456, 517493], {"owner.name": "source", "owner.namet": "source", "specialObject": "source", "type.name": "target"}),
    ("CONVERSATION_INVITES", "An invite to a conversation; source is who sent it.", [78278], {"inviter.name": "source"}),
    ("COMBAT_MISSES", "A shot missing you; source is the shooter, target the weapon when it's named.", [285202, 285203], {"source": "source", "owner": "source", "weapon.name": "target"}),
    ("OUTGOING_MISSES", "Your own shot missing; source is the weapon.", [285201, 285200], {"weapon.name": "source"}),
    ("MINING_YIELDS", "A mining cycle's yield; source is the ore.", [1019582, 530055], {"amount": "amount", "oreTypeID.name": "source"}),
    ("MINING_CRITICALS", "A critical mining success's extra yield; source is the ore.", [1019592], {"amount": "amount", "oreTypeID.name": "source"}),
    ("MINING_RESIDUES", "Ore lost as residue, which the player doesn't gain.", [517487, 1032435], {}),
]
# Placeholders that only add markup, which the log's lines have stripped.
FORMATTING = re.compile(r"(Color|Font|^fontMarkUpStart|^fontMarkUpEnd|^extraNameText)$")
# Markup and where a pattern stops: a placeholder's variable name, a tag, and the start of a sentence's fine print.
VARIABLE = re.compile(r"^\{(?:\[[^\]]*\])?\s*([^,}\s-]*)")
TAG = re.compile(r"<[^>]*>")
FINE_PRINT = re.compile(r"<br>|\r|\n")


class DataOnly(pickle.Unpickler):
    def find_class(self, module, name):
        raise pickle.UnpicklingError(f"refusing {module}.{name}: the tables hold plain data only")


def resource_paths(folder):
    paths = {}
    index = folder / "tq" / "resfileindex.txt"
    for line in index.read_text(encoding="utf-8").splitlines():
        resource, stored = line.split(",")[:2]
        paths[resource] = folder / "ResFiles" / stored
    return paths


def load_table(paths, language):
    data = DataOnly(io.BytesIO(paths[f"res:/localizationfsd/localization_fsd_{language}.pickle"].read_bytes())).load()
    messages = data[1]
    return {message_id: entry[0] for message_id, entry in messages.items()}


def unique(values):
    seen = []
    for value in values:
        if value not in seen:
            seen.append(value)
    return seen


def template(sentence, wanted):
    """Splits a sentence around `wanted` into start, before, after and end; the other placeholders match anything."""
    literals = PLACEHOLDER.split(sentence)
    placeholders = PLACEHOLDER.findall(sentence)
    if placeholders.count(wanted) != 1:
        raise ValueError(f"{sentence!r} doesn't hold {wanted} exactly once")
    position = placeholders.index(wanted)
    before = literals[position] if position > 0 else None
    after = literals[position + 1] if position + 1 < len(placeholders) else None
    if before == "" or after == "":
        raise ValueError(f"{sentence!r} puts another placeholder right beside {wanted}")
    return literals[0], before, after, literals[-1]


def variable(placeholder):
    return VARIABLE.match(placeholder).group(1)


def merged_role(first, second, sentence):
    if first == second or second == "other":
        return first
    if first == "other":
        return second
    raise ValueError(f"{sentence!r} puts its {first} right beside its {second}")


def pattern(sentence, roles):
    """Splits a sentence, with its markup and fine print removed, into the literal text around the placeholders and each one's role."""
    text = FINE_PRINT.split(sentence.strip())[0]
    literals, slots = [""], []
    for piece in re.split(r"(\{[^{}]*\})", text):
        if not PLACEHOLDER.fullmatch(piece):
            literals[-1] += TAG.sub("", piece)
            continue
        name = variable(piece)
        if FORMATTING.search(name):
            continue
        role = roles.get(name, "other")
        if slots and literals[-1] == "":
            slots[-1] = merged_role(slots[-1], role, sentence)
        else:
            slots.append(role)
            literals.append("")
    literals[0] = literals[0].lstrip()
    literals[-1] = literals[-1].rstrip()
    if len("".join(literals)) < 3:
        raise ValueError(f"{sentence!r} has too little fixed text to match safely")
    return tuple(literals), tuple(slots)


def zig_string(text):
    if any(ord(character) < 0x20 for character in text):
        raise ValueError(f"{text!r} holds a control character")
    return '"' + text.replace("\\", "\\\\").replace('"', '\\"') + '"'


def zig_optional(text):
    return "null" if text is None else zig_string(text)


def render(tables):
    out = [
        "//! EVE's log wording in every client language, from the game's localization tables; generated by tools/build_log_strings.py, so rerun it rather than editing.",
        'const log_template = @import("log_template.zig");',
        "",
        "const Pattern = log_template.Pattern;",
        "const Template = log_template.Template;",
        "",
    ]
    for name, doc, message_ids in WORDS:
        values = unique(tables[language][message_id] for message_id in message_ids for language in LANGUAGES)
        out.append(f"/// {doc}")
        out.append(f"pub const {name} = [_][]const u8{{")
        out.extend(f"    {zig_string(value)}," for value in values)
        out.append("};")
        out.append("")
    for name, doc, message_ids, wanted in SENTENCES:
        templates = unique(template(tables[language][message_id], wanted) for message_id in message_ids for language in LANGUAGES)
        prefixes = [(tables[language][message_id].strip(), None, None, "") for message_id in PREFIXES.get(name, []) for language in LANGUAGES]
        templates = unique(templates + prefixes)
        out.append(f"/// {doc}")
        out.append(f"pub const {name} = [_]Template{{")
        for start, before, after, end in templates:
            out.append(f"    .{{ .start = {zig_string(start)}, .before = {zig_optional(before)}, .after = {zig_optional(after)}, .end = {zig_string(end)} }},")
        out.append("};")
        out.append("")
    for name, doc, message_ids, roles in PATTERNS:
        patterns = unique(pattern(tables[language][message_id], roles) for message_id in message_ids for language in LANGUAGES[1:])
        out.append(f"/// {doc}")
        out.append(f"pub const {name} = [_]Pattern{{")
        for literals, slots in patterns:
            literal_list = zig_list(zig_string(literal) for literal in literals)
            slot_list = zig_list(f".{slot}" for slot in slots)
            out.append(f"    .{{ .literals = &{literal_list}, .slots = &{slot_list} }},")
        out.append("};")
        out.append("")
    return "\n".join(out).rstrip("\n") + "\n"


def zig_list(items):
    """An anonymous list literal spaced as zig fmt leaves it: none inside for one item or none."""
    items = list(items)
    if len(items) <= 1:
        return ".{" + "".join(items) + "}"
    return ".{ " + ", ".join(items) + " }"


def main():
    folder = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else DEFAULT_FOLDER
    paths = resource_paths(folder)
    tables = {language: load_table(paths, language) for language in LANGUAGES}
    OUTPUT.write_text(render(tables), encoding="utf-8", newline="\n")
    print(f"Wrote {OUTPUT}")


if __name__ == "__main__":
    main()
