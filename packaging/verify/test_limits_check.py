"""Tests for packaging/verify/neo-check.py (019 T119)."""

from __future__ import annotations

import importlib.util
import os
import pathlib
import tempfile
import unittest
from unittest import mock

import stand_ins

path = pathlib.Path(__file__).with_name("neo-check.py")
spec = importlib.util.spec_from_file_location("neo_check", path)
neo = importlib.util.module_from_spec(spec)
spec.loader.exec_module(neo)


class NeoCheckTests(unittest.TestCase):
    def test_a_record_never_replaces_an_earlier_one(self) -> None:
        with tempfile.TemporaryDirectory() as name:
            folder = pathlib.Path(name)
            names = []
            for _ in range(3):
                record = neo.next_record(folder, "0123456789")
                record.write_text("x", encoding="utf-8")
                names.append(record.name)
            self.assertEqual(names, ["macbook-neo-0123456.md", "macbook-neo-0123456-2.md", "macbook-neo-0123456-3.md"])

    def test_only_records_may_be_uncommitted(self) -> None:
        records = [f"?? {neo.RECORDS}/macbook-neo-0123456.md", f" M {neo.RECORDS}/macbook-neo-0123456.md"]
        self.assertEqual(neo.other_changes([*records, " M Package.swift", "?? specs/a.md"]), [" M Package.swift", "?? specs/a.md"])

    def test_memory_has_the_present_and_the_highest_value(self) -> None:
        text = "App [1]: 64-bit    Footprint: 180 MB\n 0 B  Owned physical footprint\n    phys_footprint: 180 MB\n    phys_footprint_peak: 1292 MB\n"
        self.assertEqual(neo.memory(text), {"now": "180 MB", "at most": "1292 MB"})
        self.assertEqual(neo.memory("No such process"), {})

    def test_a_run_goes_from_the_list_of_the_tests_to_a_finished_record(self) -> None:
        """019 T159: this command uses the parts of local-check.py, so a change there can break it."""
        with tempfile.TemporaryDirectory() as name:
            project = stand_ins.Project(pathlib.Path(name).resolve())
            commit = project.git("rev-parse", "HEAD")
            with mock.patch.dict(os.environ, project.environment), mock.patch("builtins.print"):
                self.assertTrue(neo.measure(project.root, {"Commit": commit, "Mac": "stand-in"}))
                os.environ["STAND_IN_FAILS"] = stand_ins.TESTS[1]
                self.assertFalse(neo.measure(project.root, {"Commit": commit, "Mac": "stand-in"}))
            folder = project.root / neo.RECORDS
            texts = [(folder / f"macbook-neo-{commit[:7]}{end}.md").read_text(encoding="utf-8") for end in ("", "-2")]
            self.assertIn("PASS", texts[0].splitlines()[0])
            self.assertIn("FAIL", texts[1].splitlines()[0])
            for part in ("Build, normal", "Text recognition, normal", "Timing tests, normal", "All other tests, normal", "Packaging", "Bundle and entitlements", "Copy for the launch", "Launch", "Launch record", "switch", "In the packaged app"):
                self.assertIn(part, texts[0])
            calls = project.calls.read_text(encoding="utf-8")
            self.assertEqual(calls.count(" build "), 2)
            self.assertNotIn("--sanitize", calls)


if __name__ == "__main__":
    unittest.main()
