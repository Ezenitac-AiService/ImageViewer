"""The release notes must find the launch record that release.yml writes (019 T133)."""

from __future__ import annotations

import json
import pathlib
import re
import subprocess
import sys
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]


class ReleaseNotesTests(unittest.TestCase):
    def render(self, record: str | None) -> str:
        with tempfile.TemporaryDirectory() as tmp:
            folder = pathlib.Path(tmp)
            if record:
                (folder / record).write_text(json.dumps({"status": "pass"}), encoding="utf-8")
            out = folder / "notes.md"
            subprocess.run([sys.executable, str(ROOT / "packaging/verify/render-release-notes.py"), "9.9.9", tmp, str(out)],
                           check=True, capture_output=True)
            return out.read_text(encoding="utf-8")

    def test_shows_the_result_of_the_record_that_the_release_writes(self) -> None:
        release = (ROOT / ".github/workflows/release.yml").read_text(encoding="utf-8")
        names = set(re.findall(r"launch-verification-macos-\d+-arm64\.json", release))
        self.assertEqual(names, {"launch-verification-macos-27-arm64.json"})
        notes = self.render(names.pop())
        self.assertRegex(notes, r"\*\*macOS 27 \(`arm64`\)\*\*: `pass ")
        self.assertNotIn("@", notes)

    def test_says_so_when_the_record_is_missing(self) -> None:
        self.assertRegex(self.render(None), r"\*\*macOS 27 \(`arm64`\)\*\*: `not run \(unverified\)`")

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
