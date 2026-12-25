"""The bundle carries versions in the format Apple allows, and still names the release (018 research R5)."""

from __future__ import annotations

import pathlib
import re
import subprocess
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "packaging/macos/bundle-version.sh"


def versions(release: str) -> tuple[str, str]:
    out = subprocess.run(["bash", str(SCRIPT), release], check=True, capture_output=True, text=True).stdout.split()
    return out[0], out[1]


class BundleVersionTests(unittest.TestCase):
    def test_uses_only_three_numbers(self) -> None:
        for release in ("2.0.0-alpha.1", "2.0.0-beta.12", "2.0.0-rc.1", "2.0.0", "10.4.3"):
            short, build = versions(release)
            self.assertEqual(short, release.split("-")[0])
            self.assertRegex(build, r"^\d+\.\d+\.\d+$")

    def test_every_release_has_a_higher_build_than_the_one_before(self) -> None:
        order = ["1.9.9", "2.0.0-alpha.1", "2.0.0-alpha.2", "2.0.0-alpha.10", "2.0.0-beta.1", "2.0.0-rc.1", "2.0.0",
                 "2.0.1-alpha.1", "2.0.1", "2.1.0-alpha.1", "2.1.0"]
        builds = [tuple(int(part) for part in versions(release)[1].split(".")) for release in order]
        self.assertEqual(builds, sorted(set(builds)))

    def test_refuses_what_it_cannot_put_in_order(self) -> None:
        for release in ("", "2.0", "v2.0.0", "2.0.0-alpha", "2.0.0-alpha.0", "2.0.0-alpha.100", "2.0.0-dev.1", "2.0.0-alpha.1 x", "2.0.0+5"):
            result = subprocess.run(["bash", str(SCRIPT), release], capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0, release)
            self.assertEqual(result.stdout, "", release)

    def test_the_default_version_of_the_package_is_valid(self) -> None:
        script = (ROOT / "packaging/macos/package-macos.sh").read_text(encoding="utf-8")
        default = re.search(r"IMAGEVIEWER_VERSION:-([^}]+)\}", script)
        self.assertIsNotNone(default)
        versions(default.group(1))


if __name__ == "__main__":
    unittest.main()
