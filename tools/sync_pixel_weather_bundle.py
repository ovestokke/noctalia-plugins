#!/usr/bin/env python3
"""Sync or verify the bundled Linux Pixel Weather binaries in pixel-weather/bin."""

from __future__ import annotations

import argparse
import hashlib
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
import tempfile
import tomllib

ROOT = Path(__file__).resolve().parents[1]
PLUGIN = ROOT / "pixel-weather"
BUNDLE = PLUGIN / "bin"
LAUNCHER_SRC = ROOT / "tools/pixel-weather/launcher.sh"
MACHINES = {"x86_64": 62, "aarch64": 183}
METADATA_FILES = ("VERSION", "LICENSE", "THIRD-PARTY-NOTICES.txt")
BINARY_FILES = tuple(f"pixel-weather-linux-{arch}" for arch in MACHINES)
BUNDLED_DEPS = ["sh", "uname", "xdg-open"]
SOURCE_DEPS = ["pixel-weather", "xdg-open"]
SEMVER_RE = re.compile(r"^[0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z.-]+)?$")
SHA256_LINE_RE = re.compile(r"^([0-9a-f]{64}) [ *]([A-Za-z0-9_.-]+)$")
COMMIT_RE = re.compile(r"^[0-9a-f]{40}$")


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def check_static_elf(path: Path, arch: str, use_readelf: bool = True) -> None:
    data = path.read_bytes()
    if len(data) < 64 or data[:6] != b"\x7fELF\x02\x01":
        raise SystemExit(f"{path.name}: expected a 64-bit little-endian Linux ELF executable")
    machine = struct.unpack_from("<H", data, 18)[0]
    if machine != MACHINES[arch]:
        raise SystemExit(f"{path.name}: expected {arch} (machine {MACHINES[arch]}), got {machine}")
    phoff = struct.unpack_from("<Q", data, 32)[0]
    phentsize, phnum = struct.unpack_from("<HH", data, 54)
    if phentsize < 4 or phoff + phentsize * phnum > len(data):
        raise SystemExit(f"{path.name}: malformed ELF program headers")
    for idx in range(phnum):
        ptype = struct.unpack_from("<I", data, phoff + idx * phentsize)[0]
        if ptype == 3:  # PT_INTERP
            raise SystemExit(f"{path.name}: dynamic interpreter found; build a static musl binary")
    if use_readelf and shutil.which("readelf"):
        info = subprocess.check_output(
            ["readelf", "-lWd", str(path)], text=True, env=dict(os.environ, LC_ALL="C")
        )
        if "INTERP" in info or "(NEEDED)" in info:
            raise SystemExit(f"{path.name}: dynamic dependency found; build a static musl binary")


def parse_sha256sums(path: Path) -> dict[str, str]:
    entries: dict[str, str] = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        if not line.strip():
            continue
        match = SHA256_LINE_RE.fullmatch(line)
        if not match or match[2] in entries:
            raise SystemExit(f"Invalid or duplicate entry in {path.name}: {line!r}")
        entries[match[2]] = match[1]
    return entries


def verify_bundle(bundle: Path = BUNDLE, expected_version: str | None = None, use_readelf: bool = False) -> str:
    if not bundle.is_dir():
        raise SystemExit(f"Missing bundle directory: {bundle}")
    launcher = bundle / "pixel-weather"
    if not launcher.is_file() or launcher.stat().st_mode & 0o111 != 0o111:
        raise SystemExit("pixel-weather/bin/pixel-weather launcher is missing or not executable")
    sums_path = bundle / "SHA256SUMS"
    if not sums_path.is_file():
        raise SystemExit("Missing pixel-weather/bin/SHA256SUMS")
    sums = parse_sha256sums(sums_path)
    expected_names = set(METADATA_FILES) | set(BINARY_FILES)
    if set(sums) != expected_names:
        raise SystemExit(f"SHA256SUMS must list exactly {sorted(expected_names)}")
    for name in sorted(expected_names):
        target = bundle / name
        if target.is_symlink() or not target.is_file():
            raise SystemExit(f"Missing bundled file: {name}")
        if digest(target) != sums[name]:
            raise SystemExit(f"Checksum mismatch for pixel-weather/bin/{name}")
    version = (bundle / "VERSION").read_text(encoding="utf-8").strip()
    if not SEMVER_RE.fullmatch(version):
        raise SystemExit(f"Invalid engine VERSION: {version!r}")
    if expected_version is not None and version != expected_version:
        raise SystemExit(f"Bundled VERSION {version!r} does not match expected {expected_version!r}")
    for arch in MACHINES:
        binary = bundle / f"pixel-weather-linux-{arch}"
        if binary.stat().st_mode & 0o111 != 0o111:
            raise SystemExit(f"Not executable: pixel-weather/bin/{binary.name}")
        check_static_elf(binary, arch, use_readelf=use_readelf)
    return version


def update_plugin_files(version: str) -> None:
    manifest_path = PLUGIN / "plugin.toml"
    manifest_text = manifest_path.read_text(encoding="utf-8")
    manifest_text, version_count = re.subn(
        r'^version = "[^"]+"$', f'version = "{version}"', manifest_text, count=1, flags=re.MULTILINE
    )
    manifest_text, deps_count = re.subn(
        r"^dependencies = \[[^\]]*\]$",
        'dependencies = ["sh", "uname", "xdg-open"]',
        manifest_text,
        count=1,
        flags=re.MULTILINE,
    )
    if version_count != 1 or deps_count != 1:
        raise SystemExit("Unexpected structure in pixel-weather/plugin.toml")
    manifest_path.write_text(manifest_text, encoding="utf-8")

    catalog_path = ROOT / "catalog.toml"
    catalog_text = catalog_path.read_text(encoding="utf-8")
    blocks = re.split(r"(?m)(?=^\[\[plugin\]\]$)", catalog_text)
    updated = False
    for idx, block in enumerate(blocks):
        if 'id = "ovestokke/pixel-weather"' in block:
            block, v_cnt = re.subn(
                r'^version = "[^"]+"$', f'version = "{version}"', block, count=1, flags=re.MULTILINE
            )
            block, d_cnt = re.subn(
                r"^dependencies = \[[^\]]*\]$",
                'dependencies = ["sh", "uname", "xdg-open"]',
                block,
                count=1,
                flags=re.MULTILINE,
            )
            if v_cnt != 1 or d_cnt != 1:
                raise SystemExit("Unexpected Pixel Weather entry in catalog.toml")
            blocks[idx] = block
            updated = True
            break
    if not updated:
        raise SystemExit("Could not find ovestokke/pixel-weather in catalog.toml")
    catalog_path.write_text("".join(blocks), encoding="utf-8")

    panel_path = PLUGIN / "panel.luau"
    panel_text = panel_path.read_text(encoding="utf-8")
    panel_text, ua_cnt = re.subn(
        r'^local UA = "PixelWeather/[^ ]+ \(?https://github\.com/ovestokke/noctalia-plugins\)?"$',
        f'local UA = "PixelWeather/{version} (https://github.com/ovestokke/noctalia-plugins)"',
        panel_text,
        count=1,
        flags=re.MULTILINE,
    )
    if ua_cnt != 1:
        raise SystemExit("Unexpected UA line in pixel-weather/panel.luau")
    panel_path.write_text(panel_text, encoding="utf-8")


def sync_bundle(args: argparse.Namespace) -> str:
    if getattr(args, "release_dir", None):
        rel = args.release_dir.resolve()
        assets_by_arch = {"x86_64": rel, "aarch64": rel}
    else:
        assets_by_arch = {"x86_64": args.x86_64.resolve(), "aarch64": args.aarch64.resolve()}
    if args.source_commit and not COMMIT_RE.fullmatch(args.source_commit):
        raise SystemExit("--source-commit must be a 40-character lowercase hex SHA")

    with tempfile.TemporaryDirectory(prefix="pixel-weather-sync-") as tmp:
        staged = Path(tmp) / "bin"
        staged.mkdir()

        # Verify each architecture's input directory against its own SHA256SUMS if present.
        for arch, asset_dir in assets_by_arch.items():
            if not asset_dir.is_dir():
                raise SystemExit(f"Missing asset directory for {arch}: {asset_dir}")
            sums_file = asset_dir / "SHA256SUMS"
            sums = parse_sha256sums(sums_file) if sums_file.is_file() else None
            required = (*METADATA_FILES, f"pixel-weather-linux-{arch}")
            for name in required:
                src = asset_dir / name
                if src.is_symlink() or not src.is_file():
                    raise SystemExit(f"Missing regular file {name} in {asset_dir}")
                if sums is not None and digest(src) != sums.get(name):
                    raise SystemExit(f"Checksum mismatch for {name} in {asset_dir}")

        # Metadata must match byte-for-byte between architectures.
        for name in METADATA_FILES:
            left = (assets_by_arch["x86_64"] / name).read_bytes()
            right = (assets_by_arch["aarch64"] / name).read_bytes()
            if left != right:
                raise SystemExit(f"{name} differs between x86_64 and aarch64 builds")
            (staged / name).write_bytes(left)

        version = (staged / "VERSION").read_text(encoding="utf-8").strip()
        if not SEMVER_RE.fullmatch(version):
            raise SystemExit(f"Invalid engine VERSION: {version!r}")

        for arch, asset_dir in assets_by_arch.items():
            name = f"pixel-weather-linux-{arch}"
            dest = staged / name
            shutil.copyfile(asset_dir / name, dest)
            dest.chmod(0o755)
            check_static_elf(dest, arch, use_readelf=True)

        launcher = staged / "pixel-weather"
        shutil.copyfile(LAUNCHER_SRC, launcher)
        launcher.chmod(0o755)

        checksum_names = sorted((*METADATA_FILES, *BINARY_FILES))
        checksums = "".join(f"{digest(staged / name)}  {name}\n" for name in checksum_names)
        (staged / "SHA256SUMS").write_text(checksums, encoding="utf-8")

        if args.source_repo or args.source_ref or args.source_commit:
            lines = [
                f"repo={args.source_repo or 'ovestokke/pixel-weather'}",
                f"ref={args.source_ref or ''}",
                f"commit={args.source_commit or ''}",
                f"version={version}",
            ]
            (staged / "SOURCE").write_text("\n".join(lines) + "\n", encoding="utf-8")

        verify_bundle(staged, expected_version=version, use_readelf=True)

        # Replace pixel-weather/bin cleanly.
        if BUNDLE.exists():
            shutil.rmtree(BUNDLE)
        shutil.copytree(staged, BUNDLE)

    update_plugin_files(version)
    return version


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="verify an existing pixel-weather/bin bundle")
    parser.add_argument("--release-dir", type=Path, help="flat directory containing both architectures and SHA256SUMS")
    parser.add_argument("--x86-64", type=Path, help="directory containing the x86_64 engine artifacts")
    parser.add_argument("--aarch64", type=Path, help="directory containing the aarch64 engine artifacts")
    parser.add_argument("--source-repo", default="ovestokke/pixel-weather", help="upstream engine repository")
    parser.add_argument("--source-ref", default="", help="upstream engine ref used for the build")
    parser.add_argument("--source-commit", default="", help="upstream 40-char engine commit SHA")
    args = parser.parse_args()

    if args.check:
        manifest = tomllib.loads((PLUGIN / "plugin.toml").read_text(encoding="utf-8"))
        version = verify_bundle(BUNDLE, expected_version=manifest["version"], use_readelf=True)
        print(f"Pixel Weather bundle verified ({version}).")
        return 0

    if not args.release_dir and (not args.x86_64 or not args.aarch64):
        parser.error("provide --release-dir, or both --x86-64 and --aarch64 (or use --check)")

    version = sync_bundle(args)
    print(f"Pixel Weather bundle synced ({version}) into pixel-weather/bin.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
