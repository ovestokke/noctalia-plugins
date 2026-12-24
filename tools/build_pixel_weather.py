#!/usr/bin/env python3
"""Assemble a self-contained private Noctalia source. Never run or fetch an engine."""

import argparse
import hashlib
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import tomllib

ROOT = Path(__file__).resolve().parents[1]
RESOURCES = ROOT / 'tools/pixel-weather'
ENGINE = tomllib.loads((ROOT / 'pixel-weather/plugin.toml').read_text(encoding='utf-8'))['version']
MACHINES = {'x86_64': 62, 'aarch64': 183}


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def check_binary(path, arch):
    header = path.read_bytes()[:20]
    if header[:6] != b'\x7fELF\x02\x01' or int.from_bytes(header[18:20], 'little') != MACHINES[arch]:
        raise SystemExit(f'{path.name}: expected a 64-bit Linux {arch} executable')
    info = subprocess.check_output(['readelf', '-lWd', path], text=True, env=dict(os.environ, LC_ALL='C'))
    if 'INTERP' in info or '(NEEDED)' in info:
        raise SystemExit(f'{path.name}: use the static engine release, not a system build')


def replace_section(body, start, end, replacement):
    before, rest = body.split(start, 1)
    return before + replacement + end + rest.split(end, 1)[1]


def build(args, source):
    assets = args.assets.resolve()
    sums = assets / 'SHA256SUMS'
    if digest(sums) != args.sha256:
        raise SystemExit('SHA256SUMS does not match the trusted release digest')
    hashes = {}
    for line in sums.read_text().splitlines():
        match = re.fullmatch(r'([0-9a-f]{64}) [ *]([A-Za-z0-9_.-]+)', line)
        if not match or match[2] in hashes:
            raise SystemExit('Invalid or duplicate entry in SHA256SUMS')
        hashes[match[2]] = match[1]
    subprocess.run(['sh', ROOT / 'tools/stage_pixel_weather_source.sh', source], check=True, stdout=subprocess.DEVNULL)
    plugin = source / 'pixel-weather'
    bin_dir = plugin / 'bin'
    if bin_dir.exists():
        shutil.rmtree(bin_dir)
    bin_dir.mkdir()

    def copy_asset(name, dest):
        path = assets / name
        if path.is_symlink() or not path.is_file():
            raise SystemExit(f'Missing regular file: {name}')
        shutil.copyfile(path, dest)
        if digest(dest) != hashes.get(name):
            raise SystemExit(f'Checksum mismatch: {name}')

    for name in ('VERSION', 'LICENSE', 'THIRD-PARTY-NOTICES.txt'):
        copy_asset(name, bin_dir / name)
    if (bin_dir / 'VERSION').read_text().strip() != ENGINE:
        raise SystemExit(f'Expected engine {ENGINE}')
    universal = args.arch == 'both'
    for arch in MACHINES if universal else [args.arch]:
        name = f'pixel-weather-linux-{arch}'
        binary = bin_dir / (name if universal else 'pixel-weather')
        copy_asset(name, binary)
        check_binary(binary, arch)
        binary.chmod(0o755)
    installer = source / 'install.sh'
    shutil.copyfile(RESOURCES / 'install.sh', installer)
    installer.chmod(0o755)
    if universal:
        launcher = bin_dir / 'pixel-weather'
        shutil.copyfile(RESOURCES / 'launcher.sh', launcher)
        launcher.chmod(0o755)

    deps = ['sh', 'uname', 'xdg-open'] if universal else ['xdg-open']
    for path in (source / 'catalog.toml', plugin / 'plugin.toml'):
        text = path.read_text()
        replacement = 'dependencies = ["' + '", "'.join(deps) + '"]'
        for old in ('dependencies = ["pixel-weather", "xdg-open"]', 'dependencies = ["sh", "uname", "xdg-open"]'):
            if text.count(old) == 1:
                path.write_text(text.replace(old, replacement))
                break
        else:
            raise SystemExit(f'Unexpected source dependencies in {path.name}')
    catalog = tomllib.loads((source / 'catalog.toml').read_text())['plugin']
    manifest = tomllib.loads((plugin / 'plugin.toml').read_text())
    if len(catalog) != 1 or any(manifest.get(k) != v for k, v in catalog[0].items() if k != 'deprecated'):
        raise SystemExit('Catalog and packaged manifest disagree')
    readme = plugin / 'README.md'
    standalone = (RESOURCES / 'standalone.md').read_text()
    if not universal:
        standalone = standalone.replace('The universal package uses `sh` and `uname` to select the x86_64 or ARM64 engine.', f'This package includes the Linux {args.arch} engine.')
    body = replace_section(readme.read_text(), '## Requirements', '## Usage', standalone)
    if '## Update and uninstall\n' in body and '## Notes' in body:
        body = replace_section(body, '## Update and uninstall', '## Notes', '')
    body = body.replace('Noctalia launches `pixel-weather` with the location as command-line arguments.', 'Noctalia launches the included engine with the location as command-line arguments.')
    readme.write_text(body)
    if shutil.which('noctalia'):
        subprocess.run(['noctalia', 'plugins', 'lint', plugin], check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('assets', type=Path, help='extracted, reviewed engine release')
    parser.add_argument('dest', type=Path, help='new directory for the standalone source')
    parser.add_argument('--sha256', required=True, help='trusted SHA-256 of the release SHA256SUMS file')
    parser.add_argument('--arch', choices=['both', *MACHINES], default='both')
    args = parser.parse_args()
    if os.path.lexists(args.dest):
        raise SystemExit(f'Refusing to replace {args.dest}')
    with tempfile.TemporaryDirectory() as tmp:
        source = Path(tmp) / 'source'
        build(args, source)
        shutil.copytree(source, args.dest)
    print(f'Standalone Pixel Weather ({args.arch}): {args.dest}')


if __name__ == '__main__':
    main()
