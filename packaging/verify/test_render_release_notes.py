"""The release notes say only what the records of the checked Macs prove (019 T133, T148)."""

from __future__ import annotations

import json
import pathlib
import subprocess
import sys
import tempfile
import unittest

import release_parts as parts

ROOT = pathlib.Path(__file__).resolve().parents[2]
PRO, MINI, NEO = "Mac17,2", "Macmini9,1", "Mac17,5"


def launch(model: str = PRO, **values: object) -> dict:
    return {"os_version": "27.3.1", "mac_model": model, "arch": "arm64", "signing_mode": "ad-hoc", "launch_method": "launch_services_open_a", "window_onscreen": True,
            "picture_shown": True, "clean_end": True, "bookmark_persists_across_updates": False, "status": "pass", **values}


class ReleaseNotesTests(unittest.TestCase):
    def run_script(self, records: dict, version: str = "9.9.9") -> tuple:
        with tempfile.TemporaryDirectory() as tmp:
            folder = pathlib.Path(tmp)
            for model, record in records.items():
                (folder / parts.CHECKED_MACS[model][1]).write_text(record if isinstance(record, str) else json.dumps(record), encoding="utf-8")
            result = subprocess.run([sys.executable, str(ROOT / "packaging/verify/render-release-notes.py"), version, tmp, str(folder / "notes.md")],
                                    capture_output=True, text=True, encoding="utf-8")
            notes = folder / "notes.md"
            return result, notes.read_text(encoding="utf-8") if notes.exists() else None

    def render(self, records: dict) -> str:
        result, notes = self.run_script(records)
        self.assertEqual(result.returncode, 0, result.stderr)
        return notes

    def test_shows_the_result_of_each_mac(self) -> None:
        notes = self.render({PRO: launch(), MINI: launch(MINI, os_version="27.3.2"), NEO: launch(NEO, os_version="27.4")})
        self.assertRegex(notes, r"  - MacBook Pro 14-inch \(M5\): `통과 / pass, macOS 27\.3\.1 ")
        self.assertRegex(notes, r"  - Mac mini \(M1\): `통과 / pass, macOS 27\.3\.2 ")
        self.assertRegex(notes, r"  - MacBook Neo: `통과 / pass, macOS 27\.4 ")
        self.assertNotIn("@", notes)

    def test_a_draft_without_records_says_so(self) -> None:
        notes = self.render({})
        self.assertEqual(notes.count("아직 확인하지 않음 / not checked yet"), 3)
        self.assertNotIn("/ pass", notes)
        self.assertEqual(self.render({PRO: launch()}).count("not checked yet"), 2)
        # With both records that a release needs, nothing is still to come (019 T176).
        notes = self.render({PRO: launch(), MINI: launch(MINI)})
        self.assertIn("  - MacBook Neo: `확인하지 않음 / not checked`", notes)
        self.assertNotIn("not checked yet", notes)

    def test_does_not_say_that_the_limits_were_checked(self) -> None:
        """019 T176: the list holds only the launch check, and no command looks for a record of the limits."""
        notes = self.render({PRO: launch(), MINI: launch(MINI), NEO: launch(NEO)})
        for text in ("이 파일을 실행해 봤는지", "whether this file was started there", "the time and memory limits are decided on the Mac mini", "그 기준도 확인했는지는 적지 않습니다", "not whether the limits were checked there too"):
            self.assertIn(text, notes)

    def test_nothing_else_reads_as_passed(self) -> None:
        bad = "27.3\n# Fake [a](https://example.com) @VERSION@"
        cases = [launch(**{name: value}) for name in parts.PROVEN for value in (False, None, "true", 1)]
        cases += [launch(status="fail"), launch(os_version=bad), launch(os_version=["27.3"]), launch(os_version="٢٧.٣"), launch(status=bad), launch(mac_model=bad),
                  launch(NEO), launch(MINI), launch(mac_model="Macmini9"), launch(note=bad), {"status": "pass"}, [], "damaged", "[" * 100_000, json.dumps(launch()).replace('"status"', '"status": "fail", "status"')]
        for record in cases:
            notes = self.render({PRO: record})
            self.assertIn("MacBook Pro 14-inch (M5): `NOT VERIFIED", notes, str(record)[:200])
            for part in ("Fake", "example.com", "@VERSION", "٢"):
                self.assertNotIn(part, notes)

    def test_refuses_another_signature_than_the_one_the_text_describes(self) -> None:
        for model in (PRO, MINI, NEO):
            for mode in ("developer-id", ["ad-hoc"], {}):
                result, notes = self.run_script({model: launch(model, signing_mode=mode)})
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("FAIL: release-notes.md.in", result.stderr)
                self.assertIsNone(notes)

    def test_refuses_a_version_that_is_none(self) -> None:
        self.assertNotEqual(self.run_script({}, "1.0.0) [a](https://example.com")[0].returncode, 0)

    def test_says_who_built_the_file_and_what_nobody_proves(self) -> None:
        notes = self.render({})
        for text in ("관리자의 Mac에서 만들었습니다", "독립적으로 증명하는 곳은 없습니다", "built on the Mac of the maintainer", "No independent party proves"):
            self.assertIn(text, notes)

    def test_names_the_minimum_and_the_macs(self) -> None:
        notes = self.render({})
        for text in ("macOS 27.3 이상", "macOS 27.3 or later", "Mac mini (M1)", "MacBook Neo", "MacBook Air (M5)", "not checked on a MacBook Air", "2.0.0-alpha.1", "macOS 27.0–27.2"):
            self.assertIn(text, notes)

    def test_names_what_is_no_longer_supported_and_what_users_can_keep(self) -> None:
        notes = self.render({})
        self.assertIn("macOS 26 Tahoe and earlier", notes)
        self.assertIn("last published release", notes)

    def test_says_how_to_open_an_app_that_is_not_notarized(self) -> None:
        notes = self.render({})
        for text in ("공증하지 않았습니다", "not notarized", "그래도 열기", "Open Anyway",
                     "/blob/v9.9.9/docs/FIRST_LAUNCH.md", "/blob/v9.9.9/docs/FIRST_LAUNCH.en.md", "/blob/v9.9.9/CHANGELOG.md"):
            self.assertIn(text, notes)

    def test_names_what_no_person_has_checked(self) -> None:
        notes = self.render({})
        for text in ("Not checked by a person", "VoiceOver", "HDR", "network volume", "clean Mac"):
            self.assertIn(text, notes)

    def test_names_the_known_limit_of_a_volume_that_stops_answering(self) -> None:
        notes = self.render({})
        self.assertIn("알려진 한계 / Known limit", notes)
        self.assertNotIn("앱 전체가 멈춥니다", notes)
        self.assertNotIn("the whole app stops until it answers", notes)
        for text in (
            "30초",
            "30 s",
            "이름 변경",
            "이동",
            "휴지통",
            "태그",
            "새 폴더",
            "Rename",
            "Move",
            "Trash",
            "tags",
            "new folder",
            "AVFoundation",
            "동영상",
            "썸네일",
            "길이",
            "thumbnail",
            "length",
            "다시 시작",
            "started again",
        ):
            self.assertIn(text, notes)

    def test_does_not_announce_the_isolated_decoder_as_future_work(self) -> None:
        notes = self.render({})
        self.assertEqual(notes.count("DecoderService.xpc"), 2)
        self.assertEqual(notes.count("FileReaderService.xpc"), 2)
        self.assertNotIn("예정", notes)


if __name__ == "__main__":
    unittest.main()
