"""What the benchmark knows about each preview tool: where it keeps settings, and how to turn its log reading on or off.

A tool that isn't listed still runs, on its own defaults only. To add one, write its two functions and a TOOLS entry.
"""

import json
import os
from dataclasses import dataclass
from pathlib import Path
from typing import Callable

DEFAULT, LOGS_ON, LOGS_OFF = "default", "logs-on", "logs-off"
APPDATA = Path(os.environ.get("APPDATA", ""))
LOCALAPPDATA = Path(os.environ.get("LOCALAPPDATA", ""))


@dataclass(frozen=True)
class Context:
    """One run: `folder` is the tool's own temporary copy, `logs` is EVE's logs folder."""
    folder: Path
    logs: Path
    setup: str


def nothing(_context: Context):
    pass


@dataclass(frozen=True)
class Tool:
    name: str
    exe: str
    # What the tool does with EVE's logs on its own defaults: LOGS_ON or LOGS_OFF, or empty when it never reads them.
    default_logs: str = ""
    # Every folder outside its own that the tool saves settings in. The benchmark won't start while one exists.
    settings: tuple[Path, ...] = ()
    # Runs before the first launch: skips wizards and update checks.
    prepare: Callable[[Context], None] = nothing
    # Runs after the first launch has saved the tool's settings: changes them for the setup.
    configure: Callable[[Context], None] = nothing
    environment: Callable[[Context], dict[str, str]] = lambda _context: {}
    # The major versions this entry covers, first and last, for tools whose exes share a name.
    versions: tuple[int, int] = (0, 999)
    # Titles of notices to close, which are shown only because the benchmark closed the tool before.
    notices: tuple[str, ...] = ()

    @property
    def setups(self) -> tuple[str, ...]:
        """The setups that differ: the default is one of the other two."""
        if not self.default_logs:
            return (DEFAULT,)
        return DEFAULT, LOGS_OFF if self.default_logs == LOGS_ON else LOGS_ON

    def resolve(self, setup: str) -> str | None:
        """The setup to run for the one asked for; None when the tool doesn't have it."""
        if setup == self.default_logs:
            return DEFAULT
        return setup if setup in self.setups else None

    def describe(self, setup: str) -> str:
        words = {LOGS_ON: "logs on", LOGS_OFF: "logs off"}
        if setup != DEFAULT:
            return words.get(setup, setup)
        return f"{words[self.default_logs]} (default)" if self.default_logs else "default"


def read_json(path: Path) -> dict:
    return json.loads(path.read_text(encoding="utf-8-sig"))


def write_json(path: Path, value: dict):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value, indent=2), encoding="utf-8")


def set_ini_value(text: str, section: str, key: str, value: str) -> str:
    """Sets `key` in `[section]`, adding either where missing."""
    lines = text.splitlines()
    header = f"[{section}]"
    if header not in lines:
        return "\n".join([*lines, "", header, f"{key}={value}"]) + "\n"
    start = lines.index(header) + 1
    end = next((index for index in range(start, len(lines)) if lines[index].startswith("[")), len(lines))
    for index in range(start, end):
        if lines[index].split("=", 1)[0].strip() == key:
            lines[index] = f"{key}={value}"
            return "\n".join(lines) + "\n"
    lines.insert(end, f"{key}={value}")
    return "\n".join(lines) + "\n"


def prepare_eve_maj(context: Context):
    settings = {"autoRegisterProtocol": False, "disableUpdateChecks": True, "runOnStartup": False}
    if context.setup == LOGS_ON:
        settings["chatlog"] = {"enabled": True, "chatlogDir": str(context.logs / "Chatlogs"), "gamelogDir": str(context.logs / "Gamelogs")}
    write_json(context.folder / "profiles" / "global.settings.json", settings)


def configure_eve_maj(context: Context):
    if context.setup != LOGS_ON:
        return
    path = context.folder / "profiles" / "default.json"
    profile = read_json(path)
    profile["thumbnail"]["systemNameText"]["shown"] = True
    write_json(path, profile)


def configure_eve_o(context: Context):
    if context.setup != LOGS_ON:
        return
    path = context.folder / "EVE-O Preview.settings.json"
    settings = read_json(path) if path.exists() else {}
    settings.setdefault("CombatLogs", {})["Enabled"] = True
    write_json(path, settings)


LEMONPIES_SETTINGS = APPDATA / "EVE-O Preview"


def prepare_lemonpies(context: Context):
    write_json(LEMONPIES_SETTINGS / "EVE-O-Preview.app-settings",
               {"CheckForUpdates": False, "DisableGameLogFeatures": context.setup == LOGS_OFF})


def configure_eve_x(context: Context):
    if context.setup != LOGS_ON:
        return
    path = context.folder / "EVE-X-Preview.json"
    settings = read_json(path)
    monitoring = settings["_Profiles"][settings["LastUsedProfile"]]["Game Logs Monitoring"]
    monitoring["gameLogsMonitoringEnabled"] = 1
    monitoring["systemTrackingEnabled"] = 1
    write_json(path, settings)


def prepare_multipreview(context: Context):
    settings = {"SetupCompleted": True, "CheckForUpdatesOnStartup": False}
    if context.setup == LOGS_OFF:
        settings |= {"EnableChatLogMonitoring": False, "EnableGameLogMonitoring": False}
    write_json(context.folder / "EVE MultiPreview.json", settings)


def configure_eve_apm(context: Context):
    if context.setup != LOGS_ON:
        return
    path = context.folder / "profiles" / "default.ini"
    text = path.read_text(encoding="utf-8") if path.exists() else ""
    for section, key in (("chatlog", "enableMonitoring"), ("gamelog", "enableMonitoring"), ("overlay", "showSystemName")):
        text = set_ini_value(text, section, key, "true")
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8")


EVE_IW_SETTINGS = LOCALAPPDATA / "EVE-IronWorks-Preview"


def configure_eve_iw(context: Context):
    if context.setup != LOGS_ON:
        return
    path = EVE_IW_SETTINGS / "profiles" / f"{read_json(EVE_IW_SETTINGS / 'app.json')['ActiveProfile']}.json"
    settings = read_json(path)
    for key in ("NotificationsEnabled", "LogMonitoringEnabled", "ShowSystemName"):
        settings[key] = True
    write_json(path, settings)


TOOLS = (
    Tool("EVE-Maj Preview", "eve-maj-preview.exe", LOGS_OFF, prepare=prepare_eve_maj, configure=configure_eve_maj),
    Tool("EVE-O Preview (EveOPlus)", "EVE-O Preview.exe", LOGS_OFF, settings=(LOCALAPPDATA / "Eve-O Preview",), configure=configure_eve_o, versions=(6, 999)),
    Tool("EVE-O Preview (Phrynohyas)", "EVE-O Preview.exe", versions=(0, 5)),
    Tool("EVE-O Preview (lemonpies)", "EVE-O-Preview.exe", LOGS_ON, settings=(LEMONPIES_SETTINGS,), prepare=prepare_lemonpies, versions=(9, 999)),
    Tool("EVE-O Preview (Proopai)", "EVE-O-Preview.exe", versions=(0, 8)),
    Tool("EVE-X-Preview (khivus)", "EVE-X-Preview.exe", LOGS_OFF, settings=(LOCALAPPDATA / "EVE-X-Preview",), configure=configure_eve_x),
    Tool("EVE MultiPreview", "EVE.MultiPreview.exe", LOGS_ON, settings=(APPDATA / "EVE MultiPreview",), prepare=prepare_multipreview,
         notices=("EVE MultiPreview",)),
    Tool("EVE-APM Preview", "EVEAPMPreview.exe", LOGS_OFF, configure=configure_eve_apm),
    Tool("EVE-IW-Preview", "EVE-IW-Preview.exe", LOGS_OFF, settings=(EVE_IW_SETTINGS, LOCALAPPDATA / "AUTZ IronWorks Preview"),
         configure=configure_eve_iw),
    Tool("Nicotine", "Nicotine.exe", settings=(LOCALAPPDATA / "nicotine",), environment=lambda context: {"NICOTINE_CONFIG_DIR": str(context.folder / "config")}),
)


def is_known_name(exe_name: str) -> bool:
    return any(tool.exe.lower() == exe_name.lower() for tool in TOOLS)


def known_tool(exe_name: str, version: str) -> Tool | None:
    """The tool with this exe name, told from others with the same name by its version; None when that can't be told."""
    named = [tool for tool in TOOLS if tool.exe.lower() == exe_name.lower()]
    if len(named) < 2:
        return named[0] if named else None
    major = version.split(".")[0]
    return next((tool for tool in named if major.isdigit() and tool.versions[0] <= int(major) <= tool.versions[1]), None)
