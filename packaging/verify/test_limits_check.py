"""Tests for packaging/verify/limits-check.py (019 T119, T175)."""

from __future__ import annotations

import importlib.util
import os
import pathlib
import tempfile
import unittest
from unittest import mock

import stand_ins

path = pathlib.Path(__file__).with_name("limits-check.py")
spec = importlib.util.spec_from_file_location("limits_check", path)
limits = importlib.util.module_from_spec(spec)
spec.loader.exec_module(limits)


class LimitsCheckTests(unittest.TestCase):
    def test_a_record_never_replaces_an_earlier_one(self) -> None:
        with tempfile.TemporaryDirectory() as name:
            folder = pathlib.Path(name)
            names = []
            for _ in range(3):
                record = limits.next_record(folder, "mac-mini-m1", "0123456789")
                record.write_text("x", encoding="utf-8")
                names.append(record.name)
            self.assertEqual(names, ["mac-mini-m1-0123456.md", "mac-mini-m1-0123456-2.md", "mac-mini-m1-0123456-3.md"])

    def test_only_records_may_be_uncommitted(self) -> None:
        records = [f"?? {limits.RECORDS}/macbook-neo-0123456.md", f" M {limits.RECORDS}/macbook-neo-0123456.md"]
        self.assertEqual(limits.other_changes([*records, " M Package.swift", "?? specs/a.md"]), [" M Package.swift", "?? specs/a.md"])

    def test_a_record_names_its_own_mac(self) -> None:
        """019 T175: no result of one Mac may read as one of another."""
        self.assertEqual(limits.name_of("Macmini9,1, Apple M1"), ("Mac mini (M1)", "mac-mini-m1"))
        self.assertEqual(limits.name_of("Mac17,5, Apple A18 Pro"), ("MacBook Neo", "macbook-neo"))
        # The development Mac proves no limit, and nothing is measured on other Macs.
        for other in ("Mac17,2, Apple M5", "Mac17,3, Apple M5", "Macmini9,10, a", "Macmini9", ""):
            self.assertIsNone(limits.name_of(other))

    def test_does_not_start_on_another_mac(self) -> None:
        with mock.patch.object(limits.platform, "system", return_value="Darwin"), mock.patch.object(limits.platform, "machine", return_value="arm64"), \
                mock.patch.object(limits.sys, "argv", ["limits-check.py"]), mock.patch.object(limits.local, "output", return_value="Mac17,2"), \
                mock.patch.object(limits, "measure") as measure, mock.patch("builtins.print") as shown:
            self.assertEqual(limits.main(), 2)
        measure.assert_not_called()
        self.assertIn("not on this Mac", shown.call_args.args[0])

    def test_starts_on_the_macs_that_decide_or_are_checked(self) -> None:
        for model in ("Macmini9,1", "Mac17,5"):
            mac = {"Commit": "0" * 40, "Mac": f"{model}, stand-in", "Power": "adapter"}
            with self.subTest(model), mock.patch.object(limits.platform, "system", return_value="Darwin"), \
                    mock.patch.object(limits.platform, "machine", return_value="arm64"), mock.patch.object(limits.sys, "argv", ["limits-check.py"]), \
                    mock.patch.object(limits.local, "output", return_value=model), mock.patch.object(limits.local, "changed_files", return_value=[]), \
                    mock.patch.object(limits.local, "end_cleanly"), mock.patch.object(limits, "machine", return_value=mac), \
                    mock.patch.object(limits, "measure", side_effect=[True, False]) as measure, mock.patch("builtins.print"):
                self.assertEqual([limits.main(), limits.main()], [0, 1])
                measure.assert_called_with(mock.ANY, mac)

    def test_memory_has_the_present_and_the_highest_value(self) -> None:
        text = "App [1]: 64-bit    Footprint: 180 MB\n 0 B  Owned physical footprint\n    phys_footprint: 180 MB\n    phys_footprint_peak: 1292 MB\n"
        self.assertEqual(limits.memory(text), {"now": "180 MB", "at most": "1292 MB"})
        self.assertEqual(limits.memory("No such process"), {})

    def test_a_run_goes_from_the_list_of_the_tests_to_a_finished_record(self) -> None:
        """019 T159: this command uses the parts of local-check.py, so a change there can break it."""
        with tempfile.TemporaryDirectory() as name:
            project = stand_ins.Project(pathlib.Path(name).resolve())
            commit = project.git("rev-parse", "HEAD")
            with mock.patch.dict(os.environ, project.environment), mock.patch("builtins.print"):
                self.assertTrue(limits.measure(project.root, {"Commit": commit, "Mac": "Macmini9,1, stand-in"}))
                os.environ["STAND_IN_FAILS"] = stand_ins.TESTS[1]
                self.assertFalse(limits.measure(project.root, {"Commit": commit, "Mac": "Macmini9,1, stand-in"}))
            folder = project.root / limits.RECORDS
            texts = [(folder / f"mac-mini-m1-{commit[:7]}{end}.md").read_text(encoding="utf-8") for end in ("", "-2")]
            self.assertEqual([text.splitlines()[0] for text in texts], ["# Mac mini (M1): PASS", "# Mac mini (M1): FAIL"])
            for part in ("Build, normal", "Text recognition, normal", "Timing tests, normal", "All other tests, normal", "Packaging", "Bundle and entitlements", "Copy for the launch", "Launch", "Launch record", "switch", "In the packaged app"):
                self.assertIn(part, texts[0])
            calls = project.calls.read_text(encoding="utf-8")
            self.assertEqual(calls.count(" build "), 2)
            self.assertNotIn("--sanitize", calls)


if __name__ == "__main__":
    unittest.main()
