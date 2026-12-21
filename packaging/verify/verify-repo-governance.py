#!/usr/bin/env python3
"""Repository governance verifier for macOS-native ImageViewer (Constitution v4.1.0).

Checks:
- SC-001: Zero retired Rust/Linux/Android/Intel paths on main.
- SC-002: Zero stale claims of active Linux/Android/Intel/Rust support in current root docs
  (excluding historical CHANGELOG*, NOTICE*, and archived specs/001-*..006-*).
- SC-006: Synchronized Korean/English root doc pairs with bidirectional links and ko/en string parity.
- SC-007: Zero external Swift package dependencies in Package.swift / Package.resolved.
"""

from __future__ import annotations

import pathlib
import re
import sys

RETIRED_PATHS = (
    "Cargo.toml",
    "Cargo.lock",
    "deny.toml",
    "crates",
    "packaging/linux",
    "packaging/verify/component-count.sh",
)

BILINGUAL_DOC_PAIRS = (
    ("README.md", "README.en.md"),
    ("CONTRIBUTING.md", "CONTRIBUTING.en.md"),
    ("SECURITY.md", "SECURITY.en.md"),
    ("CHANGELOG.md", "CHANGELOG.en.md"),
    ("THIRD_PARTY_NOTICES.md", "THIRD_PARTY_NOTICES.en.md"),
    ("NOTICE", "NOTICE.en.md"),
)

# Current root docs scanned for stale active-support claims (excludes historical CHANGELOG* & NOTICE*).
ACTIVE_CLAIM_DOCS = (
    "README.md",
    "README.en.md",
    "CONTRIBUTING.md",
    "CONTRIBUTING.en.md",
    "SECURITY.md",
    "SECURITY.en.md",
    "THIRD_PARTY_NOTICES.md",
    "THIRD_PARTY_NOTICES.en.md",
    "docs/CAPABILITIES.md",
    "docs/CAPABILITIES.en.md",
    "docs/FIRST_LAUNCH.md",
    "docs/FIRST_LAUNCH.en.md",
    ".github/ISSUE_TEMPLATE/bug_report.yml",
    ".github/ISSUE_TEMPLATE/feature_request.yml",
)

STALE_ACTIVE_PATTERNS = (
    re.compile(r"cargo\s+(?:build|test|clippy|deny|run)", re.IGNORECASE),
    re.compile(r"ImageViewer-linux-x64", re.IGNORECASE),
    re.compile(r"ImageViewer-macos-universal", re.IGNORECASE),
    re.compile(r"libgtk-3-dev|libwayland-dev", re.IGNORECASE),
    re.compile(r"v3\.0\.0"),
    re.compile(r"크로스 플랫폼 Rust"),
)

STRINGS_KEY_RE = re.compile(r'^\s*"([^"]+)"\s*=\s*"((?:\\.|[^"\\])*)"\s*;')


def check_retired_paths(root: pathlib.Path) -> list[str]:
    errors: list[str] = []
    for rel in RETIRED_PATHS:
        if (root / rel).exists():
            errors.append(f"Retired path still exists: {rel}")
    return errors


def check_zero_external_swift_deps(root: pathlib.Path) -> list[str]:
    errors: list[str] = []
    package_swift = root / "Package.swift"
    if not package_swift.exists():
        errors.append("Missing Package.swift")
        return errors
    content = package_swift.read_text(encoding="utf-8")
    if re.search(r"\.package\s*\(", content):
        errors.append("Package.swift declares an external .package(...) dependency")
    resolved = root / "Package.resolved"
    if resolved.exists():
        res_text = resolved.read_text(encoding="utf-8")
        if '"identity"' in res_text:
            errors.append("Package.resolved contains external pinned dependencies")
    return errors


def _parse_strings_file(path: pathlib.Path) -> dict[str, str]:
    entries: dict[str, str] = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        match = STRINGS_KEY_RE.match(line)
        if match:
            entries[match.group(1)] = match.group(2)
    return entries


def check_localization_parity(root: pathlib.Path) -> list[str]:
    ko_path = root / "Sources/ImageViewerMacApp/Resources/ko.lproj/Localizable.strings"
    en_path = root / "Sources/ImageViewerMacApp/Resources/en.lproj/Localizable.strings"
    if not ko_path.exists() or not en_path.exists():
        return [f"Missing localization strings file: {ko_path} or {en_path}"]
    ko = _parse_strings_file(ko_path)
    en = _parse_strings_file(en_path)
    errors: list[str] = []
    for key in sorted(set(ko) - set(en)):
        errors.append(f"Localization key missing in en.lproj: {key}")
    for key in sorted(set(en) - set(ko)):
        errors.append(f"Localization key missing in ko.lproj: {key}")
    for key in sorted(set(ko) & set(en)):
        if not ko[key].strip() or not en[key].strip():
            errors.append(f"Empty localization value for key: {key}")
    return errors


def check_bilingual_doc_links(root: pathlib.Path) -> list[str]:
    errors: list[str] = []
    for ko_name, en_name in BILINGUAL_DOC_PAIRS:
        ko_path = root / ko_name
        en_path = root / en_name
        if not ko_path.exists() or not en_path.exists():
            errors.append(f"Missing bilingual doc pair: {ko_name} / {en_name}")
            continue
        ko_text = ko_path.read_text(encoding="utf-8")
        en_text = en_path.read_text(encoding="utf-8")
        if f"({en_name})" not in ko_text:
            errors.append(f"{ko_name} is missing link to counterpart ({en_name})")
        if f"({ko_name})" not in en_text:
            errors.append(f"{en_name} is missing link to counterpart ({ko_name})")
    return errors


def check_stale_active_claims(root: pathlib.Path) -> list[str]:
    errors: list[str] = []
    for rel in ACTIVE_CLAIM_DOCS:
        path = root / rel
        if not path.exists():
            continue
        text = path.read_text(encoding="utf-8")
        for pat in STALE_ACTIVE_PATTERNS:
            match = pat.search(text)
            if match:
                errors.append(f"Stale active claim in {rel}: '{match.group(0)}'")
    return errors


def run_all(root: pathlib.Path) -> list[str]:
    errors: list[str] = []
    errors.extend(check_retired_paths(root))
    errors.extend(check_zero_external_swift_deps(root))
    errors.extend(check_localization_parity(root))
    errors.extend(check_bilingual_doc_links(root))
    errors.extend(check_stale_active_claims(root))
    return errors


def main() -> int:
    root = pathlib.Path(__file__).resolve().parents[2]
    errors = run_all(root)
    if errors:
        for err in errors:
            print(f"FAIL: {err}", file=sys.stderr)
        return 1
    print("OK: Repository governance checks passed (SC-001, SC-002, SC-006, SC-007).")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
