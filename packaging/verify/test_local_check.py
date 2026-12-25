"""Tests for packaging/verify/local-check.py (019 T123, Constitution v6.0.0 "Local full run")."""

from __future__ import annotations

import importlib.util
import os
import pathlib
import subprocess
import sys
import tempfile
import unittest


def load_checker():
    script_path = pathlib.Path(__file__).with_name("local-check.py")
    spec = importlib.util.spec_from_file_location("local_check", script_path)
    if spec is None or spec.loader is None:
        raise RuntimeError(f"Unable to load {script_path}")
    module = importlib.util.module_from_spec(spec)
    sys.modules["local_check"] = module
    spec.loader.exec_module(module)
    return module


RECOGNITION = "AppTests.ImageRecognizerTests/reads()"
TIMING = "AppTests.TabPerfTests/switches()"
NESTED = "AppTests.SelectionPerfTests/FolderChangePerfTests/budget()"
OTHER = "CoreTests.SorterTests/sorts(by:)"


def xunit(*tests: str, skipped: str = "", failed: str = "") -> str:
    cases = []
    for test in tests:
        # As the test tool writes it: a dot between nested suites, where its list has a slash.
        suite, _, name = test.rpartition("/")
        suite = suite.replace("/", ".")
        inner = "<skipped/>" if test == skipped else '<failure message="no"/>' if test == failed else ""
        cases.append(f'<testcase classname="{suite}" name="{name}" time="0.1">{inner}</testcase>')
    return f'<?xml version="1.0"?><testsuites><testsuite name="TestResults">{"".join(cases)}</testsuite></testsuites>'


def value(name: str, measured: str, attempt: int, test: str = TIMING, limit: str = "100.0") -> str:
    return f"PERF | {test} | {name} | {measured} | {limit} | ms | {attempt}\n"


class LocalCheckTests(unittest.TestCase):
    def setUp(self) -> None:
        self.checker = load_checker()
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = pathlib.Path(folder.name)

    def compare(self, expected: list[str], report: str) -> list[str]:
        path = self.root / "report.xml"
        path.write_text(report, encoding="utf-8")
        return self.checker.compare(expected, path)

    # MARK: Which tests ran

    def test_every_listed_test_belongs_to_exactly_one_part(self) -> None:
        parts = self.checker.split([RECOGNITION, TIMING, NESTED, OTHER])
        self.assertEqual(parts, {"recognition": [RECOGNITION], "timing": [TIMING, NESTED], "other": [OTHER]})

    def test_the_real_text_recognition_belongs_to_its_part(self) -> None:
        real = "ImageViewerMacAppTests.AccurateImageRecognizerTests/headline()"
        self.assertEqual(self.checker.split([real])["recognition"], [real])

    def test_a_complete_run_has_no_problem(self) -> None:
        self.assertEqual(self.compare([TIMING, NESTED], xunit(NESTED, TIMING)), [])

    def test_detects_a_missing_test(self) -> None:
        problems = self.compare([TIMING, OTHER], xunit(TIMING))
        self.assertTrue(any("did not run" in p and OTHER in p for p in problems), problems)

    def test_detects_a_test_that_ran_twice(self) -> None:
        problems = self.compare([OTHER], xunit(OTHER, OTHER))
        self.assertTrue(any("ran 2 times" in p and OTHER in p for p in problems), problems)

    def test_detects_a_test_that_was_not_listed(self) -> None:
        problems = self.compare([OTHER], xunit(OTHER, TIMING))
        self.assertTrue(any("not expected" in p and TIMING in p for p in problems), problems)

    def test_detects_a_skipped_test(self) -> None:
        problems = self.compare([OTHER], xunit(OTHER, skipped=OTHER))
        self.assertTrue(any("skipped" in p and OTHER in p for p in problems), problems)

    def test_names_a_failed_test(self) -> None:
        self.assertEqual(self.compare([OTHER, NESTED], xunit(OTHER, NESTED, failed=NESTED)), [f"failed: {NESTED}"])

    def reports(self, asked: str = "", beside: str = "") -> pathlib.Path:
        """The files that the test tool leaves when it is asked for `run.xml`."""
        for name, text in [("run.xml", asked), ("run-swift-testing.xml", beside)]:
            if text:
                (self.root / name).write_text(text, encoding="utf-8")
        return self.checker.report_beside(self.root / "run.xml")

    def test_reads_the_report_beside_the_one_that_was_asked_for(self) -> None:
        # The asked file then holds only the tests of XCTest, of which there are none.
        self.assertEqual(self.checker.compare([OTHER], self.reports(asked=xunit(), beside=xunit(OTHER))), [])

    def test_reads_the_asked_report_when_the_tool_writes_only_that_one(self) -> None:
        self.assertEqual(self.checker.compare([OTHER], self.reports(asked=xunit(OTHER))), [])

    def test_a_lost_report_beside_an_empty_one_is_a_failure(self) -> None:
        self.assertEqual(self.checker.compare([OTHER], self.reports(asked=xunit())), [f"did not run: {OTHER}"])

    def test_no_report_at_all_is_a_failure(self) -> None:
        problems = self.checker.compare([OTHER], self.reports())
        self.assertTrue(len(problems) == 1 and "no usable test report" in problems[0], problems)

    def test_a_run_without_a_report_is_a_failure(self) -> None:
        self.assertTrue(self.checker.compare([OTHER], self.root / "none.xml"))

    # MARK: Measured values

    def test_reads_values_and_the_attempt_that_met_the_limit(self) -> None:
        text = "other output\n" + value("switch", "130.0", 1) + value("switch", "80.0", 2) + value("switch", "70.0", 3)
        rows = self.checker.summarize(self.checker.read_values(text).values)
        self.assertEqual(len(rows), 1)
        self.assertEqual((rows[0].name, rows[0].best, rows[0].limit, rows[0].met_at), ("switch", 70.0, 100.0, 2))

    def test_a_value_over_its_limit_was_met_by_no_attempt(self) -> None:
        rows = self.checker.summarize(self.checker.read_values(value("switch", "130.0", 1)).values)
        self.assertIsNone(rows[0].met_at)

    def test_equal_names_of_two_tests_stay_apart(self) -> None:
        text = value("change", "10.0", 1) + value("change", "90.0", 1, test=NESTED)
        self.assertEqual([r.best for r in self.checker.summarize(self.checker.read_values(text).values)], [10.0, 90.0])

    def test_detects_a_timing_test_without_a_value(self) -> None:
        problems = self.checker.without_value([TIMING, NESTED], self.checker.read_values(value("switch", "80.0", 1)))
        self.assertEqual(len(problems), 1)
        self.assertIn(NESTED, problems[0])

    def test_a_test_can_say_that_it_measures_nothing_of_the_app(self) -> None:
        output = self.checker.read_values(f"PERF | {NESTED} | none | checks the measuring itself\n")
        self.assertEqual(self.checker.without_value([NESTED], output), [])
        self.assertEqual(output.values, [])

    def test_a_damaged_value_line_is_an_error(self) -> None:
        output = self.checker.read_values(f"PERF | {TIMING} | switch | fast | 100.0 | ms | 1\n")
        self.assertTrue(self.checker.without_value([TIMING], output))
        self.assertTrue(output.damaged)

    # MARK: The tree

    def git(self, *arguments: str) -> None:
        subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@example.invalid", *arguments], cwd=self.root, check=True, capture_output=True)

    def test_stops_at_uncommitted_and_new_files(self) -> None:
        self.git("init")
        (self.root / "a").write_text("1", encoding="utf-8")
        self.git("add", "a")
        self.git("commit", "-m", "a")
        self.assertEqual(self.checker.changed_files(self.root), [])
        (self.root / "new").write_text("1", encoding="utf-8")
        self.assertEqual(len(self.checker.changed_files(self.root)), 1)
        (self.root / "a").write_text("2", encoding="utf-8")
        self.assertEqual(len(self.checker.changed_files(self.root)), 2)

    # MARK: Running commands

    def step(self, name: str, code: str, seconds: float = 30):
        return self.checker.Step(name, [sys.executable, "-c", code], self.root / f"{name}.log", seconds)

    def test_runs_steps_side_by_side_and_keeps_every_result(self) -> None:
        results = self.checker.run_together([self.step("good", "print('fine')"), self.step("bad", "import sys; print('why'); sys.exit(3)")], self.root)
        self.assertEqual([(r.name, r.ok) for r in results], [("good", True), ("bad", False)])
        self.assertIn("why", (self.root / "bad.log").read_text(encoding="utf-8"))
        self.assertTrue(any("3" in p for p in results[1].problems))

    def test_a_step_that_never_ends_is_stopped_with_its_children(self) -> None:
        code = "import subprocess, sys; p = subprocess.Popen([sys.executable, '-c', 'import time; time.sleep(60)']); print(p.pid, flush=True); p.wait()"
        result = self.checker.run_together([self.step("stuck", code, seconds=1.5)], self.root)[0]
        self.assertFalse(result.ok)
        self.assertTrue(any("did not end" in p for p in result.problems), result.problems)
        child = int((self.root / "stuck.log").read_text(encoding="utf-8").split()[0])
        with self.assertRaises(ProcessLookupError):
            for _ in range(100):
                os.kill(child, 0)
                __import__("time").sleep(0.05)

    # MARK: The tests of the checks

    def checks(self, **files: str):
        folder = self.root / "packaging/verify"
        folder.mkdir(parents=True, exist_ok=True)
        for name, text in files.items():
            (folder / f"{name}.py").write_text(text, encoding="utf-8")
        run = self.checker.Run(self.root)
        run.logs.mkdir(parents=True, exist_ok=True)
        run.tests_of_the_checks()
        return {result.name: result for result in run.results}

    def test_the_tests_for_the_mac_are_a_part_of_their_own(self) -> None:
        """019 T146: `test_*.py` also runs on Linux, `mac_test_*.py` only here."""
        case = "import unittest\nclass A(unittest.TestCase):\n    def test_a(self): self.assertTrue({})\n    def test_b(self): pass\n"
        results = self.checks(test_a=case.format(True), mac_test_a=case.format(False))
        self.assertEqual([(r.ok, r.tests) for r in results.values()], [(True, 2), (False, 2)])

    def test_a_file_without_a_test_is_a_failure(self) -> None:
        """Python 3.9 ends without an error when it finds no test."""
        results = self.checks(test_a="", mac_test_a="def test_a(): pass\n")
        self.assertEqual([r.ok for r in results.values()], [False, False])
        self.assertTrue(all("no test" in r.problems[0] for r in results.values()), results)

    def test_without_a_file_for_the_mac_the_part_is_empty(self) -> None:
        results = self.checks(test_a="import unittest\nclass A(unittest.TestCase):\n    def test_a(self): pass\n")
        self.assertEqual([(r.ok, r.empty) for r in results.values()], [(True, False), (True, True)])

    def test_without_any_test_of_the_checks_the_part_fails(self) -> None:
        self.assertFalse(list(self.checks().values())[0].ok)

    # MARK: The record

    def record(self, results, rows=()):
        machine = {"Commit": "abc123", "Mac": "Mac17,2", "Memory": "32 GB"}
        return self.checker.record(machine, results, {"normal": list(rows)})

    def test_the_record_names_machine_parts_and_values(self) -> None:
        good = self.checker.Result("Timing tests, normal", True, 12.4, tests=41)
        rows = self.checker.summarize(self.checker.read_values(value("switch", "130.0", 1) + value("switch", "96.0", 2)).values)
        text = self.record([good], rows)
        for part in ["abc123", "Mac17,2", "32 GB", "Timing tests, normal", "41", "12 s", "switch", "96", "100", "| 2 |", "PASS"]:
            self.assertIn(part, text)
        self.assertNotIn("FAIL", text)

    def test_the_record_of_a_failed_part_says_so(self) -> None:
        bad = self.checker.Result("Governance", False, 1, problems=["exit code 1"])
        text = self.record([self.checker.Result("Build", True, 1), bad])
        self.assertIn("FAIL", text.splitlines()[0])
        self.assertIn("exit code 1", text)

    def test_an_empty_part_is_named_and_is_no_failure(self) -> None:
        text = self.record([self.checker.Result("Text recognition, normal", True, 0, tests=0, empty=True)])
        self.assertIn("no tests in this tree", text)
        self.assertIn("PASS", text.splitlines()[0])

    def test_a_run_without_any_part_is_a_failure(self) -> None:
        self.assertIn("FAIL", self.record([]).splitlines()[0])


if __name__ == "__main__":
    unittest.main()
