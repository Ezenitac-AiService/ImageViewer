"""Tests for packaging/verify/verify-repo-governance.py (US1 / SC-001, SC-002, SC-006, SC-007)."""

from __future__ import annotations

import importlib.util
import pathlib
import tempfile
import unittest


def load_verifier():
    script_path = pathlib.Path(__file__).with_name("verify-repo-governance.py")
    spec = importlib.util.spec_from_file_location("verify_repo_governance", script_path)
    if spec is None or spec.loader is None:
        raise RuntimeError(f"Unable to load {script_path}")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class VerifyRepoGovernanceTests(unittest.TestCase):
    def setUp(self) -> None:
        self.verifier = load_verifier()

    def test_detects_retired_paths(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            (root / "Cargo.toml").write_text("[workspace]\n", encoding="utf-8")
            (root / "packaging" / "linux").mkdir(parents=True)
            errors = self.verifier.check_retired_paths(root)
            self.assertTrue(any("Cargo.toml" in e for e in errors))
            self.assertTrue(any("packaging/linux" in e for e in errors))

    def test_detects_external_swift_dependencies(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            (root / "Package.swift").write_text(
                'dependencies: [\n    .package(url: "https://example.com/pkg.git", from: "1.0.0"),\n]\n',
                encoding="utf-8",
            )
            errors = self.verifier.check_zero_external_swift_deps(root)
            self.assertGreaterEqual(len(errors), 1)

    def test_accepts_zero_external_swift_dependencies(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            (root / "Package.swift").write_text(
                "// swift-tools-version: 6.0\nlet package = Package(name: \"App\", dependencies: [], targets: [])\n",
                encoding="utf-8",
            )
            self.assertEqual(self.verifier.check_zero_external_swift_deps(root), [])

    def test_detects_missing_ko_en_string_parity(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            ko = root / "Sources/ImageViewerMacApp/Resources/ko.lproj"
            en = root / "Sources/ImageViewerMacApp/Resources/en.lproj"
            ko.mkdir(parents=True)
            en.mkdir(parents=True)
            (ko / "Localizable.strings").write_text('"app.title" = "이미지 뷰어";\n"only.ko" = "하나";\n', encoding="utf-8")
            (en / "Localizable.strings").write_text('"app.title" = "ImageViewer";\n', encoding="utf-8")
            errors = self.verifier.check_localization_parity(root)
            self.assertTrue(any("only.ko" in e for e in errors))

    def test_detects_missing_bidirectional_doc_links(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            (root / "README.md").write_text("# 제목\n본문만 있음\n", encoding="utf-8")
            (root / "README.en.md").write_text("# Title\n[한국어](README.md)\n", encoding="utf-8")
            errors = self.verifier.check_bilingual_doc_links(root)
            self.assertTrue(any("README.md" in e for e in errors))


if __name__ == "__main__":
    unittest.main()
