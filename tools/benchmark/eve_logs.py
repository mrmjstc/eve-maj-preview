"""Writes the stand-in clients' chat and game logs the way EVE does, and tells them apart from real ones."""

import hashlib
from datetime import datetime, timezone
from pathlib import Path

CHARACTER_ID_BASE = 1000000000
CHARACTER_ID_SPAN = 1147483647
BOM = "\ufeff"
# Enough of a log to hold its header.
HEADER_BYTES = 2048


def character_id(name: str) -> int:
    digest = hashlib.md5(name.encode("utf-8")).digest()
    return CHARACTER_ID_BASE + int.from_bytes(digest[:4], "little") % CHARACTER_ID_SPAN


def line_stamp(moment: datetime) -> str:
    return moment.strftime("%Y.%m.%d %H:%M:%S")


def now() -> datetime:
    return datetime.now(timezone.utc)


def combat_in(amount: int) -> str:
    return (f"(combat) <color=0xffcc0000><b>{amount}</b> <color=0x77ffffff><font size=10>from</font> "
            f"<b><color=0xffffffff>Gist Seraphim</b><font size=10><color=0x77ffffff> - Heavy Missile - Hits")


def combat_out(amount: int) -> str:
    return (f"(combat) <color=0xff00ffff><b>{amount}</b> <color=0x77ffffff><font size=10>to</font> "
            f"<b><color=0xffffffff>Gistatis Tribunus</b><font size=10><color=0x77ffffff> - Nova Cruise Missile - Hits")


class CharacterLogs:
    """One character's Local, chat channel and game logs, held open and flushed line by line, as EVE does."""

    def __init__(self, logs_dir: Path, name: str, system: str, channels: tuple[str, ...]):
        self.name = name
        self.system = system
        started = now()
        suffix = f"{started.strftime('%Y%m%d_%H%M%S')}_{character_id(name)}.txt"
        self.handles = {}
        for channel in ("Local", *channels):
            handle = open(logs_dir / "Chatlogs" / f"{channel}_{suffix}", "wb")
            handle.write((BOM + self._chatlog_header(channel, started)).encode("utf-16-le"))
            handle.flush()
            self.handles[channel] = handle
        self.gamelog = open(logs_dir / "Gamelogs" / suffix, "wb")
        self.gamelog.write((BOM + self._gamelog_header(started)).encode("utf-8"))
        self.gamelog.flush()

    def say(self, channel: str, speaker: str, text: str):
        handle = self.handles[channel]
        handle.write(self._chat_line(speaker, text, now()).encode("utf-16-le"))
        handle.flush()

    def game(self, text: str):
        """`text` is what follows the timestamp."""
        self.gamelog.write(f"[ {line_stamp(now())} ] {text}\r\n".encode("utf-8"))
        self.gamelog.flush()

    def jump(self, to: str):
        self.game(f"Jumping from {self.system} to {to}")
        self.system = to

    def close(self):
        for handle in (*self.handles.values(), self.gamelog):
            handle.close()

    def _chatlog_header(self, channel: str, started: datetime) -> str:
        dashes = "        ---------------------------------------------------------------"
        channel_id = "local" if channel == "Local" else "player_" + hashlib.md5(channel.encode("utf-8")).hexdigest()
        greeting = f"Channel changed to Local : {self.system}" if channel == "Local" else f"Channel MOTD: Welcome to {channel}."
        return (f"\r\n\r\n\n\n{dashes}\n\n          Channel ID:      {channel_id}\n"
                f"          Channel Name:    {channel}\n          Listener:        {self.name}\n"
                f"          Session started: {line_stamp(started)}\n{dashes}\n\n") + self._chat_line("EVE System", greeting, started)

    def _gamelog_header(self, started: datetime) -> str:
        dashes = "------------------------------------------------------------"
        return (f"{dashes}\r\n  Gamelog\r\n  Listener: {self.name}\r\n  Session Started: {line_stamp(started)}\r\n"
                f"{dashes}\r\n[ {line_stamp(started)} ] (hint) Attempting to join a channel\r\n")

    @staticmethod
    def _chat_line(speaker: str, text: str, moment: datetime) -> str:
        return f"{BOM}[ {line_stamp(moment)} ] {speaker} > {text}\r\n"


def is_ours(path: Path, names: list[str]) -> bool:
    """Whether a stand-in wrote this log: both its file name's character ID and its header's Listener must be the stand-in's."""
    name = next((name for name in names if path.name.endswith(f"_{character_id(name)}.txt")), None)
    if name is None or path.is_symlink():
        return False
    with open(path, "rb") as file:
        head = file.read(HEADER_BYTES)
    text = head.decode("utf-16-le" if head.startswith(b"\xff\xfe") else "utf-8", errors="replace")
    listener = next((line.split(":", 1)[1].strip() for line in text.splitlines() if line.strip().startswith("Listener:")), None)
    return listener == name


def split_logs(logs_dir: Path, names: list[str]) -> tuple[list[Path], list[Path]]:
    """Every file under `logs_dir`, as the stand-ins' own and anyone else's."""
    ours, others = [], []
    for path in (logs_dir.rglob("*") if logs_dir.is_dir() else ()):
        if path.is_file() or path.is_symlink():
            (ours if is_ours(path, names) else others).append(path)
    return ours, others
