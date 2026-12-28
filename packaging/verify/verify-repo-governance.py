#!/usr/bin/env python3
"""Repository governance verifier for macOS-native ImageViewer (Constitution v8.0.0).

Checks:
- SC-001: Zero retired Rust/Linux/Android/Intel paths on main.
- SC-002: Zero stale claims of active Linux/Android/Intel/Rust support in current root docs
  (excluding historical CHANGELOG* and NOTICE*).
- SC-006: Synchronized Korean/English root doc pairs with bidirectional links and ko/en string parity.
- SC-007: Zero external Swift package dependencies in Package.swift / Package.resolved.
- 018 US1, 019 T160: macOS 27.3+ platform baseline. `LSMinimumSystemVersion` 27.3 in both plist templates, `.macOS("27.3")` in Package.swift, no
  support claims for macOS 15 or 26 in current docs, and no `#available` guard at or below the baseline.
- 019 FR-019, FR-021: no network entitlement for the app or the helper, and `Vision` only in the isolated helper.
- 019 T146 (Constitution v7.0.0): GitHub runs these checks on Linux and no macOS job, and the tests of the checks that need
  macOS or Xcode are kept apart. See `check_division_of_checks` and `check_tests_of_the_checks`.
- No specification and no setting of an agent is published. See `check_private_folders`.
"""

from __future__ import annotations

import ast
import pathlib
import plistlib
import re
import subprocess
import sys
from xml.parsers.expat import ExpatError

RETIRED_PATHS = (
    "Cargo.toml",
    "Cargo.lock",
    "deny.toml",
    "crates",
    "packaging/linux",
    "packaging/verify/component-count.sh",
)

# Specifications, plans, and the settings of the agents. They have a history of their own (.meta.git) on the Mac of the maintainer.
PRIVATE_FOLDERS = (".agents", ".claude", ".specify", "specs", ".meta.git")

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

# 018 US1: platform baseline (data-model.md §8 `PlatformBaseline`).
BASELINE_MIN_OS = "27.3"
BASELINE = tuple(map(int, BASELINE_MIN_OS.split(".")))
BASELINE_PLIST_TEMPLATES = (
    "packaging/macos/Info.plist.in",
    "packaging/macos/DecoderService.Info.plist.in",
    "packaging/macos/FileReaderService.Info.plist.in",
)
PACKAGE_PLATFORMS_RE = re.compile(r"\bplatforms:\s*\[(.*?)\]", re.DOTALL)
# Claims that an older version is *supported*, also an older 27. Statements that it is excluded ("macOS 27.2 이하",
# "and earlier", "27.0부터 27.2까지") do not match. In doubt it refuses, because a text can say the same in other words.
OLD_SUPPORT_CLAIM_RE = re.compile(
    r"(?:최소 `?macOS (?:15|26|27(?:\.[0-2](?:\.\d+)?)?)(?![.\d]))|macOS (?:15|26|27(?:\.[0-2](?:\.\d+)?)?)(?![.\d])\s*(?:\(?(?:Sequoia|Tahoe)\)?)?`?\s*(?:\(`?arm64`?\)\s*)?(?:\+|이상|부터(?!\s*`?(?:macOS )?27\.[0-2](?:\.\d+)?`?까지)|(?:or|and) (?:later|newer|above)|를 최소|을 최소|is the minimum)"
)
PLATFORM_CLAIM_DOCS = (*ACTIVE_CLAIM_DOCS, "packaging/release-notes.md.in")
AVAILABLE_RE = re.compile(r"[#@](?:un)?available\s*\(([^)]{0,500})\)")
# One that this check does not read, because nothing closes it soon.
AVAILABLE_OPEN_RE = re.compile(r"[#@](?:un)?available\s*\((?![^)]{0,500}\))")
AVAILABLE_MACOS_RE = re.compile(r"\b(?:(?:macOS|OSX)(?:ApplicationExtension)?|anyAppleOS)(?:\s+|\s*,[^)]*?\bintroduced\s*:\s*)(\d+(?:\.\d+)*)")

# 019 T163, Constitution "Target Devices": the public texts name every target Mac.
BUG_REPORT, RELEASE_NOTES = ".github/ISSUE_TEMPLATE/bug_report.yml", "packaging/release-notes.md.in"
NAMED_MACS = ("MacBook Pro 14-inch (M5)", "MacBook Air (M5)", "MacBook Neo", "Mac mini (M1)")
MACS_NAMED_IN = (BUG_REPORT, *(f"{name}{end}" for name in ("README", "CONTRIBUTING", "SECURITY", "docs/CAPABILITIES", "docs/FIRST_LAUNCH") for end in (".md", ".en.md")))

STRINGS_KEY_RE = re.compile(r'^\s*"([^"]+)"\s*=\s*"((?:\\.|[^"\\])*)"\s*;')


def check_retired_paths(root: pathlib.Path) -> list[str]:
    errors: list[str] = []
    for rel in RETIRED_PATHS:
        if (root / rel).exists():
            errors.append(f"Retired path still exists: {rel}")
    return errors


def _is_private_negation(line: str, private_lower: set[str]) -> bool:
    stripped = line.strip()
    if not stripped.startswith("!"):
        return False
    target = stripped[1:].lstrip("/")
    return any(part.lower() in private_lower for part in pathlib.PurePosixPath(target).parts)


def check_private_folders(root: pathlib.Path) -> list[str]:
    """No file of these folders is in the public history, and `.gitignore` keeps them out of the next commit."""
    gitignore_path = root / ".gitignore"
    ignored = gitignore_path.read_text(encoding="utf-8").splitlines() if gitignore_path.is_file() else []
    private_lower = {name.lower() for name in PRIVATE_FOLDERS}
    has_git = (root / ".git").exists()
    errors: list[str] = []

    if has_git:
        raw = subprocess.run(["git", "ls-files", "-z"], cwd=root, check=True, capture_output=True).stdout
        tracked = [entry for entry in raw.decode("utf-8", errors="surrogateescape").split("\0") if entry]
        flagged: dict[str, str] = {}
        for entry in tracked:
            for part in pathlib.PurePosixPath(entry).parts:
                low = part.lower()
                if low in private_lower and low not in flagged:
                    flagged[low] = part
        for name in PRIVATE_FOLDERS:
            if name.lower() in flagged:
                errors.append(f"{flagged[name.lower()]}/ is private and must not be committed here")
    else:
        for name in PRIVATE_FOLDERS:
            candidate = root / name
            if candidate.exists() or candidate.is_symlink():  # a copy of a commit has nothing else
                errors.append(f"{name}/ is private and must not be committed here")

    for name in PRIVATE_FOLDERS:
        if f"{name}/" not in ignored:
            errors.append(f".gitignore does not name the private folder {name}/")
    for line in ignored:
        if _is_private_negation(line, private_lower):
            errors.append(f".gitignore must not negate a private folder: {line.strip()}")
    if has_git:
        for name in PRIVATE_FOLDERS:
            probe = subprocess.run(
                ["git", "check-ignore", "--no-index", "-q", f"{name}/_probe"],
                cwd=root,
                capture_output=True,
            )
            if probe.returncode not in (0, 1):
                raise subprocess.CalledProcessError(probe.returncode, probe.args, probe.stdout, probe.stderr)
            if probe.returncode == 1:
                errors.append(f".gitignore does not effectively ignore {name}/")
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


def check_platform_baseline(root: pathlib.Path) -> list[str]:
    """018 US1 / FR-001–FR-004: enforce the macOS 27.3+ baseline (contract C10, 019 T160)."""
    errors: list[str] = []

    for rel in BASELINE_PLIST_TEMPLATES:
        path = root / rel
        if not path.exists():
            errors.append(f"Missing plist template: {rel}")
            continue
        try:
            text = path.read_text(encoding="utf-8")
            if "<![CDATA[" in text or "&#" in text:
                raise ValueError("another way to write a key")
            first, *others = text.split("<!--")
            if len(re.findall(r"<key>\s*LSMinimumSystemVersion\s*</key>", first + "".join(part.partition("-->")[2] for part in others))) != 1:
                raise ValueError("not exactly one")
            found = plistlib.loads(path.read_bytes(), fmt=plistlib.FMT_XML).get("LSMinimumSystemVersion")
        except (ValueError, AttributeError, IndexError, ExpatError) as error:
            found = f"no readable plist ({type(error).__name__})"
        if found != BASELINE_MIN_OS:
            errors.append(f"{rel}: LSMinimumSystemVersion must be {BASELINE_MIN_OS}, found {found!r}")

    bundle_check = root / "packaging/verify/assert-macos-bundle.sh"
    if bundle_check.exists() and re.findall(r"EXPECTED_MIN_OS=(.*)", bundle_check.read_text(encoding="utf-8")) != [f'"{BASELINE_MIN_OS}"']:
        errors.append(f'packaging/verify/assert-macos-bundle.sh must set EXPECTED_MIN_OS="{BASELINE_MIN_OS}" once')

    package_swift = root / "Package.swift"
    if package_swift.exists():
        text = package_swift.read_text(encoding="utf-8")
        # The word may stand there only once and in no comment, because this reads the text and not its meaning.
        plain = len(re.findall(r"\bplatforms\b", text)) == 1 and "/*" not in text and not re.search(r"//.*\bplatforms\b", text)
        found = PACKAGE_PLATFORMS_RE.findall(text) if plain else []
        platforms = [part.strip() for text in found for part in text.split(",") if part.strip()]
        if platforms != [f'.macOS("{BASELINE_MIN_OS}")']:
            errors.append(f'Package.swift must declare platforms [.macOS("{BASELINE_MIN_OS}")], found {platforms or "none"}')

    for rel in PLATFORM_CLAIM_DOCS:
        path = root / rel
        if not path.exists():
            continue
        for match in OLD_SUPPORT_CLAIM_RE.finditer(path.read_text(encoding="utf-8")):
            errors.append(f"Stale support claim in {rel}: '{match.group(0)}' (baseline is macOS {BASELINE_MIN_OS})")

    sources = root / "Sources"
    if sources.is_dir():
        for path in sorted(sources.rglob("*.swift")):
            text = path.read_text(encoding="utf-8")
            for guard in AVAILABLE_OPEN_RE.finditer(text):
                errors.append(f"{path.relative_to(root)}:{text.count(chr(10), 0, guard.start()) + 1} has an availability check that is too long to read (FR-003)")
                break
            for guard in AVAILABLE_RE.finditer(text):
                for version in AVAILABLE_MACOS_RE.findall(guard.group(1)):
                    # `27.3.0` is `27.3`.
                    if tuple(map(int, re.sub(r"(?:\.0+)+$", "", version).split("."))) <= BASELINE:
                        rel, lineno = path.relative_to(root), text.count("\n", 0, guard.start()) + 1
                        errors.append(f"{rel}:{lineno} has an availability check for macOS {version} at or below the macOS {BASELINE_MIN_OS} baseline (FR-003)")
    return errors


def check_target_devices(root: pathlib.Path) -> list[str]:
    """019 T163: a report of a fault names the Mac and its macOS, and the release notes and the public documents name the Macs."""
    errors: list[str] = []
    texts = {rel: (root / rel).read_text(encoding="utf-8") if (root / rel).exists() else "" for rel in (BUG_REPORT, RELEASE_NOTES)}
    if not texts[BUG_REPORT]:
        errors.append(f"Missing {BUG_REPORT}")
    else:
        fields = re.split(r"^  - ", texts[BUG_REPORT], flags=re.MULTILINE)
        for name, meaning in (("mac", "the model of the Mac"), ("macos", "the version of macOS")):
            if not any(re.search(rf"^    id: {name}$", field, re.MULTILINE) and re.search(r"^      required: true$", field, re.MULTILINE) for field in fields):
                errors.append(f"{BUG_REPORT} must ask for {meaning} in a required field `{name}`")
        if re.search(r"\biOS\b", texts[BUG_REPORT]):
            errors.append(f"{BUG_REPORT} offers iOS, which is not supported")
    if not texts[RELEASE_NOTES]:
        errors.append(f"Missing {RELEASE_NOTES}")
    else:
        errors.extend(f"{RELEASE_NOTES} does not name the {mac}" for mac in NAMED_MACS if mac not in texts[RELEASE_NOTES])
    for rel in MACS_NAMED_IN:
        text = (root / rel).read_text(encoding="utf-8") if (root / rel).is_file() else ""
        # Without the chip, because the two languages write it in different ways.
        errors.extend(f"{rel} does not name the {mac}" for mac in (name.split(" (")[0].removesuffix(" 14-inch") for name in NAMED_MACS) if text and mac not in text)
    return errors


ENTITLEMENTS = (
    "packaging/macos/ImageViewer.entitlements",
    "packaging/macos/DecoderService.entitlements",
    "packaging/macos/FileReaderService.entitlements",
)
FILE_READER_FORBIDDEN_RE = re.compile(
    r"\bwrite\s*\(\s*to\s*:"
    r"|\bcreateFile\s*\("
    r"|\bcreateDirectory\s*\("
    r"|\bremoveItem\s*\("
    r"|\bmoveItem\s*\("
    r"|\bcopyItem\s*\("
    r"|\btrashItem\s*\("
    r"|\bunlink\s*\("
    r"|\brename\s*\("
    r"|\bO_WRONLY\b"
    r"|\bO_RDWR\b"
    r"|\bO_CREAT\b"
    r"|\bO_TRUNC\b"
)


def check_file_reader_boundary(root: pathlib.Path) -> list[str]:
    """027 R3, T060: FileReaderService.xpc has app-sandbox alone and zero write/move/delete/image-parse/Vision calls."""
    errors: list[str] = []
    ent_rel = "packaging/macos/FileReaderService.entitlements"
    try:
        with (root / ent_rel).open("rb") as file:
            rights = plistlib.load(file)
    except (OSError, ValueError, plistlib.InvalidFileException) as error:
        errors.append(f"{ent_rel} cannot be read: {type(error).__name__}")
    else:
        if rights != {"com.apple.security.app-sandbox": True}:
            errors.append(f"{ent_rel} must contain only com.apple.security.app-sandbox = true, got {sorted(rights)}")
    targets: list[pathlib.Path] = []
    service_dir = root / "Sources/ImageViewerFileReaderService"
    if service_dir.is_dir():
        targets.extend(sorted(service_dir.rglob("*.swift")))
    disk_reading = root / "Sources/ImageViewerCore/IPC/DiskReading.swift"
    if disk_reading.is_file():
        targets.append(disk_reading)
    for path in targets:
        rel = path.relative_to(root)
        text = path.read_text(encoding="utf-8")
        code = LINE_COMMENT_RE.sub("", text)
        for lineno, line in enumerate(text.splitlines(), start=1):
            if VISION_IMPORT_RE.search(line):
                errors.append(f"{rel}:{lineno} imports Vision in read-only file reader")
        errors.extend(f"{rel}:{code.count(chr(10), 0, m.start()) + 1} parses a picture in read-only file reader" for m in PICTURE_PARSING_RE.finditer(code))
        errors.extend(f"{rel}:{code.count(chr(10), 0, m.start()) + 1} writes/moves/deletes in read-only file reader ({m.group(0)})" for m in FILE_READER_FORBIDDEN_RE.finditer(code))
    return errors
VISION_IMPORT_RE = re.compile(r"(?:^|;)\s*(?:@\w+\s+)*(?:(?:public|package|internal|fileprivate|private)\s+)?import\s+(?:\w+\s+)?Vision(?:Kit)?\b")
# Calls that parse a picture (019 T193, Constitution VII). `NSImage(cgImage:)` and others for a decoded picture do not match.
# A net against mistakes: a type alias or `CIFilter(imageURL:)`, for example, passes, so a review still looks for them.
PICTURE_TYPE = r"\b(?:NSImage|CIImage|NSBitmapImageRep|NSImageRep)\b"
PICTURE_SOURCE = r"\(\s*(?:contentsOf|contentsOfFile|byReferencing|byReferencingFile|data|dataIgnoringOrientation|pasteboard)\s*:"
PICTURE_PARSING_RE = re.compile(
    r"\bCGImageSourceCreate(?:WithURL|WithDataProvider|WithData|Incremental)\b"
    r"|\bCGAnimateImage(?:AtURL|Data)WithBlock\b"
    rf"|{PICTURE_TYPE}(?:\s*\.\s*init)?\s*{PICTURE_SOURCE}"
    rf"|:\s*{PICTURE_TYPE}[?!]?\s*=\s*(?:try[?!]?\s+)?(?:await\s+)?\.init\s*{PICTURE_SOURCE}"
    rf"|{PICTURE_TYPE}\s*\.\s*imageReps\s*\("
    r"|\bCGImage(?:\s*\.\s*init)?\s*\(\s*(?:jpeg|png)DataProviderSource\s*:"
    r"|\bnewTextures?\s*\(\s*(?:URLs?|data)\s*:"
    r"|\bCIRAWFilter\b"
)
# The space before keeps the `//` of an address in a text.
LINE_COMMENT_RE = re.compile(r"(?m)(?:^|(?<=\s))//.*$")


def check_recognition_boundary(root: pathlib.Path) -> list[str]:
    """019 FR-019, FR-021: recognition needs no network and reads untrusted pictures only in the isolated helper."""
    errors: list[str] = []
    for rel in ENTITLEMENTS:
        try:
            with (root / rel).open("rb") as file:
                rights = plistlib.load(file)
        except (OSError, ValueError, plistlib.InvalidFileException) as error:
            errors.append(f"{rel} cannot be read: {type(error).__name__}")
            continue
        errors.extend(f"{rel} must not have the network entitlement {key}" for key in rights if key.startswith("com.apple.security.network"))
    for path in sorted((root / "Sources").rglob("*.swift")):
        rel = path.relative_to(root)
        if rel.parts[1] == "ImageViewerDecoderService":
            continue
        text = path.read_text(encoding="utf-8")
        for lineno, line in enumerate(text.splitlines(), start=1):
            if VISION_IMPORT_RE.search(line):
                errors.append(f"{rel}:{lineno} imports Vision outside Sources/ImageViewerDecoderService")
        code = LINE_COMMENT_RE.sub("", text)
        errors.extend(f"{rel}:{code.count(chr(10), 0, call.start()) + 1} parses a picture outside Sources/ImageViewerDecoderService" for call in PICTURE_PARSING_RE.finditer(code))
    return errors


# The ruleset of `main` requires the job of this name.
AUDIT_WORKFLOW, AUDIT_JOB = "dependency-audit.yml", "Governance Audit"
AUDIT_COMMANDS = ("python3 -m unittest discover -s packaging/verify -p 'test_*.py' -v", "python3 packaging/verify/verify-repo-governance.py")
# All that this job does. Every other line could change the checks, or let the job pass without them.
AUDIT_STEPS = re.compile("\n".join(["    steps:", r"      - uses: actions/checkout@[0-9a-f]{40}",
                                    *(line for name, command in zip(("Run the tests of the checks", "Verify repository governance"), AUDIT_COMMANDS)
                                      for line in (re.escape(f"      - name: {name}"), re.escape(f"        run: {command}")))]))
# A fixed version, because GitHub moves `ubuntu-latest` to another system without a change here.
RUNNER = "ubuntu-24.04"
APPLE_COMMAND_RE = re.compile(r"\b(?:swift|swiftc|xcodebuild|xcrun)\b")
# YAML has many spellings for one thing, so only these are known, and everything else is refused (019 T153). `pull_request_target`,
# `workflow_run`, `issue_comment`, and others would give a change or a word from outside the rights of the project.
TRIGGERS = {"push", "pull_request", "schedule", "workflow_dispatch"}
WORKFLOW_KEYS = {"name", "on", "permissions", "jobs"}
JOB_KEYS = {"name", "runs-on", "needs", "if", "permissions", "timeout-minutes", "steps"}
# In the required job, whose failure has to count and whose commands have to run as they are written.
AUDIT_JOB_KEYS, AUDIT_STEP_KEYS = {"name", "runs-on", "timeout-minutes", "steps"}, {"name", "uses", "run"}
KEY_RE = re.compile(r"\s*([\w-]+):")
# An entry of a list, a key, or both, with a value in one line: plain, in quotes without an escape or a `#`, a simple list, or `{}`.
VALUE = r"""(?:[^\s"'\[\]{}&*!|>%@`?#,:-](?:[^#:]|(?<=\S)#|:(?=\S))*|'[^'#]*'|"[^"\\#]*"|\[[\w ./*,-]*\]|\{\})"""
LINE_RE = re.compile(rf" *(?:- )?(?:[A-Za-z][\w-]*:(?: +{VALUE})?|(?<=- ){VALUE})(?: +#.*)? *")
ACTION_RE = re.compile(r"[\w-]+/[\w./-]+@[0-9a-f]{40}")


def _blocks(text: str, indent: int) -> dict[str, str]:
    """The keys at one depth of a workflow, each with its text. Enough for the plain YAML used here, without a package."""
    blocks: dict[str, str] = {}
    key = None
    for line in text.splitlines():
        # An empty line, or one that held only a comment, ends nothing.
        if not line.strip():
            continue
        depth = len(line) - len(line.lstrip())
        match = KEY_RE.match(line)
        if depth == indent and match:
            key = match.group(1)
            blocks[key] = line + "\n"
        elif depth < indent:
            key = None
        elif key is not None:
            blocks[key] += line + "\n"
    return blocks


def _value(job: str, key: str, indent: int = 4) -> str | None:
    """A one-line value of a job, such as its `name`."""
    text = _blocks(job, indent).get(key)
    return None if text is None else text.split(":", 1)[1].strip()


def _unread(text: str, indent: int) -> list[str]:
    """Lines at one depth, or above it, that are no plain key. What they start would be missed."""
    lines = [line for line in text.splitlines()[1:] if line.strip()]
    return [line.strip() for line in lines if len(line) - len(line.lstrip()) <= indent and not KEY_RE.match(line)]


def _check_workflow(name: str, text: str) -> list[str]:
    """What holds for every workflow: Linux only, nothing of Xcode, no right to write, and only what this check knows."""
    errors: list[str] = []
    top = _blocks(text, 0)
    jobs = _blocks(top.get("jobs", ""), 2)
    if not jobs or _unread("\n" + text, 0) or _unread(top.get("jobs", ""), 2):
        errors.append(f"{name}: its jobs cannot be read here; write them as plain keys, two spaces deep")
    for key, job in jobs.items():
        runner = _value(job, "runs-on")
        if runner != RUNNER:
            errors.append(f"{name}: job '{key}' runs on {runner!r}; every job of GitHub runs on {RUNNER}, and none on macOS")
    if APPLE_COMMAND_RE.search(text):
        errors.append(f"{name} calls Swift or Xcode; that belongs on the development Mac (packaging/verify/local-check.py)")
    unknown = [*sorted(set(top) - WORKFLOW_KEYS), *(f"{key}: {word}" for key, job in jobs.items() for word in sorted(set(_blocks(job, 4)) - JOB_KEYS))]
    errors += [f"{name} uses '{word}', which this check does not know" for word in unknown]
    errors += [f"{name}: the job '{key}' cannot be read here; write its keys four spaces deep" for key, job in jobs.items() if _unread(job, 4)]
    if "permissions" not in top:
        errors.append(f"{name} names no permissions, so the setting of the repository decides whether it can write")
    for text_of_rights in [top.get("permissions", ""), *(_blocks(job, 4).get("permissions", "") for job in jobs.values())]:
        rights = [line.strip() for line in text_of_rights.splitlines() if line.strip()]
        if rights not in ([], ["permissions: {}"], ["permissions:", "contents: read"]):
            errors.append(f"{name} asks for more than 'contents: read'; no workflow needs write access or anything else")
    triggers = _blocks(top.get("on", ""), 2)
    if not triggers or _unread(top["on"], 2):
        errors.append(f"{name}: its triggers cannot be read here; write them as plain keys below 'on:', two spaces deep")
    for trigger in sorted(set(triggers) - TRIGGERS):
        errors.append(f"{name}: {trigger} is not allowed; it can give a change or a word from outside the rights of the project")
    for action in re.findall(r"^\s*(?:- )?uses:\s*(.*?)\s*$", text, re.MULTILINE | re.IGNORECASE):
        if not ACTION_RE.fullmatch(action):
            errors.append(f"{name}: '{action}' is not pinned to a full commit")
    return errors


def _unknown_lines(text: str) -> list[str]:
    """Lines that are not written as plainly as `LINE_RE` says, two spaces deep each, with every key once, and none that is a part
    of the value before it. A reader, or this check, could miss what they mean."""
    found = []
    keys: dict[int, set[str]] = {}
    # The next line may start this deep. In YAML a value goes on in every deeper line, also when that looks like a key or an entry.
    deepest = 0
    for line in text.split("\n"):
        # Also in a comment: some invisible characters end it in YAML, and what follows is read as keys.
        if not line.isprintable():
            found.append(line)
            continue
        if not line.strip() or line.lstrip(" ").startswith("#"):
            continue
        entry = re.match(r"( *)(- )?([\w-]*)", line)
        depth = len(entry.group(1)) + len(entry.group(2) or "")
        # What is deeper belongs to an earlier key, and so does what is as deep as a new entry of a list.
        keys = {at: known for at, known in keys.items() if at < depth or (at == depth and not entry.group(2))}
        key = entry.group(3) if KEY_RE.match(line[depth:]) else ""
        goes_on = len(entry.group(1)) > deepest
        if key:
            deepest = len(line) if re.fullmatch(r"[\w-]+:(?: +#.*)? *", line[depth:]) else depth
        else:
            deepest = len(entry.group(1))
        if goes_on or depth % 2 or key in keys.get(depth, ()) or not LINE_RE.fullmatch(line):
            found.append(line)
        elif key:
            keys.setdefault(depth, set()).add(key)
    return found


def _check_audit(text: str) -> list[str]:
    """The one check that the ruleset requires runs for every pull request and on `main`, and cannot pass without its work."""
    errors: list[str] = []
    top = _blocks(text, 0)
    job = next((job for job in _blocks(top.get("jobs", ""), 2).values() if _value(job, "name") == AUDIT_JOB), None)
    if job is None:
        return [f"{AUDIT_WORKFLOW} has no job named '{AUDIT_JOB}', which the ruleset of main requires"]
    keys = _blocks(job, 4)
    steps = re.findall(r"^\s*(?:- )?([\w-]+):", keys.get("steps", "").partition("\n")[2], re.MULTILINE)
    for key in sorted((set(keys) - AUDIT_JOB_KEYS) | (set(steps) - AUDIT_STEP_KEYS)):
        errors.append(f"{AUDIT_WORKFLOW}: '{AUDIT_JOB}' has '{key}'; GitHub counts a skipped job or an ignored failure as passed, and another shell runs nothing")
    runs = re.findall(r"^\s*(?:- )?run: (.*?)\s*$", job, re.MULTILINE)
    errors += [f"{AUDIT_WORKFLOW}: '{AUDIT_JOB}' does not run exactly `{command}`" for command in AUDIT_COMMANDS if command not in runs]
    if not AUDIT_STEPS.fullmatch("\n".join(line.rstrip() for line in keys.get("steps", "").splitlines())):
        errors.append(f"{AUDIT_WORKFLOW}: '{AUDIT_JOB}' may only check out the commit and run its two commands, in exactly the lines of AUDIT_STEPS "
                      "(packaging/verify/verify-repo-governance.py); another line could change the checks")
    triggers = _blocks(top.get("on", ""), 2)
    for trigger, reason in (("pull_request", "every pull request to main needs it"),
                            ("push", "only main, otherwise a commit of a pull request is checked twice")):
        filters = _blocks(triggers.get(trigger, ""), 4)
        if trigger not in triggers or set(filters) != {"branches"} or _value(triggers[trigger], "branches") not in ("[ main ]", "[main]"):
            errors.append(f"{AUDIT_WORKFLOW}: '{trigger}' must have 'branches: [ main ]' and no other filter ({reason})")
    return errors


def check_division_of_checks(root: pathlib.Path) -> list[str]:
    """019 T146 (Constitution v7.0.0 "GitHub checks (merge gate)", "No macOS job on GitHub")."""
    errors: list[str] = []
    files = [path for path in sorted((root / ".github/workflows").glob("*")) if path.suffix.lower() in (".yml", ".yaml")]
    errors.extend(f"{path.name} must end in .yml or .yaml, in small letters" for path in files if path.suffix not in (".yml", ".yaml"))
    written = {path.name: path.read_bytes().decode("utf-8") for path in files}
    texts = {name: "\n".join(re.sub(r"(^|\s)#.*", "", line) for line in text.splitlines()) for name, text in written.items()}
    for name, text in texts.items():
        errors.extend(f"{name} has a line that cannot be read here: {ascii(line.strip())}. Write one key or entry in each line, with a value in the same "
                      "line, one command for each 'run', no quotes in a list, and no invisible character; several commands belong in a script in "
                      "packaging/" for line in _unknown_lines(written[name]))
        errors.extend(_check_workflow(name, text))
    names = [(file, (_value(job, "name") or "").strip("'\"")) for file, text in texts.items() for job in _blocks(_blocks(text, 0).get("jobs", ""), 2).values()]
    errors.extend(f"{file}: the name of a job is '{name}'; write it out, because the ruleset of main knows only the name" for file, name in names if "${{" in name)
    # GitHub does not distinguish upper and lower case in the name of a status.
    if len(same := [file for file, name in names if name.lower() == AUDIT_JOB.lower()]) > 1:
        errors.append(f"{', '.join(same)}: more than one job has the name '{AUDIT_JOB}', and one that does nothing could pass for the other")
    if AUDIT_WORKFLOW in texts:
        errors.extend(_check_audit(texts[AUDIT_WORKFLOW]))
    else:
        errors.append(f"{AUDIT_WORKFLOW} is missing")
    return errors


# Tools that Linux does not have, and `swift`, whose version on GitHub is not that of the development Mac.
MAC_TOOLS = {"codesign", "ditto", "footprint", "hdiutil", "launchctl", "lipo", "open", "osascript", "otool", "PlistBuddy", "plutil", "pmset", "security",
             "spctl", "sw_vers", "swift", "swiftc", "sysctl", "xcodebuild", "xcrun"}
SKIPPING = {"skip", "skipIf", "skipUnless", "skipTest", "SkipTest", "expectedFailure"}
RUNNING_CALLS = {"Popen", "call", "check_call", "check_output", "output", "run", "system"}


def _first_word(node: ast.expr | None) -> str:
    """The program of a command that is written out, as a list or as one text."""
    if isinstance(node, (ast.List, ast.Tuple)):
        node = node.elts[0] if node.elts else None
    text = node.value if isinstance(node, ast.Constant) and isinstance(node.value, str) else ""
    return pathlib.PurePosixPath(text.split()[0]).name if text.split() else ""


def check_tests_of_the_checks(root: pathlib.Path) -> list[str]:
    """019 T146: `test_*.py` needs only Python, Git, and a shell, and runs on GitHub too. `mac_test_*.py` runs in the local full
    run. Neither skips itself, because a skipped test looks like one that has passed. Finds commands that a test writes out."""
    errors: list[str] = []
    folder = root / "packaging/verify"
    for path in sorted([*folder.glob("test_*.py"), *folder.glob("mac_test_*.py")]):
        rel = path.relative_to(root)
        for node in ast.walk(ast.parse(path.read_text(encoding="utf-8"))):
            name = node.attr if isinstance(node, ast.Attribute) else node.id if isinstance(node, ast.Name) else ""
            line = getattr(node, "lineno", 0)
            if isinstance(node, ast.ImportFrom):
                name = next((alias.name for alias in node.names if alias.name in SKIPPING), "")
            if name in SKIPPING:
                errors.append(f"{rel}:{line} can skip itself ({name}); a test that needs macOS belongs in mac_test_*.py")
            if not isinstance(node, ast.Call) or path.name.startswith("mac_"):
                continue
            called = node.func.attr if isinstance(node.func, ast.Attribute) else getattr(node.func, "id", "")
            command = node.args[0] if node.args else next((word.value for word in node.keywords if word.arg == "args"), None)
            if called in RUNNING_CALLS and _first_word(command) in MAC_TOOLS:
                errors.append(f"{rel}:{node.lineno} runs {_first_word(command)}, which Linux does not have; it belongs in mac_test_*.py")
    return errors


def run_all(root: pathlib.Path) -> list[str]:
    errors: list[str] = []
    errors.extend(check_retired_paths(root))
    errors.extend(check_private_folders(root))
    errors.extend(check_zero_external_swift_deps(root))
    errors.extend(check_localization_parity(root))
    errors.extend(check_bilingual_doc_links(root))
    errors.extend(check_stale_active_claims(root))
    errors.extend(check_platform_baseline(root))
    errors.extend(check_target_devices(root))
    errors.extend(check_recognition_boundary(root))
    errors.extend(check_file_reader_boundary(root))
    errors.extend(check_division_of_checks(root))
    errors.extend(check_tests_of_the_checks(root))
    return errors


def main() -> int:
    root = pathlib.Path(__file__).resolve().parents[2]
    errors = run_all(root)
    if errors:
        for err in errors:
            print(f"FAIL: {err}", file=sys.stderr)
        return 1
    print("OK: Repository governance checks passed (SC-001, SC-002, SC-006, SC-007, macOS 27.3 baseline, target devices, 019 recognition boundary and division of checks).")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
