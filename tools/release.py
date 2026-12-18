#!/usr/bin/env python3
"""Build release assets for AntiMark Guard and a GitHub Release update feed.

Typical use (after creating an empty GitHub repo and pushing this source):

    python tools/release.py --repo OWNER/REPO --tag v0.1.5

The script:
  * embeds updateJson=https://github.com/OWNER/REPO/releases/latest/download/update.json
    into module.prop inside the flashable zip;
  * writes dist/release/<tag>/ with the zip, update.json, changelog.md and SHA256SUMS;
  * update.json uses the Magisk/KernelSU fields version, versionCode, zipUrl, changelog.
No credentials or network access are needed by this script.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MODULE = ROOT / "module"
DIST = ROOT / "dist"
CHANGELOG = ROOT / "CHANGELOG.md"
REPO_RE = re.compile(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+")


def fail(message: str) -> None:
    print(f"release: {message}", file=sys.stderr)
    raise SystemExit(1)


def read_props() -> dict[str, str]:
    props: dict[str, str] = {}
    for raw in (MODULE / "module.prop").read_text(encoding="utf-8").splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        key, sep, value = line.partition("=")
        if not sep:
            fail(f"invalid module.prop line: {raw!r}")
        props[key] = value
    return props


def extract_changelog(text: str, version: str) -> str:
    lines = text.splitlines()
    start = None
    for i, line in enumerate(lines):
        if line.strip() == f"## {version}":
            start = i
            break
    if start is None:
        fail(f"CHANGELOG.md has no '## {version}' section")
    end = len(lines)
    for i in range(start + 1, len(lines)):
        if lines[i].startswith("## "):
            end = i
            break
    body = "\n".join(lines[start + 1 : end]).strip()
    return f"# AntiMark Guard {version}\n\n{body}\n"


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Build AntiMark Guard GitHub Release assets")
    parser.add_argument("--repo", default=os.environ.get("GITHUB_REPOSITORY", ""), help="GitHub OWNER/REPO")
    parser.add_argument("--tag", default="", help="Release tag; must equal the module version (for example v0.1.5)")
    args = parser.parse_args(argv)

    repo = args.repo.strip()
    if not repo:
        fail("--repo OWNER/REPO is required (or set GITHUB_REPOSITORY)")
    if not REPO_RE.fullmatch(repo):
        fail("--repo must be OWNER/REPO, for example octocat/AntiMark-Guard")

    props = read_props()
    module_id = props.get("id", "")
    version = props.get("version", "")
    if not module_id or not version:
        fail("module.prop is missing id or version")
    try:
        version_code = int(props["versionCode"])
    except (KeyError, ValueError):
        fail("module.prop versionCode must be an integer")
    tag = args.tag.strip() or version
    if tag != version:
        fail(f"tag {tag!r} must equal module version {version!r}; bump version/versionCode first")
    if not re.fullmatch(r"v[0-9]+(?:[._-][A-Za-z0-9]+)*", tag):
        fail(f"unexpected tag format: {tag!r}")

    changelog_section = extract_changelog(CHANGELOG.read_text(encoding="utf-8"), version)

    # Build through build.py so the zip's module.prop gets the real updateJson URL.
    subprocess.run(
        [sys.executable, str(ROOT / "tools" / "build.py"), "--repo", repo],
        check=True,
        cwd=ROOT,
    )

    zip_name = f"{module_id}-{version}.zip"
    zip_path = DIST / zip_name
    if not zip_path.is_file():
        fail(f"expected build output not found: {zip_path}")

    release_dir = DIST / "release" / tag
    release_dir.mkdir(parents=True, exist_ok=True)
    for name in (zip_name, "update.json", "changelog.md", "SHA256SUMS"):
        target = release_dir / name
        if target.exists():
            target.unlink()

    release_zip = release_dir / zip_name
    shutil.copy2(zip_path, release_zip)
    (release_dir / "changelog.md").write_text(changelog_section, encoding="utf-8", newline="\n")

    base = f"https://github.com/{repo}/releases/download/{tag}"
    update = {
        "version": version,
        "versionCode": version_code,
        "zipUrl": f"{base}/{zip_name}",
        "changelog": f"{base}/changelog.md",
    }
    update_path = release_dir / "update.json"
    update_path.write_text(json.dumps(update, ensure_ascii=False, indent=2) + "\n", encoding="utf-8", newline="\n")

    checksum_lines = [
        f"{sha256(release_zip)}  {release_zip.name}",
        f"{sha256(release_dir / 'changelog.md')}  changelog.md",
        f"{sha256(update_path)}  update.json",
    ]
    (release_dir / "SHA256SUMS").write_text("\n".join(checksum_lines) + "\n", encoding="utf-8", newline="\n")

    print("")
    print("release assets ready:")
    for p in sorted(release_dir.iterdir()):
        if p.is_file():
            print(f"  {p}  ({p.stat().st_size} bytes)")
    print(f"module updateJson: https://github.com/{repo}/releases/latest/download/update.json")
    print(f"feed version: {version} / versionCode {version_code}")
    print("")
    print("Next: create a PUBLISHED GitHub Release with tag", tag)
    print("and upload ALL files in the directory above as release assets.")
    print("The release must not be a draft; updateJson requires a published latest release.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
