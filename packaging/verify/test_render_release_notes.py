"""The release notes must find the launch record of the release (019 T133)."""

from __future__ import annotations

import json
import pathlib
import subprocess
import sys
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]


class ReleaseNotesTests(unittest.TestCase):
    RECORD = "launch-verification-macos-27-arm64.json"

    def render(self, record: str | None, **values: object) -> str:
        with tempfile.TemporaryDirectory() as tmp:
            folder = pathlib.Path(tmp)
            if record:
                (folder / record).write_text(json.dumps({"status": "pass", "os_version": "27.3.1", "mac_model": "Mac17,2", **values}), encoding="utf-8")
            out = folder / "notes.md"
            subprocess.run([sys.executable, str(ROOT / "packaging/verify/render-release-notes.py"), "9.9.9", tmp, str(out)],
                           check=True, capture_output=True)
            return out.read_text(encoding="utf-8")

    def test_shows_the_result_of_the_record_that_the_release_writes(self) -> None:
        notes = self.render("launch-verification-macos-27-arm64.json")
        self.assertRegex(notes, r"MacBook Pro 14-inch \(M5\), macOS 27\.3\.1\*\*: `pass ")
        self.assertNotIn("@", notes)

    def test_says_so_when_the_record_is_missing(self) -> None:
        self.assertRegex(self.render(None), r"unknown Mac, macOS unknown\*\*: `not run \(unverified\)`")

    def test_names_the_mac_of_the_record(self) -> None:
        for model, name in (("Mac17,5", "MacBook Neo"), ("Mac99,1", "unknown Mac"), (None, "unknown Mac")):
            self.assertIn(f"launch check, {name}, macOS 27.3.1**: `pass ", self.render(self.RECORD, mac_model=model))

    def test_takes_no_other_text_from_the_record(self) -> None:
        bad = "27.3\n# Fake [a](https://example.com) @LAUNCH_STATUS@"
        for values in ({"os_version": bad}, {"status": bad}, {"mac_model": bad}, {"os_version": ["27.3"]}, {"os_version": "٢٧.٣"}):
            notes = self.render(self.RECORD, **values)
            for part in ("Fake", "example.com", "@LAUNCH", "٢", "['"):
                self.assertNotIn(part, notes)
            self.assertIn("unknown", notes)
        self.assertIn("NOT VERIFIED (fail)", self.render(self.RECORD, status="fail"))

    def test_names_the_minimum_and_the_macs(self) -> None:
        notes = self.render(None)
        for text in ("macOS 27.3 이상", "macOS 27.3 or later", "MacBook Neo", "MacBook Air (M5)", "not checked on a MacBook Air", "2.0.0-alpha.1", "macOS 27.0–27.2"):
            self.assertIn(text, notes)

    def test_names_what_is_no_longer_supported_and_what_users_can_keep(self) -> None:
        notes = self.render(None)
        self.assertIn("macOS 26 Tahoe and earlier", notes)
        self.assertIn("last published release", notes)

    def test_says_how_to_open_an_app_that_is_not_notarized(self) -> None:
        notes = self.render(None)
        for text in ("공증하지 않았습니다", "not notarized", "그래도 열기", "Open Anyway",
                     "/blob/v9.9.9/docs/FIRST_LAUNCH.md", "/blob/v9.9.9/docs/FIRST_LAUNCH.en.md", "/blob/v9.9.9/CHANGELOG.md"):
            self.assertIn(text, notes)

    def test_refuses_another_signature_than_the_one_the_text_describes(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            folder = pathlib.Path(tmp)
            record = {"status": "pass", "signing_mode": "developer-id"}
            (folder / "launch-verification-macos-27-arm64.json").write_text(json.dumps(record), encoding="utf-8")
            result = subprocess.run([sys.executable, str(ROOT / "packaging/verify/render-release-notes.py"), "9.9.9", tmp, str(folder / "notes.md")],
                                    capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("developer-id", result.stderr)
            self.assertFalse((folder / "notes.md").exists())

    def test_names_what_no_person_has_checked(self) -> None:
        notes = self.render(None)
        for text in ("Not checked by a person", "VoiceOver", "HDR", "network volume", "clean Mac"):
            self.assertIn(text, notes)

    def test_does_not_announce_the_isolated_decoder_as_future_work(self) -> None:
        notes = self.render(None)
        self.assertIn("DecoderService.xpc", notes)
        self.assertNotIn("예정", notes)


if __name__ == "__main__":
    unittest.main()
