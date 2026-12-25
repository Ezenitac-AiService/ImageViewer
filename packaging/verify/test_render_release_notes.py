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


if __name__ == "__main__":
    unittest.main()
