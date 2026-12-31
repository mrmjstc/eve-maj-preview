"""Checks what the benchmark deletes and refuses, and how it reads its results. Opens no windows: python -m unittest"""

import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import bench
import tools
from eve_logs import CharacterLogs, character_id, split_logs

REAL_LOG = ("\ufeff\r\n        ---\n\n          Channel ID:      local\n          Channel Name:    Local\n"
            "          Listener:        {}\n          Session started: 2026.12.30 20:00:00\n        ---\n")


class InTemporaryFolder(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.dir = Path(folder.name)
        self.logs_dir = self.dir / "EVE" / "logs"
        for name in ("Chatlogs", "Gamelogs"):
            (self.logs_dir / name).mkdir(parents=True)

    def write_stand_in_logs(self):
        logs = CharacterLogs(self.logs_dir, bench.NAMES[0], "Jita", bench.CHANNELS)
        logs.say(bench.CHANNELS[0], "Scout 1", "Rancer  Hostile Pilot1 +1")
        logs.jump("Amarr")
        logs.close()

    def write_real_log(self, file_name: str, listener: str) -> Path:
        path = self.logs_dir / "Chatlogs" / file_name
        path.write_bytes(REAL_LOG.format(listener).encode("utf-16-le"))
        return path


class LogsTest(InTemporaryFolder):
    def test_leftover_stand_in_logs_are_removed(self):
        self.write_stand_in_logs()
        self.assertEqual(6, len(split_logs(self.logs_dir, bench.NAMES)[0]))
        bench.check_logs([self.logs_dir])
        self.assertEqual(([], []), split_logs(self.logs_dir, bench.NAMES))

    def test_a_real_log_refuses_the_run_and_nothing_is_removed(self):
        self.write_stand_in_logs()
        real = self.write_real_log("Local_20261230_200000_2112345678.txt", "Aria Kestrel")
        before = sorted(self.logs_dir.rglob("*"))
        with self.assertRaises(bench.Refused):
            bench.check_logs([self.logs_dir])
        self.assertEqual(before, sorted(self.logs_dir.rglob("*")))
        self.assertTrue(real.exists())

    def test_a_real_log_in_the_second_folder_refuses_the_run(self):
        self.write_real_log("Local_20261230_200000_2112345678.txt", "Aria Kestrel")
        with self.assertRaises(bench.Refused):
            bench.check_logs([self.dir / "missing", self.logs_dir])

    def test_a_log_needs_both_the_id_and_the_name_to_count_as_a_stand_ins(self):
        same_id = self.write_real_log(f"Local_20261230_200000_{character_id(bench.NAMES[0])}.txt", "Aria Kestrel")
        same_name = self.write_real_log("Local_20261230_200000_2112345678.txt", bench.NAMES[0])
        ours, others = split_logs(self.logs_dir, bench.NAMES)
        self.assertEqual([], ours)
        self.assertEqual({same_id, same_name}, set(others))

    def test_any_other_file_counts_as_someone_elses(self):
        (self.logs_dir / "notes.txt").write_text("mine")
        with self.assertRaises(bench.Refused):
            bench.check_logs([self.logs_dir])


class SettingsTest(InTemporaryFolder):
    def subject(self, *settings: Path) -> bench.Subject:
        tool = tools.Tool("Tool", "Tool.exe", settings=settings)
        return bench.Subject(tool, self.dir / "Tool.exe", self.dir / "Tool.exe", "Tool", is_known=True)

    def test_existing_settings_refuse_the_run_and_stay(self):
        folder = self.dir / "Tool settings"
        folder.mkdir()
        (folder / "settings.json").write_text("{}")
        with self.assertRaises(bench.Refused):
            bench.check_settings([self.subject(folder)])
        self.assertTrue((folder / "settings.json").exists())

    def test_missing_or_empty_settings_are_fine(self):
        empty = self.dir / "empty"
        empty.mkdir()
        bench.check_settings([self.subject(empty, self.dir / "missing")])

    def test_folders_with_anything_in_them_are_kept(self):
        full, empty = self.dir / "full", self.dir / "empty"
        for folder in (full, empty):
            folder.mkdir()
        (full / "file").write_text("")
        bench.remove_empty([full, empty])
        self.assertTrue(full.exists())
        self.assertFalse(empty.exists())


class FindExeTest(InTemporaryFolder):
    def test_the_only_exe_is_the_tool(self):
        (self.dir / "Something.exe").write_bytes(b"")
        self.assertEqual("Something.exe", bench.find_exe(self.dir).name)

    def test_a_known_tool_is_picked_among_others(self):
        for name in ("Helper.exe", "EVE-O Preview.exe"):
            (self.dir / name).write_bytes(b"")
        self.assertEqual("EVE-O Preview.exe", bench.find_exe(self.dir).name)

    def test_several_unknown_exes_are_refused(self):
        for name in ("One.exe", "Two.exe"):
            (self.dir / name).write_bytes(b"")
        with self.assertRaises(bench.Refused):
            bench.find_exe(self.dir)

    def test_a_zip_is_unpacked_elsewhere(self):
        with zipfile.ZipFile(self.dir / "Tool.zip", "w") as archive:
            archive.writestr("Tool.exe", b"")
        unpacked = self.dir / "unpacked"
        unpacked.mkdir()
        subject = bench.load_subject(str(self.dir / "Tool.zip"), unpacked)
        self.assertEqual((unpacked, "Tool.exe"), (subject.exe.parents[1], subject.exe.name))
        self.assertFalse((self.dir / "Tool.exe").exists())


    def test_a_tool_can_be_named(self):
        (self.dir / "Tool.exe").write_bytes(b"")
        subject = bench.load_subject(f"My tool 1.2={self.dir / 'Tool.exe'}", self.dir)
        self.assertEqual("My tool 1.2", subject.label)
        self.assertEqual("Tool", bench.load_subject(str(self.dir / "Tool.exe"), self.dir).label)


class SetupsTest(unittest.TestCase):
    def test_a_setup_that_is_the_default_runs_once(self):
        tool = tools.known_tool("EVE-O-Preview.exe", "9.0.0")
        subject = bench.Subject(tool, Path(), Path(), "Tool", is_known=True)
        self.assertEqual([(subject, "default"), (subject, "logs-off")], bench.plan([subject], ["default", "logs-on", "logs-off"]))

    def test_an_unknown_tool_runs_only_on_its_defaults(self):
        subject = bench.Subject(tools.Tool("New", "New.exe"), Path(), Path(), "New", is_known=False)
        self.assertEqual([(subject, "default")], bench.plan([subject], ["default", "logs-on"]))
        with self.assertRaises(bench.Refused):
            bench.plan([subject], ["logs-on"])

    def test_tools_with_the_same_exe_name_are_told_apart_by_version(self):
        for exe, version, name in (("EVE-O Preview.exe", "10.1.0.35", "EveOPlus"), ("EVE-O Preview.exe", "5.1.0", "Phrynohyas"),
                                   ("eve-o-preview.exe", "9.0.0", "lemonpies"), ("EVE-O-Preview.exe", "8.0.1.9", "Proopai")):
            self.assertEqual(f"EVE-O Preview ({name})", tools.known_tool(exe, version).name)

    def test_a_shared_exe_name_without_a_version_is_unknown(self):
        self.assertIsNone(tools.known_tool("EVE-O-Preview.exe", ""))

    def test_no_two_entries_cover_the_same_exe_and_version(self):
        for index, tool in enumerate(tools.TOOLS):
            for other in tools.TOOLS[index + 1:]:
                if tool.exe.lower() == other.exe.lower():
                    self.assertTrue(tool.versions[1] < other.versions[0] or other.versions[1] < tool.versions[0], (tool.name, other.name))

    def test_ini_values_are_changed_or_added(self):
        text = "[chatlog]\nenableMonitoring=false\nother=1\n\n[ui]\nx=1\n"
        text = tools.set_ini_value(text, "chatlog", "enableMonitoring", "true")
        text = tools.set_ini_value(text, "gamelog", "enableMonitoring", "true")
        self.assertIn("[chatlog]\nenableMonitoring=true\nother=1\n", text)
        self.assertTrue(text.endswith("[gamelog]\nenableMonitoring=true\n"))


class SummaryTest(unittest.TestCase):
    def result(self, round_number: int, cpu: float, problems=()) -> bench.Result:
        subject = bench.Subject(tools.known_tool("Nicotine.exe", ""), Path(), Path(), "Nicotine", is_known=True)
        phases = [{"phase": phase, "cpu_ms_per_s": cpu, "dwm_ms_per_s": 1.0, "private_mb": 10.0} for phase in bench.PHASES]
        return bench.Result(subject, "default", round_number, phases, problems=list(problems))

    def test_medians_leave_out_rounds_with_problems(self):
        text = bench.summary([self.result(1, 5.0), self.result(2, 7.0), self.result(3, 900.0, ["only 3 visible windows"])], {}, is_quick=False)
        self.assertIn("| 2 of 3 | 6.00 | 6.00 | 6.00 |", text)
        self.assertIn("round 3: only 3 visible windows", text)

    def test_a_quick_run_says_so(self):
        self.assertIn("--quick", bench.summary([self.result(1, 5.0)], {}, is_quick=True))


if __name__ == "__main__":
    unittest.main()
