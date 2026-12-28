#!/usr/bin/env python3
"""Builds the file of a release on the development Mac and makes a draft of it on GitHub (019 T148, Constitution "Release Path Gate").

    python3 packaging/verify/release-build.py v2.0.0-alpha.2                         builds the commit of the tag, and makes the draft
    python3 packaging/verify/release-build.py v2.0.0-alpha.2 --add-records <folder>  adds the launch records of the checked Macs to it
                                                                                     (--neo-not-checked: no check was made on the
                                                                                     MacBook Neo; never for one that failed)
    python3 packaging/verify/release-build.py --try 2.0.0-alpha.2                    builds the present commit in the same way, without
                                                                                     a tag and without GitHub, into dist/release-try

It never publishes, and it changes nothing once it sees that a release is published. Only the maintainer publishes, and never while
this command runs: GitHub lets the text of a published release be changed, also with immutable releases. It uses the login of `gh`, and neither shows
nor stores it.
"""

from __future__ import annotations

import argparse
import json
import os
import pathlib
import platform
import re
import shutil
import subprocess
import sys
import tempfile
from typing import Dict, List, Sequence

import release_parts as parts
from release_parts import BUILD, IMAGE, SUMS, Refused

local = parts.load("local-check")

DEVELOPMENT_MAC = "Mac17,2"
AUDIT, GITHUB_ACTIONS = "Governance Audit", 15368
TRIAL = pathlib.Path("dist/release-try")
LOGS = pathlib.Path(".build/release-build")
# What was built here for a tag. The files of a draft prove only that they belong together.
KEPT = pathlib.Path(".build/release-build-records")
NOTES = "notes.md"


# MARK: What a tag needs


def tag_commit(root: pathlib.Path, project: str, tag: str) -> str:
    """The commit that both the tag here and the tag on GitHub name."""
    found = subprocess.run(["git", "--no-replace-objects", "rev-parse", "--verify", "--quiet", f"refs/tags/{tag}^{{commit}}"], cwd=root, capture_output=True, text=True)
    here = found.stdout.strip()
    if not local.is_commit(here):
        raise Refused(f"there is no tag {tag} here; get it with `git fetch origin tag {tag}`")
    answer = local.github(root, f"repos/{project}/git/ref/tags/{tag}")
    # A tag with a text of its own is an object that names the commit.
    for _ in range(3):
        there = answer.get("object") if isinstance(answer, dict) else None
        if not isinstance(there, dict) or not local.is_commit(there.get("sha")):
            raise Refused(f"GitHub gave no usable answer about the tag {tag}")
        if there.get("type") != "tag":
            break
        answer = local.github(root, f"repos/{project}/git/tags/{there['sha']}")
    if there.get("type") != "commit" or there["sha"] != here:
        raise Refused(f"the tag {tag} here and the one on GitHub name different commits")
    return here


def need_main(root: pathlib.Path, project: str, commit: str) -> None:
    answer = local.github(root, f"repos/{project}/compare/{commit}...main")
    if not isinstance(answer, dict) or answer.get("status") not in ("ahead", "identical") or answer.get("behind_by") != 0:
        raise Refused(f"{commit[:12]} is not on main")


def need_full_run(root: pathlib.Path, project: str, commit: str, mac: Dict[str, str]) -> None:
    """The newest status has to be that of a full run of this commit itself, with the tools of now."""
    status = local.latest_status(root, project, commit) or {}
    text = str(status.get("description"))
    if status.get("state") != "success" or not text.startswith(f"{local.FULL}: "):
        raise Refused(f"{commit[:12]} has no passed full run of its own; run `python3 packaging/verify/local-check.py --sign-off` on it")
    for tool in ("Xcode", "Swift"):
        found = re.search(rf"\b{tool} ([0-9.]+)(?:,|$)", text)
        if not found or found.group(1) != version_of(mac[tool]):
            raise Refused(f"the full run of {commit[:12]} did not use the {tool} of now, {version_of(mac[tool])}")


def need_audit(root: pathlib.Path, project: str, commit: str) -> None:
    answer = local.github(root, f"repos/{project}/commits/{commit}/check-runs?per_page=100")
    runs = answer.get("check_runs") if isinstance(answer, dict) else None
    if not isinstance(runs, list) or not all(isinstance(run, dict) for run in runs) or answer.get("total_count") != len(runs):
        raise Refused(f"GitHub gave no full list of the checks of {commit[:12]}")
    ours = [run for run in runs if run.get("name") == AUDIT and (run.get("app") or {}).get("id") == GITHUB_ACTIONS]
    if not ours or any((run.get("status"), run.get("conclusion")) != ("completed", "success") for run in ours):
        raise Refused(f"{AUDIT} has not passed for {commit[:12]}")


def releases(root: pathlib.Path, project: str) -> List[dict]:
    """All of them. Only somebody who can write there sees the drafts."""
    about = local.github(root, f"repos/{project}")
    if not isinstance(about, dict) or (about.get("permissions") or {}).get("push") is not True:
        raise Refused("this login of `gh` cannot write to the project, so it does not see its drafts")
    found: List[dict] = []
    for page in range(1, 100):
        answer = local.github(root, f"repos/{project}/releases?per_page=100&page={page}")
        if not isinstance(answer, list) or not all(isinstance(release, dict) for release in answer):
            raise Refused("GitHub gave no list of releases")
        found += answer
        if len(answer) < 100:
            return found
    raise Refused("GitHub has too many releases")


def with_tag(found: Sequence[dict], tag: str) -> List[dict]:
    return [release for release in found if str(release.get("tag_name")).lower() == tag.lower()]


def commit_for_release(root: pathlib.Path, project: str, tag: str, mac: Dict[str, str]) -> str:
    commit = tag_commit(root, project, tag)
    need_main(root, project, commit)
    need_full_run(root, project, commit, mac)
    need_audit(root, project, commit)
    if with_tag(releases(root, project), tag):
        raise Refused(f"a release or a draft of {tag} exists already")
    return commit


# MARK: The build


def version_of(text: str) -> str:
    """`27.3` of "27.3 Build version 27C47", and `6.4.4` of "Apple Swift version 6.4.4 (…)"."""
    found = re.search(r"(?:^|Swift version )([0-9]+(?:\.[0-9]+)+)", text)
    if not found:
        raise Refused("the version of Xcode or Swift cannot be read")
    return found.group(1)


def build(copy: pathlib.Path, logs: pathlib.Path, commit: str, version: str, tag: str, mac: Dict[str, str]) -> pathlib.Path:
    """The files of the release, in a folder of the copy, which nobody else uses."""
    run = local.Run(copy, logs)
    folder, empty = copy / "dist/release", copy / "dist/no-records"
    for name, command in [
        ("Packaging", ["env", "-u", "GH_TOKEN", "-u", "GITHUB_TOKEN", f"IMAGEVIEWER_VERSION={version}", "bash", "packaging/macos/package-macos.sh"]),
        ("Bundle and entitlements", ["bash", "packaging/verify/assert-macos-bundle.sh", local.APP]),
        ("Release notes", [sys.executable, "packaging/verify/render-release-notes.py", version, str(empty), str(folder / NOTES)]),
    ]:
        folder.mkdir(parents=True, exist_ok=True)
        empty.mkdir(exist_ok=True)
        if not run.finish(local.run_together([run.step(name, command)], copy)):
            raise Refused(f"{name} failed; see {logs}")
    if local.output(["git", "rev-parse", "HEAD"], copy) != commit or local.changed_files(copy):
        raise Refused("the copy of the commit changed during the build")
    shutil.move(str(copy / local.IMAGE), str(folder / IMAGE))
    xcode = re.fullmatch(r"([0-9.]+) Build version (\w+)", mac["Xcode"])
    record = {"tag": tag, "version": version, "commit": commit, "macos": mac["macOS"].split()[0], "xcode": f"{xcode.group(1)} ({xcode.group(2)})" if xcode else "",
              "swift": version_of(mac["Swift"]), "mac_model": mac["Mac"].split(", ")[0], "image_sha256": parts.sha256(folder / IMAGE)}
    (folder / BUILD).write_text(json.dumps(record, indent=2) + "\n", encoding="utf-8")
    (folder / SUMS).write_text("".join(f"{parts.sha256(folder / name)}  {name}\n" for name in (IMAGE, BUILD)), encoding="utf-8")
    parts.files_of_release(folder)
    return folder


# MARK: The draft


def gh(root: pathlib.Path, *arguments: str) -> None:
    """Not tried again, because GitHub may have done a part of it. In a session of its own, as every other program."""
    try:
        done = subprocess.run(["gh", *arguments], cwd=root, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=1800, start_new_session=True)
    except (OSError, subprocess.TimeoutExpired) as error:
        raise Refused(f"`gh` did not end as expected: {type(error).__name__}")
    if done.returncode != 0:
        raise Refused(f"`gh` said: {local.harmless((done.stderr.strip().splitlines() or ['nothing'])[0])}")


def same_text(one: object, other: str) -> bool:
    return isinstance(one, str) and one.replace("\r\n", "\n").strip() == other.strip()


def need_draft(root: pathlib.Path, project: str, tag: str) -> dict:
    found = with_tag(releases(root, project), tag)
    if len(found) != 1 or found[0].get("draft") is not True or found[0].get("tag_name") != tag or not isinstance(found[0].get("id"), int):
        raise Refused(f"there is not exactly one draft of {tag}, or it is published already")
    return found[0]


def need_files(draft: dict, expected: Dict[str, str], others: Sequence[str] = ()) -> None:
    """The draft holds these files with these checksums, and besides them only `others`."""
    assets = {str(asset.get("name")): asset for asset in draft.get("assets") or []}
    if len(assets) != len(draft.get("assets") or []) or set(assets) - set(expected) - set(others):
        raise Refused("the draft holds a file that does not belong there")
    for name, checksum in expected.items():
        asset = assets.get(name) or {}
        if asset.get("state") != "uploaded" or asset.get("digest") != f"sha256:{checksum}":
            raise Refused(f"{name} is not in the draft as it was sent")


IMMUTABLE = "\"Enable release immutability\" is not turned on, or cannot be read"


def is_immutable(root: pathlib.Path, project: str) -> bool:
    """Whether a published release can no longer be changed. The command reads this setting and never changes it."""
    try:
        setting = local.github(root, f"repos/{project}/immutable-releases")
    except local.GitHubError:
        return False
    return isinstance(setting, dict) and setting.get("enabled") is True


def make_draft(root: pathlib.Path, project: str, tag: str, commit: str, version: str, folder: pathlib.Path) -> None:
    names = (IMAGE, SUMS, BUILD)
    before = ["--prerelease"] if "-" in version else []
    try:
        gh(root, "release", "create", tag, *(str(folder / name) for name in names), "--repo", project, "--draft", "--verify-tag",
           "--title", f"ImageViewer {tag}", "--notes-file", str(folder / NOTES), *before)
        draft = need_draft(root, project, tag)
        need_files(draft, {name: parts.sha256(folder / name) for name in names})
        if not same_text(draft.get("body"), (folder / NOTES).read_text(encoding="utf-8")) or draft.get("prerelease") is not bool(before):
            raise Refused("the text of the draft is not the one that was sent")
        if tag_commit(root, project, tag) != commit:
            raise Refused(f"the tag {tag} was moved meanwhile")
    except (Refused, local.GitHubError) as error:
        raise Refused(f"{error}. An unfinished draft of {tag} may be on GitHub: delete it there before the next try")
    print(f"\nSHA-256 of {IMAGE}: {parts.sha256(folder / IMAGE)}")
    print(f"The draft of {tag} is on https://github.com/{project}/releases and is not published.\n"
          "Download its files with a browser on the MacBook Pro and the Mac mini, on the MacBook Neo too when it is there, and run "
          "packaging/verify/release-check.py on each.")
    if not is_immutable(root, project):
        print(f"NOTE: {IMMUTABLE}. Turn it on in the settings before you add the records.")


# MARK: The records


def other_files(folder: pathlib.Path) -> List[str]:
    """What looks like a record and would be passed over, so that the text would say "not checked"."""
    known = {IMAGE, SUMS, BUILD, *(path.name for path in folder.glob("launch-verification-*.json"))}
    return sorted(local.harmless(path.name) for path in folder.iterdir()
                  if path.name not in known and ("launch-verification" in path.name.lower() or path.name.lower().endswith(".json")))


def read_records(folder: pathlib.Path, build_record: Dict[str, str], neo_not_checked: bool = False) -> Dict[str, pathlib.Path]:
    """The file of each checked Mac. A second one, a failed one, or one of another file ends it."""
    found: Dict[str, pathlib.Path] = {}
    neo, neo_record = parts.CHECKED_MACS[parts.NOT_REQUIRED]
    if neo_not_checked and (folder / neo_record).exists():
        raise Refused(f"the folder has a record of the {neo}, so it was checked; leave out --neo-not-checked")
    for path in sorted(folder.glob("launch-verification-*.json")):
        record = parts.read_json(path)
        problems = parts.release_problems(record, build_record)
        if problems:
            advice = "It is no record of this release: make the check again with the files of this draft"
            if not any(problem.startswith("it ") for problem in problems):
                advice = "Do not publish this draft, and do not leave this record out: when the check failed, the cause is corrected first"
            raise Refused(f"{local.harmless(path.name)}: {'; '.join(problems)}. {advice}")
        name = parts.CHECKED_MACS[record["mac_model"]][1]
        if name in found or path.name != name:
            raise Refused(f"{local.harmless(path.name)} is a second record of the same Mac, or has the name of another one")
        found[name] = path
    missing = [title for title, name in parts.CHECKED_MACS.values() if name not in found and not (neo_not_checked and name == neo_record)]
    if missing:
        hint = ". Only when no check was made there, say so with --neo-not-checked" if missing == [neo] else ""
        raise Refused(f"no record of: {', '.join(missing)}{hint}")
    return found


def add_records(root: pathlib.Path, project: str, tag: str, folder: pathlib.Path, neo_not_checked: bool = False) -> None:
    if not folder.is_dir():
        raise Refused(f"{folder.name} is no folder")
    commit = tag_commit(root, project, tag)
    if local.output(["git", "rev-parse", "HEAD"], root) != commit or local.changed_files(root):
        raise Refused(f"check out {tag} without changes first, because the text of the release comes from it")
    if not is_immutable(root, project):
        # Without it, records could still get into a release that somebody publishes in the same moment.
        raise Refused(f"{IMMUTABLE}. Turn it on in the settings first")
    kept = root / KEPT / f"{tag}.json"
    if not kept.is_file():
        raise Refused(f"{KEPT / kept.name} is missing. Run this in the folder where {tag} was built; when it is lost, delete the draft and build again")
    record = parts.checked_build(parts.read_json(kept))
    if (record["tag"], record["commit"]) != (tag, commit):
        raise Refused(f"{KEPT / kept.name} names another tag or commit")
    print(f"Do not publish {tag} before this command has ended.", flush=True)
    draft = need_draft(root, project, tag)
    names = [name for _, name in parts.CHECKED_MACS.values()]
    for asset in draft.get("assets") or []:
        if asset.get("name") in names and asset.get("state") != "uploaded":
            raise Refused(f"an earlier upload of {asset['name']} did not end; delete this file in the draft on GitHub, and run this again")
    text = json.dumps(record, indent=2) + "\n"
    with tempfile.TemporaryDirectory() as name:
        temporary = pathlib.Path(name)
        (temporary / BUILD).write_text(text, encoding="utf-8")
        (temporary / SUMS).write_text(f"{record['image_sha256']}  {IMAGE}\n{parts.sha256(temporary / BUILD)}  {BUILD}\n", encoding="utf-8")
        expected = {IMAGE: record["image_sha256"], **{file: parts.sha256(temporary / file) for file in (BUILD, SUMS)}}
        need_files(draft, expected, names)
        # What is compared is what is sent, also when somebody changes the folder meanwhile.
        copies = temporary / "records"
        copies.mkdir()
        others = other_files(folder)
        if others:
            raise Refused(f"{', '.join(others)} is no file of this release; look at it, and give a record its right name back")
        for path in folder.glob("launch-verification-*.json"):
            shutil.copyfile(path, copies / path.name)
        records = read_records(copies, record, neo_not_checked)
        there = {asset["name"]: asset.get("digest") for asset in draft["assets"] if asset["name"] in names}
        for file, digest in there.items():
            if file not in records:
                raise Refused(f"the draft holds {file}, but the folder does not; put it back into the folder, because the text would leave it out")
            if digest != f"sha256:{parts.sha256(records[file])}":
                raise Refused(f"the draft holds another {file} already")
        subprocess.run([sys.executable, str(root / "packaging/verify/render-release-notes.py"), record["version"], str(copies), str(temporary / NOTES)],
                       check=True, stdout=subprocess.DEVNULL)
        new = [str(path) for file, path in records.items() if file not in there]
        complete = {**expected, **{file: parts.sha256(path) for file, path in records.items()}}
        if new:
            need_draft(root, project, tag)
        try:
            if new:
                gh(root, "release", "upload", tag, *new, "--repo", project)
            # Again, because somebody may have published it or added a file meanwhile. In the moment between this and the change GitHub would still
            # take the text, so the user is asked not to publish now. The text goes to the number of this draft and sends tag_name so GitHub does
            # not replace it with untagged-..., while saying nothing about draft or prerelease state (US2, T036).
            before_patch = need_draft(root, project, tag)
            need_files(before_patch, complete)
            was_prerelease = before_patch.get("prerelease")
            gh(root, "api", "-X", "PATCH", f"repos/{project}/releases/{before_patch['id']}",
               "-F", f"body=@{temporary / NOTES}", "-F", f"tag_name={tag}")
            draft = need_draft(root, project, tag)
            need_files(draft, complete)
            if draft.get("prerelease") != was_prerelease:
                raise Refused("the pre-release mark of the draft changed")
            if not same_text(draft.get("body"), (temporary / NOTES).read_text(encoding="utf-8")):
                raise Refused("the text of the draft is not the one that was sent")
        except (Refused, local.GitHubError) as error:
            raise Refused(f"{error}. The files and the text of {tag} may not belong together now. While it is a draft, do not publish it: look at it, and run this again "
                          "with all records. When it is published already, its text may not name all of them")
    without = [title for title, name in parts.CHECKED_MACS.values() if name not in records]
    if without:
        print(f"Without a record: {', '.join(without)}. The text of the release says that it was not checked. Until you publish, this command can still add one, "
              "from a folder with all records. When a check there fails, do not publish.")
    print("This command does not look for the record of limits-check.py on the Mac mini. A release needs that one too.")
    print(f"The draft of {tag} has the records that a release needs. It is not published; only you publish it.")


# MARK: The command


def clean_environment() -> None:
    local.clean_environment()
    # `gh` would take another project from them, or write what it sends.
    for name in ("GH_DEBUG", "DEBUG", "GH_REPO", "GH_HOST"):
        os.environ.pop(name, None)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter, allow_abbrev=False)
    parser.add_argument("tag", nargs="?")
    parser.add_argument("--try", dest="version", metavar="VERSION")
    parser.add_argument("--add-records", type=pathlib.Path, metavar="FOLDER")
    parser.add_argument("--neo-not-checked", action="store_true", help="no check was made on the MacBook Neo; never for a check that failed")
    options = parser.parse_args()
    if (options.tag is None) == (options.version is None) or (options.version and options.add_records):
        parser.error("name either a tag or --try with a version; --add-records needs a tag")
    if options.neo_not_checked and not options.add_records:
        parser.error("--neo-not-checked belongs to --add-records")
    clean_environment()
    root = pathlib.Path(__file__).resolve().parents[2]
    tag, version = options.tag or "", options.version or (options.tag or "")[1:]
    local.end_cleanly()
    try:
        if platform.system() != "Darwin" or platform.machine() != "arm64":
            raise Refused("this needs the development Mac")
        if not re.fullmatch(parts.VERSION, version, re.ASCII) or tag not in ("", f"v{version}"):
            raise Refused("a tag looks like v2.0.0-alpha.2, and a version like 2.0.0-alpha.2")
        if local.links(root) or (root / LOGS).is_symlink() or (root / TRIAL).is_symlink() or (root / KEPT).is_symlink():
            raise Refused("dist or .build holds a link, and this command would write behind it")
        if options.add_records:
            add_records(root, local.project_on_github(root), tag, options.add_records, options.neo_not_checked)
            return 0
        mac = local.machine(root)
        if mac["Mac"].split(", ")[0] != DEVELOPMENT_MAC:
            raise Refused("a release is built only on the development Mac")
        if tag:
            project = local.project_on_github(root)
            commit = commit_for_release(root, project, tag, mac)
        else:
            if local.changed_files(root):
                raise Refused("commit or remove the changes first; the record names a commit")
            commit = mac["Commit"]
        print(f"Building {version} from {commit}", flush=True)
        logs = local.new_logs(root, LOGS)
        with local.new_copy(root, commit) as copy:
            folder = build(copy, logs, commit, version, tag, mac)
            if tag:
                # The build took a while, and the tag or a check can be another one now.
                if commit_for_release(root, project, tag, mac) != commit:
                    raise Refused(f"the tag {tag} was moved during the build")
                (root / KEPT).mkdir(parents=True, exist_ok=True)
                shutil.copyfile(folder / BUILD, root / KEPT / f"{tag}.json")
                make_draft(root, project, tag, commit, version, folder)
            else:
                shutil.rmtree(root / TRIAL, ignore_errors=True)
                (root / TRIAL).parent.mkdir(exist_ok=True)
                shutil.move(str(folder), str(root / TRIAL))
                print(f"\nA trial of {version} is in {TRIAL}. GitHub was not asked, and nothing was uploaded.")
        return 0
    except (Refused, local.GitHubError) as error:
        print(f"REFUSED: {error}", file=sys.stderr)
    except (OSError, subprocess.CalledProcessError) as error:
        print(f"FAIL: {local.harmless(str(error))}", file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main())
