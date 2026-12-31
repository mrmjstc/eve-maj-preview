"""Measures the CPU and memory an EVE Online preview tool uses with 20 stand-in clients. See README.md.

    python bench.py C:\\path\\to\\Tool.exe
    python bench.py Tool.zip Other.exe --setups default,logs-on --rounds 3
"""

import argparse
import csv
import json
import os
import random
import shutil
import statistics
import subprocess
import sys
import tempfile
import time
import zipfile
from dataclasses import dataclass, field
from datetime import datetime
from pathlib import Path

if sys.platform != "win32" or sys.maxsize < 2**32 or sys.version_info < (3, 10):
    sys.exit("This needs 64-bit Python 3.10 or later on Windows.")

import winapi
from eve_logs import CharacterLogs, combat_in, combat_out, split_logs
from tools import APPDATA, DEFAULT, LOCALAPPDATA, LOGS_OFF, LOGS_ON, TOOLS, Context, Tool, is_known_name, known_tool

HERE = Path(__file__).resolve().parent
# The tools only look at windows of a program with this name.
CLIENT_EXE = HERE / "exefile.exe"
CLIENT_SOURCE = HERE / "client.zig"
CLIENT_CLASS = "trinityWindow"
CLIENT_COUNT = 20
NAMES = [f"Bench Pilot {chr(65 + index // 10)}{index % 10}" for index in range(CLIENT_COUNT)]
CHANNELS = ("bench.intel.north", "bench.intel.south", "bench.intel.east", "bench.intel.west")
CLIENT_SYSTEMS = ("Jita", "Amarr", "Dodixie", "Rens", "Hek", "Perimeter", "Oursulaert", "Tama")
INTEL_SYSTEMS = ("Rancer", "Amamake", "Uedama", "Niarja", "Old Man Star", "Ahbazon", "Miroitem", "Kedama", "Jita", "Amarr")
INTEL_TAILS = ("+1", "+3", "Sabre", "Loki", "nv", "clr", "Hecate", "+5 gang")
PHASES = ("idle", "log traffic", "switching")
CSV_FIELDS = ("tool", "setting", "round", "phase", "cpu_ms_per_s", "dwm_ms_per_s", "private_mb", "threads", "wakeups_per_s", "switches_landed", "problem")
# A window at least this big, at 100% scaling, or with a minimise button is a main window, unless many share its size and so are previews.
MAIN_WINDOW_SIZE = (500, 300)


class Refused(Exception):
    """Something the user has to sort out before a benchmark can run."""


@dataclass(frozen=True)
class Timing:
    """Seconds."""
    first_launch: float
    startup: float
    settle: float
    phase: float


FULL = Timing(first_launch=40, startup=60, settle=30, phase=60)
# Long enough to see that a tool runs, too short for figures that can be compared.
QUICK = Timing(first_launch=12, startup=15, settle=5, phase=15)


@dataclass(frozen=True)
class Subject:
    """A tool as given on the command line. `source` is its exe, or the folder that is copied whole."""
    tool: Tool
    source: Path
    exe: Path
    label: str
    is_known: bool


@dataclass
class Result:
    subject: Subject
    setup: str
    round: int
    phases: list[dict] = field(default_factory=list)
    notes: list[str] = field(default_factory=list)
    problems: list[str] = field(default_factory=list)


def say(text: str):
    print(f"[{datetime.now():%H:%M:%S}] {text}", flush=True)


def build_client():
    """Builds the stand-in client the first time, or after its source changed."""
    if CLIENT_EXE.exists() and CLIENT_EXE.stat().st_mtime >= CLIENT_SOURCE.stat().st_mtime:
        return
    zig = shutil.which("zig")
    if zig is None:
        if CLIENT_EXE.exists():
            return
        raise Refused("The stand-in client has to be built once, which needs Zig 0.17.1 on your PATH: https://ziglang.org/download/")
    say("Building the stand-in client")
    command = [zig, "build-exe", str(CLIENT_SOURCE), "-target", "x86_64-windows", "-O", "ReleaseSmall", "-fstrip", "--subsystem", "windows", "-luser32", "-lgdi32", f"-femit-bin={CLIENT_EXE}"]
    built = subprocess.run(command, capture_output=True, encoding="utf-8", errors="replace")
    if built.returncode != 0:
        raise Refused(f"The stand-in client didn't build:\n{built.stderr}")


def find_exe(folder: Path) -> Path:
    """The preview tool in a folder: the one exe there is, or the only one that's known."""
    exes = sorted(folder.rglob("*.exe"))
    known = [exe for exe in exes if is_known_name(exe.name)]
    for candidates in (exes, known):
        if len(candidates) == 1:
            return candidates[0]
    raise Refused(f"'{folder.name}' has {len(exes)} exe files, so I can't tell which is the tool. Pass the exe itself.")


def app_data_folders() -> set[Path]:
    return {folder for root in (APPDATA, LOCALAPPDATA) if root.is_dir() for folder in root.iterdir() if folder.is_dir()}


def load_subject(argument: str, unpack_dir: Path) -> Subject:
    """`argument` is a path, or `name=path` to call the tool something else in the results."""
    given_label = ""
    if "=" in argument and not Path(argument).exists():
        given_label, argument = (part.strip() for part in argument.split("=", 1))
    path = Path(argument).resolve()
    if not path.exists():
        raise Refused(f"There is no '{argument}'.")
    source = path
    if path.suffix.lower() == ".zip":
        # Several tools' zips have the same name.
        source = Path(tempfile.mkdtemp(prefix="zip-", dir=unpack_dir))
        with zipfile.ZipFile(path) as archive:
            archive.extractall(source)
    elif path.is_file() and path.suffix.lower() != ".exe":
        raise Refused(f"'{path.name}' isn't an exe, a zip or a folder.")
    exe = find_exe(source) if source.is_dir() else source
    version = winapi.file_version(exe)
    tool = known_tool(exe.name, version)
    label = given_label or " ".join(filter(None, (tool.name if tool else exe.stem, version)))
    return Subject(tool or Tool(exe.stem, exe.name), source, exe, label, is_known=tool is not None)


def is_used(path: Path) -> bool:
    return path.is_file() or (path.is_dir() and any(path.iterdir()))


def check_settings(subjects: list[Subject]):
    for subject in subjects:
        for folder in subject.tool.settings:
            if is_used(folder):
                raise Refused(f"{subject.tool.name} already has settings in {folder}, which a benchmark would replace.\n"
                              "Run this on another Windows account or in a virtual machine. If the settings are left over from a benchmark that was\n"
                              "cut off, or you don't need them, delete that folder yourself and start again.")


def check_logs(logs_dirs: list[Path]):
    """Only stand-ins' logs may be there; those are left over from a benchmark that was cut off, and go."""
    for logs_dir in logs_dirs:
        ours, others = split_logs(logs_dir, NAMES)
        if others:
            raise Refused(f"{logs_dir} has {len(others)} file(s) that aren't this benchmark's, so it looks like you play EVE on this account.\n"
                          "The tools read every log there, which would change the figures. Run this on another Windows account or in a virtual machine.")
        for path in ours:
            path.unlink()


def check_running(subjects: list[Subject]):
    unwanted = {CLIENT_EXE.name.lower(): "an EVE client"}
    unwanted |= {tool.exe.lower(): tool.exe for tool in TOOLS} | {subject.exe.name.lower(): subject.exe.name for subject in subjects}
    running = sorted({unwanted[process.name.lower()] for process in winapi.processes().values() if process.name.lower() in unwanted})
    if running:
        raise Refused(f"Close {', '.join(running)} first.")


def plan(subjects: list[Subject], asked: list[str]) -> list[tuple[Subject, str]]:
    runs = []
    for subject in subjects:
        for setup in asked:
            resolved = subject.tool.resolve(setup)
            if resolved is None:
                reason = "never reads logs" if subject.is_known else "isn't one I know how to set up"
                say(f"Skipping '{setup}' for {subject.label}, which {reason}")
            elif (subject, resolved) not in runs:
                runs.append((subject, resolved))
    if not runs:
        raise Refused("That leaves nothing to run.")
    return runs


def confirm(question: str) -> bool:
    return input(f"{question} [y/N] ").strip().lower() in ("y", "yes")


class Run:
    """One round of one tool: 20 clients, the tool started twice, and three measured phases of its second start."""

    def __init__(self, result: Result, timing: Timing, logs_dir: Path, cycle_rate: float, out: Path, is_paused: bool):
        self.result = result
        self.timing = timing
        self.logs_dir = logs_dir
        self.cycle_rate = cycle_rate
        self.out = out
        self.is_paused = is_paused
        self.dir = Path(tempfile.mkdtemp(prefix="eve-preview-bench-"))
        self.process: subprocess.Popen | None = None
        self.clients: list[subprocess.Popen] = []
        self.client_windows: list[int] = []
        self.logs: list[CharacterLogs] = []
        self.folders_before = app_data_folders()

    def note(self, text: str):
        self.result.notes.append(text)
        say(f"  {text}")

    def problem(self, text: str):
        self.result.problems.append(text)
        say(f"  PROBLEM: {text}")

    def measure(self):
        self.start_clients()
        folder = self.dir / "tool"
        subject = self.result.subject
        if subject.source.is_dir():
            shutil.copytree(subject.source, folder)
            exe = folder / subject.exe.relative_to(subject.source)
        else:
            folder.mkdir()
            exe = Path(shutil.copy2(subject.exe, folder))
        context = Context(exe.parent, self.logs_dir, self.result.setup)
        subject.tool.prepare(context)
        say("  first launch, not measured")
        self.launch(exe, context)
        time.sleep(self.timing.first_launch)
        if self.is_paused:
            input("  Set the tool up as you want it measured, then press Enter here. ")
        else:
            self.tidy("first launch")
        self.stop()
        subject.tool.configure(context)
        time.sleep(3)
        say("  second launch")
        self.launch(exe, context)
        time.sleep(self.timing.startup)
        self.tidy("startup")
        time.sleep(self.timing.settle)
        previews = self.tidy("settled")
        if previews < CLIENT_COUNT:
            self.problem(f"only {previews} visible windows for {CLIENT_COUNT} clients")
        for phase, activity in zip(PHASES, (time.sleep, self.traffic, lambda seconds: self.traffic(seconds, is_switching=True))):
            self.measure_phase(phase, activity)
            if self.process.poll() is not None:
                self.problem(f"the tool exited with code {self.process.returncode}")
                return
        landed = self.result.phases[-1]
        if landed["switches_landed"] < landed["switches"]:
            self.problem(f"only {landed['switches_landed']} of {landed['switches']} switches reached the client")

    def start_clients(self):
        for folder in ("Chatlogs", "Gamelogs"):
            (self.logs_dir / folder).mkdir(parents=True, exist_ok=True)
        for index, name in enumerate(NAMES):
            self.logs.append(CharacterLogs(self.logs_dir, name, CLIENT_SYSTEMS[index % len(CLIENT_SYSTEMS)], CHANNELS))
            client = subprocess.Popen([CLIENT_EXE, "--client", name], stdin=subprocess.DEVNULL)
            self.clients.append(client)
            deadline = time.monotonic() + 10
            while not (window := next((w for w in winapi.visible_windows() if w.pid == client.pid and w.class_name == CLIENT_CLASS), None)):
                if time.monotonic() > deadline:
                    raise RuntimeError(f"the stand-in client '{name}' showed no window")
                time.sleep(0.05)
            self.client_windows.append(window.hwnd)

    def launch(self, exe: Path, context: Context):
        environment = {**os.environ, **self.result.subject.tool.environment(context)}
        try:
            self.process = subprocess.Popen([exe], cwd=exe.parent, env=environment)
        except OSError as error:
            if error.winerror == 740:
                raise Refused(f"{exe.name} asks to run as administrator. Start this from an administrator prompt.") from error
            raise

    def members(self) -> dict[int, winapi.Process]:
        return winapi.process_tree(winapi.processes(), self.process.pid) if self.process.poll() is None else {}

    def stop(self):
        """Asks the tool to close, so it saves its settings, and ends it if it doesn't."""
        started = self.members()
        subprocess.run(["taskkill", "/T", "/PID", str(self.process.pid)], capture_output=True)
        try:
            self.process.wait(timeout=15)
        except subprocess.TimeoutExpired:
            self.note("the first launch had to be ended")
        now = winapi.processes()
        for pid, process in started.items():
            if pid in now and now[pid].key == process.key:
                subprocess.run(["taskkill", "/F", "/PID", str(pid)], capture_output=True)
        self.process.wait(timeout=10)

    def tidy(self, stage: str) -> int:
        """Closes message boxes and minimises a main window left open, as a user would. Returns how many windows are left."""
        def windows() -> list[winapi.Window]:
            members = self.members()
            return [window for window in winapi.visible_windows() if window.pid in members]

        def alike(window: winapi.Window) -> int:
            return sum((other.class_name, other.width, other.height) == (window.class_name, window.width, window.height) for other in found)

        found = windows()
        for window in found:
            scale = window.dpi / 96
            is_large = window.width >= MAIN_WINDOW_SIZE[0] * scale and window.height >= MAIN_WINDOW_SIZE[1] * scale
            if window.class_name == "#32770":
                self.note(f"{stage}: closed the dialog '{window.title}'")
                for command in (7, 2):  # No, Cancel
                    winapi.answer_dialog(window.hwnd, command)
                winapi.close_window(window.hwnd)
            elif window.title in self.result.subject.tool.notices and window.width >= 420 * scale and alike(window) == 1:
                self.note(f"{stage}: closed the notice '{window.title}'")
                winapi.close_window(window.hwnd)
            elif (is_large or window.can_minimize) and not window.is_minimized and alike(window) < CLIENT_COUNT // 4:
                self.note(f"{stage}: minimised '{window.title}' ({window.width}x{window.height})")
                winapi.minimize_window(window.hwnd)
        time.sleep(2)
        if stage != "first launch":
            result = self.result
            name = "".join(c if c.isalnum() or c in ".-" else "_" for c in f"{result.subject.label}_{result.setup}")
            winapi.screenshot(self.out / f"{name}_round{result.round}_{stage}.png")
        return len(windows())

    def measure_phase(self, label: str, activity):
        def sample() -> tuple[float, float, dict, dict]:
            everything = winapi.processes()
            tool = winapi.process_tree(everything, self.process.pid) if self.process.poll() is None else {}
            compositor = {pid: process for pid, process in everything.items() if process.name.lower() == "dwm.exe"}
            return time.perf_counter(), winapi.system_busy_ms(), tool, compositor

        def used(before: dict, after: dict, what: str) -> float:
            earlier = {process.key: getattr(process, what) for process in before.values()}
            return sum(getattr(process, what) - earlier.get(process.key, 0) for process in after.values())

        start, busy_before, tool_before, compositor_before = sample()
        counts = activity(self.timing.phase) or {}
        end, busy_after, tool_after, compositor_after = sample()
        elapsed = end - start
        ended = {process.key for process in tool_before.values()} - {process.key for process in tool_after.values()}
        if ended and tool_after:
            self.note(f"{label}: {len(ended)} of the tool's helper processes ended, and their CPU is left out")
        phase = {
            "phase": label, "seconds": round(elapsed, 2),
            "cpu_ms_per_s": used(tool_before, tool_after, "cycles") / self.cycle_rate * 1000 / elapsed,
            "dwm_ms_per_s": used(compositor_before, compositor_after, "cycles") / self.cycle_rate * 1000 / elapsed,
            "system_ms_per_s": (busy_after - busy_before) / elapsed,
            "private_mb": sum(process.private_bytes for process in tool_after.values()) / 2**20,
            "threads": sum(process.threads for process in tool_after.values()),
            "wakeups_per_s": used(tool_before, tool_after, "switches") / elapsed,
            **counts,
        }
        self.result.phases.append(phase)
        say(f"  {label}: {phase['cpu_ms_per_s']:.2f} ms/s, compositor {phase['dwm_ms_per_s']:.1f} ms/s, {phase['private_mb']:.0f} MB")

    def traffic(self, seconds: float, is_switching: bool = False) -> dict:
        """Intel every 4 s to every client, five clients in combat, a jump every 6 s, and if asked a client brought forward every second."""
        rng = random.Random(1234)
        switches = landed = jumps = 0
        start = time.perf_counter()
        next_intel, next_combat, next_jump, next_switch = start, start, start + 6, start + 1
        while (now := time.perf_counter()) - start < seconds:
            if now >= next_intel:
                channel = rng.choice(CHANNELS)
                text = f"{rng.choice(INTEL_SYSTEMS)}  Hostile Pilot{rng.randint(1, 99)} {rng.choice(INTEL_TAILS)}"
                for logs in self.logs:
                    logs.say(channel, f"Scout {rng.randint(1, 40)}", text)
                next_intel += 4
            if now >= next_combat:
                for logs in self.logs[:5]:
                    logs.game(combat_out(rng.randint(300, 900)))
                    if rng.random() < 0.3:
                        logs.game(combat_in(rng.randint(50, 200)))
                next_combat += 1
            if now >= next_jump:
                logs = self.logs[jumps % len(self.logs)]
                logs.jump(rng.choice([system for system in CLIENT_SYSTEMS if system != logs.system]))
                jumps += 1
                next_jump += 6
            if is_switching and now >= next_switch:
                landed += winapi.bring_forward(self.client_windows[switches % len(self.client_windows)])
                switches += 1
                next_switch += 1
            time.sleep(0.005)
        return {"switches": switches, "switches_landed": landed} if is_switching else {}

    def close(self):
        """Ends everything this run started and removes what it and the tool wrote."""
        if self.process and self.process.poll() is None:
            for pid in self.members():
                subprocess.run(["taskkill", "/F", "/PID", str(pid)], capture_output=True)
        for hwnd in self.client_windows:
            winapi.close_window(hwnd)
        for client in self.clients:
            try:
                client.wait(timeout=3)
            except subprocess.TimeoutExpired:
                client.kill()
        for logs in self.logs:
            logs.close()
        for path in split_logs(self.logs_dir, NAMES)[0]:
            path.unlink()
        time.sleep(1)
        shutil.rmtree(self.dir, ignore_errors=True)
        # check_settings saw none of these before the first round, so they came from this benchmark.
        for folder in self.result.subject.tool.settings:
            shutil.rmtree(folder, ignore_errors=True)
        # Left alone, as another program may have made it.
        for folder in sorted(app_data_folders() - self.folders_before):
            self.note(f"a new folder appeared in AppData and was left there: {folder.name}")


def remove_empty(folders: list[Path]):
    for folder in folders:
        try:
            folder.rmdir()
        except OSError:
            pass


def median(results: list[Result], phase: str, what: str) -> float:
    return statistics.median(entry[what] for result in results for entry in result.phases if entry["phase"] == phase)


def summary(results: list[Result], machine: dict[str, str], is_quick: bool) -> str:
    groups: dict[tuple[str, str], list[Result]] = {}
    for result in results:
        groups.setdefault((result.subject.label, result.subject.tool.describe(result.setup)), []).append(result)
    lines = ["# Benchmark results", "", f"{datetime.now():%Y-%m-%d}, {CLIENT_COUNT} stand-in clients. " + "; ".join(f"{key}: {value}" for key, value in machine.items()) + ".", ""]
    if is_quick:
        lines += ["**A --quick run, only to check that the tools work. Don't compare or publish these figures.**", ""]
    lines += ["CPU in ms per second (1000 is one full core), as the median of the valid rounds. The compositor is Windows' own dwm.exe, which draws the previews.", "",
              "| Tool | Setup | Rounds | Idle | Log traffic | Switching | Compositor (idle / traffic / switching) | Memory |", "|---|---|---|---|---|---|---|---|"]
    for (label, setup), group in groups.items():
        valid = [result for result in group if not result.problems and len(result.phases) == len(PHASES)]
        if not valid:
            lines.append(f"| {label} | {setup} | 0 of {len(group)} | | | | | |")
            continue
        cpu = " | ".join(f"{median(valid, phase, 'cpu_ms_per_s'):.2f}" for phase in PHASES)
        compositor = " / ".join(f"{median(valid, phase, 'dwm_ms_per_s'):.1f}" for phase in PHASES)
        memory = statistics.median(entry["private_mb"] for result in valid for entry in result.phases)
        lines.append(f"| {label} | {setup} | {len(valid)} of {len(group)} | {cpu} | {compositor} | {memory:.0f} MB |")
    problems = [f"- {result.subject.label}, {result.subject.tool.describe(result.setup)}, round {result.round}: {problem}" for result in results for problem in result.problems]
    if problems:
        lines += ["", "Rounds left out:", "", *problems]
    return "\n".join(lines) + "\n"


def save(results: list[Result], machine: dict[str, str], out: Path, is_quick: bool) -> str:
    rows = []
    for result in results:
        for phase in result.phases:
            rows.append({"tool": result.subject.label, "setting": result.subject.tool.describe(result.setup), "round": result.round, "phase": phase["phase"],
                         "cpu_ms_per_s": round(phase["cpu_ms_per_s"], 3), "dwm_ms_per_s": round(phase["dwm_ms_per_s"], 3),
                         "private_mb": round(phase["private_mb"], 1), "threads": phase["threads"], "wakeups_per_s": round(phase["wakeups_per_s"], 1),
                         "switches_landed": phase.get("switches_landed", ""), "problem": "; ".join(result.problems)})
    with open(out / "results.csv", "w", newline="", encoding="utf-8") as file:
        writer = csv.DictWriter(file, fieldnames=CSV_FIELDS)
        writer.writeheader()
        writer.writerows(rows)
    details = [{"tool": result.subject.label, "setup": result.setup, "round": result.round, "phases": result.phases, "notes": result.notes, "problems": result.problems}
               for result in results]
    (out / "details.json").write_text(json.dumps({"machine": machine, "is_quick": is_quick, "runs": details}, indent=1), encoding="utf-8")
    text = summary(results, machine, is_quick)
    (out / "summary.md").write_text(text, encoding="utf-8")
    return text


def benchmark(arguments: argparse.Namespace, unpack_dir: Path) -> int:
    asked = list(dict.fromkeys(part.strip() for part in arguments.setups.split(",") if part.strip()))
    if unknown := [setup for setup in asked if setup not in (DEFAULT, LOGS_ON, LOGS_OFF)]:
        raise Refused(f"There is no setup '{unknown[0]}'. Use {DEFAULT}, {LOGS_ON} and {LOGS_OFF}.")
    build_client()
    documents = winapi.documents_folder()
    logs_dir = documents / "EVE" / "logs"
    # Some tools look here even when OneDrive has moved Documents.
    logs_dirs = list(dict.fromkeys((logs_dir, Path.home() / "Documents" / "EVE" / "logs")))
    subjects = [load_subject(argument, unpack_dir) for argument in arguments.tools]
    check_running(subjects)
    check_logs(logs_dirs)
    check_settings(subjects)
    runs = plan(subjects, asked)
    timing = QUICK if arguments.quick else FULL
    minutes = len(runs) * arguments.rounds * (timing.first_launch + timing.startup + timing.settle + len(PHASES) * timing.phase + 25) / 60
    machine = winapi.machine()

    print()
    for subject, setup in runs:
        print(f"  {subject.label}: {subject.tool.describe(setup)}, {arguments.rounds} round(s)")
    print(f"\nThis takes about {minutes:.0f} minutes. It opens {CLIENT_COUNT} windows and brings one to the front every second for part of that,\n"
          "so leave the PC alone until it's done, and close anything that uses the CPU. Ctrl+C stops it and cleans up.\n")
    if winapi.is_on_battery():
        print("This PC is on battery, which slows it down. Plug it in for figures you can compare.\n")
    for subject in subjects:
        if not subject.is_known:
            print(f"I don't know where {subject.label} keeps its settings. If you use it on this account, it will use your real settings and may change them.\n")
    if not arguments.yes and not confirm("Start?"):
        return 1

    out = Path(arguments.out).resolve() / f"{datetime.now():%Y%m%d-%H%M%S}"
    out.mkdir(parents=True)
    new_folders = [folder for folder in (logs_dir / "Chatlogs", logs_dir / "Gamelogs", logs_dir, logs_dir.parent) if not folder.exists()]
    results: list[Result] = []
    winapi.keep_awake(True)
    try:
        cycle_rate = winapi.cycles_per_second()
        for round_number in range(1, arguments.rounds + 1):
            for subject, setup in runs:
                say(f"{subject.label}, {subject.tool.describe(setup)}, round {round_number} of {arguments.rounds}")
                result = Result(subject, setup, round_number)
                results.append(result)
                run = Run(result, timing, logs_dir, cycle_rate, out, arguments.pause)
                try:
                    run.measure()
                except Refused:
                    raise
                except Exception as error:
                    run.problem(f"{type(error).__name__}: {error}")
                finally:
                    run.close()
                save(results, machine, out, arguments.quick)
                time.sleep(3)
    except KeyboardInterrupt:
        say("Stopped")
        results = [result for result in results if len(result.phases) == len(PHASES)]
    finally:
        winapi.keep_awake(False)
        remove_empty(new_folders)
    if results:
        print("\n" + save(results, machine, out, arguments.quick))
    print(f"Saved in {out}")
    return 0 if results and not any(result.problems for result in results) else 1


def main() -> int:
    parser = argparse.ArgumentParser(description="Measures the CPU and memory an EVE Online preview tool uses with 20 stand-in clients.")
    parser.add_argument("tools", nargs="+", metavar="tool", help="a preview tool's exe, its zip as downloaded, or its folder; name=path calls it something else in the results")
    parser.add_argument("--setups", default=DEFAULT, help=f"which setups to run, separated by commas: {DEFAULT}, {LOGS_ON}, {LOGS_OFF} (default: {DEFAULT})")
    parser.add_argument("--rounds", type=int, default=3, choices=range(1, 11), metavar="1-10", help="rounds of each (default: 3)")
    parser.add_argument("--out", default=str(HERE / "results"), help="where results go")
    parser.add_argument("--pause", action="store_true", help="wait after each first launch, for you to set the tool up by hand")
    parser.add_argument("--quick", action="store_true", help="about a minute and a half a round, to check that a tool works; not for comparing")
    parser.add_argument("--yes", action="store_true", help="start without asking")
    arguments = parser.parse_args()
    unpack_dir = Path(tempfile.mkdtemp(prefix="eve-preview-bench-zip-"))
    try:
        return benchmark(arguments, unpack_dir)
    except Refused as refusal:
        print(f"\n{refusal}", file=sys.stderr)
        return 2
    finally:
        shutil.rmtree(unpack_dir, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
