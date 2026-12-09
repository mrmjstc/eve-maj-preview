"""Lists every setting in src/config/ and which end-to-end tests prove it.

Usage: python tools/ui_tests/coverage.py [--all]

A setting is `Struct.key`, its field's JSON key, read from the Zig source by following Config's and
Global's fields; a field of a generated type (`style: TextStyle(...)`) is `Struct.field.key`, so each
text's style counts apart. Alert types are `Kind.X`. Tests claim settings with @covers. Without --all,
only structs with untested settings are listed.
"""

import importlib
import re
import sys
from pathlib import Path

HERE = Path(__file__).parent
REPO = HERE.parents[1]
CONFIG_DIR = REPO / "src" / "config"
NOTIFICATION_FILE = REPO / "src" / "notifications" / "notification.zig"

ROOTS = ("Config", "Global")
# Types saved as one value, though declared as structs.
VALUE_TYPES = {"KeyList", "Argb", "Position", "WindowSize"}
# Runtime bookkeeping, not settings.
SKIPPED_FIELDS = {"allocator", "profileName", "app", "formatVersion", "id", "loadReport", "lastUsedProfile",
                  "orePricesFetchedAtSeconds", "evestarsTokenProtected", "dialogX", "dialogY",
                  "lastSeenVersion", "lastSeenChanges", "lastAutoUpdateVersion"}

# Settings with nothing an end-to-end test can observe, or deliberately left manual; each with why.
NOT_TESTED = {
    "WindowFilter.name": "a label in the dialog only",
    "HotkeyGroup.name": "covered through showBadge and group links",
    "Global.runOnStartup": "writes the real Run registry key",
    "Global.autoRegisterProtocol": "writes the real protocol registration",
    "Global.disableUpdateChecks": "network",
    "Global.autoUpdate": "network",
    "Global.updateChannel": "network",
    "Global.orePriceRefresh": "network",
    "Global.evestarsEnabled": "network",
    "Global.evestarsToken": "network",
    "Global.alwaysOnTop": "the config dialog's own window",
    "Global.advancedMode": "the config dialog only",
    "Timer.scanIntervalMs": "tick timing only; new windows are found by a once-a-second scan regardless",
    "Character.name": "the key every other character setting is found by",
    "Character.windowSize": "only for the config dialog's preview",
    "ThumbnailSpace.name": "a label in the dialog only",
    "Interaction.animationStyle": "turns Windows' animation off only for the instant of each call; restoring it is tested",    "Kind.Generic": "only the config dialog's Test button raises it",
    "Alert.soundVolume": "audio output",
    "Notifications.ttsVolume": "audio output",
    "Notifications.ttsRate": "audio output",
    "Notifications.ttsMaxWaiting": "audio output",
    "Notifications.ttsSpeakCharacterName": "the spoken words, which aren't recorded",
    "Notifications.ttsUseDisplayName": "the spoken words, which aren't recorded",
    "Chatlog.idlePollThreshold": "poll backoff on quiet logs; timing only",
    "Chatlog.maxPollMultiplier": "poll backoff on quiet logs; timing only",
    "ChatAlert.name": "a label in the dialog only",
    "PingText.shown": "needs a client connected to a game server",
    "PingText.color": "needs a client connected to a game server",
    "PingText.style.bgColor": "needs a client connected to a game server",
    "PingText.style.bgCornerRadius": "needs a client connected to a game server",
    "PingText.style.fontSize": "needs a client connected to a game server",
    "PingText.style.fontName": "needs a client connected to a game server",
    "PingText.style.fontWeight": "needs a client connected to a game server",
    "PingText.style.position": "needs a client connected to a game server",
    "PingText.style.offsetX": "needs a client connected to a game server",
    "PingText.style.offsetY": "needs a client connected to a game server",
    "Ping.updateIntervalMs": "needs a client connected to a game server",
    "SystemNameText.connectionJumps": "drawn into the connection map's image only",
    "SystemNameText.showConnectionIntel": "drawn into the connection map's image only",
    "Global.language": "words only the config dialog and the drag hint draw, neither recorded",
    "UrlHotkey.uploadClipboard": "network",
    "Intel.shrinkSec": "drawn into the map's image only",
    "Intel.showClear": "drawn into the map's image only",
    "MapPanel.showIntel": "the pins are drawn into the map's image only",
    "MapPanel.liveStats": "network",
    "MapPanel.trafficSpan": "network",
    "MapPanel.showStorms": "network",
    "MapPanel.showIncursions": "network",
    "MapPanel.showSovTimers": "network",
    "MapPanel.showWormholes": "network",
    "MapPanel.showAnsiblex": "network",
    "MapPanel.showKills": "network",
    "MapPanel.killLifetimeMin": "network",
    "MapPanel.routePreference": "routes are sent to the game through ESI",
    "MapPanel.routeEveryWaypoint": "routes are sent to the game through ESI",
    "MapPanel.routeAnsiblex": "network",
    "MapPanel.routeAvoidZone1": "network",
    "MapPanel.routeAvoidZone2": "network",
    "MapPanel.routeAvoidZone3": "network",
    "MapPanel.routeAvoidZone4": "network",
    "MapPanel.routeAvoidZone5": "network",
}


def parse_structs() -> dict[str, list[tuple[str, str]]]:
    """Struct name to its (field, type) pairs, across src/config/."""
    structs: dict[str, list[tuple[str, str]]] = {}
    for path in [CONFIG_DIR.with_suffix(".zig"), *CONFIG_DIR.glob("*.zig")]:
        source = path.read_text(encoding="utf-8")
        # Top-level, multi-line declarations only: a nested or one-line one would run on to a later closing brace.
        for match in re.finditer(r"^pub const (\w+) = struct \{\n(.*?)\n\};", source, re.S | re.M):
            fields = re.findall(r"^    ([a-zA-Z]\w*): ([^=\n]+?)\s*(?:=|,)", match.group(2), re.M)
            structs.setdefault(match.group(1), []).extend(fields)
    return structs


def parse_generics() -> dict[str, list[tuple[str, str]]]:
    """Function returning a struct type to that struct's (field, type) pairs, across src/config/."""
    generics: dict[str, list[tuple[str, str]]] = {}
    for path in [CONFIG_DIR.with_suffix(".zig"), *CONFIG_DIR.glob("*.zig")]:
        source = path.read_text(encoding="utf-8")
        for match in re.finditer(r"^pub fn (\w+)\([^)]*\) type \{\n    return struct \{\n(.*?)\n    \};", source, re.S | re.M):
            generics[match.group(1)] = re.findall(r"^        ([a-zA-Z]\w*): ([^=\n]+?)\s*(?:=|,)", match.group(2), re.M)
    return generics


def json_name(field: str) -> str:
    """The field's JSON key, as wire.zig's jsonName saves it."""
    first, *rest = field.split("_")
    return first + "".join(word[:1].upper() + word[1:] for word in rest)


def notification_types() -> list[str]:
    """Each alert type's saved name, as wire.zig's jsonTag spells its tag."""
    source = NOTIFICATION_FILE.read_text(encoding="utf-8")
    body = re.search(r"pub const Kind = enum[^{]*\{(.*?)\n\s*(?:pub fn|\};)", source, re.S).group(1)
    tags = re.findall(r"^\s+([a-z]\w*),", body, re.M)
    return ["".join(word[:1].upper() + word[1:] for word in tag.split("_")) for tag in tags]


def settings() -> dict[str, list[str]]:
    """Struct name to its setting fields, for every struct reachable from ROOTS."""
    structs = parse_structs()
    generics = parse_generics()
    found: dict[str, list[str]] = {}
    pending = [(name, structs.get(name, [])) for name in ROOTS]
    while pending:
        name, fields = pending.pop()
        if name in found:
            continue
        found[name] = []
        for field, type_text in fields:
            if json_name(field) in SKIPPED_FIELDS:
                continue
            generic = re.match(r"(\w+)\(", type_text)
            if generic and generic.group(1) in generics:
                pending.append((f"{name}.{json_name(field)}", generics[generic.group(1)]))
                continue
            nested = [t for t in re.findall(r"\w+", type_text) if t in structs and t not in VALUE_TYPES]
            if "Alerts" in nested:
                pending.append(("Alert", structs["Alert"]))
            elif nested:
                pending.extend((n, structs[n]) for n in nested)
            else:
                found[name].append(json_name(field))
    found["Kind"] = notification_types()
    return {name: fields for name, fields in found.items() if fields}


def claimed() -> dict[str, list[str]]:
    """Setting to the tests that claim it."""
    sys.path.insert(0, str(HERE))
    sys.path.insert(0, str(HERE / "tests"))
    claims: dict[str, list[str]] = {}
    for path in sorted((HERE / "tests").glob("test_*.py")):
        module = importlib.import_module(path.stem)
        for name, test in vars(module).items():
            for key in getattr(test, "covers", ()):
                claims.setdefault(key, []).append(f"{path.stem}.{name}")
    return claims


def main(show_all: bool) -> int:
    all_settings = settings()
    claims = claimed()
    known = {f"{struct}.{field}" for struct, fields in all_settings.items() for field in fields}
    unknown = sorted(set(claims) - known)

    total = covered = manual = 0
    for struct in sorted(all_settings):
        fields = all_settings[struct]
        keys = [f"{struct}.{field}" for field in fields]
        tested = [k for k in keys if k in claims]
        skipped = [k for k in keys if k in NOT_TESTED and k not in claims]
        untested = [k for k in keys if k not in claims and k not in NOT_TESTED]
        total += len(keys)
        covered += len(tested)
        manual += len(skipped)
        if untested or show_all:
            print(f"{struct}: {len(tested)}/{len(keys)} tested")
            for key in untested:
                print(f"    untested  {key.split('.', 1)[1]}")
            if show_all:
                for key in skipped:
                    print(f"    manual    {key.split('.', 1)[1]}  ({NOT_TESTED[key]})")
    print(f"\n{covered}/{total} settings tested, {manual} manual or not observable, {total - covered - manual} untested")
    if unknown:
        print("\n@covers names that match no setting (typo or a renamed field):")
        for key in unknown:
            print(f"    {key}  ({', '.join(claims[key])})")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main("--all" in sys.argv[1:]))
