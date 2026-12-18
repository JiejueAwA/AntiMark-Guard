#!/usr/bin/env python3
"""Build the flashable AntiMark Guard module zip deterministically.

Only the contents of ../module are packaged. Tests, README and tooling stay out
of the flashable zip. Unix permission bits are written explicitly so Android
module scripts stay readable/executable after PowerShell or Explorer handles
the workspace.
"""
from __future__ import annotations

import argparse
import hashlib
import os
import re
import sys
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MODULE = ROOT / "module"
DIST = ROOT / "dist"
REQUIRED = [
    "module.prop",
    "config.example.conf",
    "packages.example.conf",
    "post-fs-data.sh",
    "service.sh",
    "action.sh",
    "uninstall.sh",
    "customize.sh",
    "bin/antimark",
    "templates/serial.template",
    "templates/serial_xiaomi.template",
    "templates/serial_oplus.template",
    "templates/serial_oplus_wiped.template",
    "templates/imei1.template",
    "templates/imei2.template",
    "templates/meid.template",
    "templates/android_id.template",
    "templates/cpuid.template",
    "templates/android_id_legacy.template",
    "templates/bluetooth_address.template",
    "templates/extm_uuid.template",
    "templates/key_mqs_uuid.template",
    "templates/README.txt",
]
EXECUTABLE = {"bin/antimark", "post-fs-data.sh", "service.sh", "action.sh", "uninstall.sh", "customize.sh"}
ZIP_TIMESTAMP = (2026, 1, 1, 0, 0, 0)


def fail(message: str) -> None:
    print(f"build: {message}", file=sys.stderr)
    raise SystemExit(1)


def read_text(path: Path) -> str:
    data = path.read_bytes()
    if b"\r" in data:
        fail(f"CR line ending found in {path.relative_to(ROOT)}; use LF")
    try:
        text = data.decode("utf-8")
    except UnicodeDecodeError as exc:
        fail(f"not UTF-8: {path.relative_to(ROOT)}: {exc}")
    if not text.endswith("\n"):
        fail(f"missing final newline: {path.relative_to(ROOT)}")
    return text


def load_props(path: Path) -> dict[str, str]:
    props: dict[str, str] = {}
    for raw in read_text(path).splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        if "=" not in line:
            fail(f"invalid module.prop line: {raw!r}")
        key, value = line.split("=", 1)
        if not re.fullmatch(r"[A-Za-z0-9_.-]+", key):
            fail(f"invalid module.prop key: {key!r}")
        props[key] = value
    return props


def normalize_repo(repo: str) -> str:
    repo = repo.strip()
    if not re.fullmatch(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+", repo):
        fail("--repo must be in OWNER/REPO form, for example octocat/AntiMark-Guard")
    return repo


def update_json_url(repo: str) -> str:
    return f"https://github.com/{repo}/releases/latest/download/update.json"


def inject_update_json(module_prop_text: str, update_url: str) -> str:
    lines = [line for line in module_prop_text.splitlines() if not line.startswith("updateJson=")]
    if update_url:
        lines.append(f"updateJson={update_url}")
    return "\n".join(lines) + "\n"


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Build a deterministic AntiMark Guard module zip")
    parser.add_argument(
        "--repo",
        default=os.environ.get("ANTIMARK_REPO", ""),
        help="GitHub OWNER/REPO; embeds updateJson=https://github.com/OWNER/REPO/releases/latest/download/update.json",
    )
    args = parser.parse_args(argv)
    repo = normalize_repo(args.repo) if args.repo.strip() else ""
    update_url = update_json_url(repo) if repo else ""

    for rel in REQUIRED:
        if not (MODULE / rel).is_file():
            fail(f"missing required module file: module/{rel}")
    props = load_props(MODULE / "module.prop")
    for key in ("id", "name", "version", "versionCode", "author", "description"):
        if not props.get(key):
            fail(f"module.prop is missing {key}")
    module_id = props["id"]
    version = props["version"]
    if not re.fullmatch(r"[A-Za-z][A-Za-z0-9_.-]+", module_id):
        fail(f"unsafe module id: {module_id!r}")
    if not re.fullmatch(r"v[0-9]+(?:[._-][A-Za-z0-9]+)*", version):
        fail(f"unexpected version format: {version!r}")

    for rel, text in {p.relative_to(MODULE).as_posix(): read_text(p) for p in MODULE.rglob("*") if p.is_file()}.items():
        if not text:
            fail(f"empty file: module/{rel}")
        if rel.endswith(".sh") or rel == "bin/antimark":
            if not text.startswith("#!/system/bin/sh\n"):
                fail(f"script lacks the expected shebang: module/{rel}")

    files = sorted(p for p in MODULE.rglob("*") if p.is_file())
    for path in files:
        rel = path.relative_to(MODULE).as_posix()
        if "\\" in rel or rel.startswith("/") or ".." in rel.split("/"):
            fail(f"unsafe zip path: {rel!r}")

    DIST.mkdir(parents=True, exist_ok=True)
    zip_path = DIST / f"{module_id}-{version}.zip"
    with zipfile.ZipFile(zip_path, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as zf:
        for path in files:
            rel = path.relative_to(MODULE).as_posix()
            data = path.read_bytes()
            if rel == "module.prop":
                data = inject_update_json(data.decode("utf-8"), update_url).encode("utf-8")
            info = zipfile.ZipInfo(rel, date_time=ZIP_TIMESTAMP)
            info.create_system = 3  # Unix, so external_attr modes are honored
            info.compress_type = zipfile.ZIP_DEFLATED
            mode = 0o755 if rel in EXECUTABLE else 0o644
            info.external_attr = (0o100000 | mode) << 16
            info.flag_bits |= 0x800  # UTF-8 file names
            zf.writestr(info, data)

    # Self-check: required entries exist with executable bits where expected.
    with zipfile.ZipFile(zip_path, "r") as zf:
        names = set(zf.namelist())
        for rel in REQUIRED:
            if rel not in names:
                fail(f"zip self-check missing {rel}")
        for rel in EXECUTABLE:
            if (zf.getinfo(rel).external_attr >> 16) & 0o111 == 0:
                fail(f"zip self-check executable bit missing on {rel}")
        if any(n.startswith("module/") or n.startswith("/") for n in names):
            fail("zip layout has an unexpected prefix")
        if update_url:
            zipped_props = zf.read("module.prop").decode("utf-8")
            if f"updateJson={update_url}" not in zipped_props.splitlines():
                fail("zip self-check: updateJson was not embedded in module.prop")

    digest = hashlib.sha256(zip_path.read_bytes()).hexdigest()
    (DIST / "SHA256SUMS").write_text(f"{digest}  {zip_path.name}\n", encoding="utf-8", newline="\n")
    print(f"built: {zip_path}")
    print(f"size:  {zip_path.stat().st_size} bytes")
    print(f"sha256: {digest}")
    print(f"updateJson: {update_url or '(not embedded; pass --repo OWNER/REPO)'}")
    print("entries:")
    for path in files:
        rel = path.relative_to(MODULE).as_posix()
        print(f"  {'755' if rel in EXECUTABLE else '644'}  {rel}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
