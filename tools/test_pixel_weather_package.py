#!/usr/bin/env python3
"""Check standalone packaging and installation without a real engine or Noctalia IPC."""

import hashlib
import importlib.util
import io
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import tomllib
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('weather_package', ROOT / 'tools/build_pixel_weather.py')
builder = importlib.util.module_from_spec(spec)
spec.loader.exec_module(builder)

MASK = 0xffffffff
def elf(arch):
    return b'\x7fELF\x02\x01\x01' + b'\0' * 11 + builder.MACHINES[arch].to_bytes(2, 'little') + b'\0' * 40


def make_assets(directory, arch='both', version='0.1.0'):
    directory.mkdir()
    names = (builder.MACHINES if arch == 'both' else [arch])
    files = {'VERSION': version + '\n', 'LICENSE': 'MIT\n', 'THIRD-PARTY-NOTICES.txt': 'Notices\n'}
    for name in names:
        files[f'pixel-weather-linux-{name}'] = elf(name)
    for name, value in files.items():
        (directory / name).write_bytes(value if isinstance(value, bytes) else value.encode())
    sums = ''.join(f'{hashlib.sha256(value if isinstance(value, bytes) else value.encode()).hexdigest()}  {name}\n'
                   for name, value in sorted(files.items()))
    (directory / 'SHA256SUMS').write_text(sums)
    return hashlib.sha256(sums.encode()).hexdigest()


def run(directory, assets, digest, arch='both', dest='output'):
    output = directory / dest
    argv = ['build_pixel_weather.py', str(assets), str(output), '--sha256', digest, '--arch', arch]
    with mock.patch.object(builder.subprocess, 'check_output', return_value=''), \
         mock.patch.object(builder.shutil, 'which', return_value=None), \
         mock.patch.object(sys, 'argv', argv):
        builder.main()
    return output


with tempfile.TemporaryDirectory() as name:
    root = Path(name)
    assets = root / 'assets'
    digest = make_assets(assets)
    universal = run(root, assets, digest, dest='package')
    assert (universal / 'catalog.toml').read_text().count('[[plugin]]') == 1
    manifest = tomllib.loads((universal / 'pixel-weather/plugin.toml').read_text())
    assert manifest['dependencies'] == ['sh', 'uname', 'xdg-open']
    assert 'pixel-weather' in (universal / 'catalog.toml').read_text()
    launcher = universal / 'pixel-weather/bin/pixel-weather'
    assert launcher.read_text().endswith('"$@"\n')
    assert (universal / 'pixel-weather/bin/VERSION').read_text() == '0.1.0\n'
    assert (universal / 'install.sh').stat().st_mode & 0o111

    # Conflicting sources never overwrite the destination.
    try:
        run(root, assets, digest, dest='package')
    except SystemExit as error:
        assert 'Refusing to replace' in str(error)
    else:
        raise AssertionError('existing destination was replaced')

    # Digest mismatches stop before exposing a partial destination.
    try:
        run(root, assets, '0' * 64, dest='bad')
    except SystemExit as error:
        assert 'does not match' in str(error)
    else:
        raise AssertionError('untrusted checksum list accepted')
    assert not (root / 'bad').exists()

    # An extracted package works with a temporary mock of Noctalia's plugin IPC.
    mock_bin = root / 'bin'
    mock_bin.mkdir()
    state = root / 'state'
    state.mkdir()
    (state / 'sources').write_text('official git https://example\n')
    (state / 'plugins').write_text('other/plugin [official] 1.0.0 enabled\n')
    log = state / 'log'
    log.write_text('')
    script = mock_bin / 'noctalia'
    script.write_text('''#!/bin/sh
case "$*" in
  'msg plugins source list') cat "$MOCK_STATE/sources";;
  'msg plugins list') cat "$MOCK_STATE/plugins";;
  'msg plugins source add '*) printf '%s\\n' "$*" >> "$MOCK_STATE/log"
    printf 'pixel-weather-standalone path %s\\n' "$(printf '%s' "$*" | sed 's|.* path ||')" >> "$MOCK_STATE/sources"
    printf 'ovestokke/pixel-weather [pixel-weather-standalone] 0.1.0 disabled\\n' >> "$MOCK_STATE/plugins";;
  'msg plugins enable '*) printf '%s\\n' "$*" >> "$MOCK_STATE/log";;
  'plugins lint '*) printf '%s\\n' "$*" >> "$MOCK_STATE/log";;
  *) exit 2;;
esac
''')
    script.chmod(0o755)
    env = {**os.environ, 'PATH': f'{mock_bin}:{os.environ["PATH"]}', 'MOCK_STATE': str(state),
           'XDG_DATA_HOME': str(root / 'home')}
    installed = run(root, assets, digest, arch='x86_64', dest='install')
    # Give the fake engine the version interface the installer checks.
    engine = installed / 'pixel-weather/bin/pixel-weather'
    engine.write_text('#!/bin/sh\necho "pixel-weather $(cat "$(dirname "$0")/VERSION")"\n')
    engine.chmod(0o755)
    subprocess.run(['sh', installed / 'install.sh'], env=env, check=True)
    assert (log.read_text().splitlines() == [
        'plugins lint ./pixel-weather',
        f'msg plugins source add pixel-weather-standalone path {root / "home/pixel-weather-standalone"}',
        'msg plugins enable ovestokke/pixel-weather',
    ])
    assert not (mock_bin / 'pixel-weather').exists()
    # Running again refuses to replace the source or re-enable anything.
    before = log.read_text()
    result = subprocess.run(['sh', installed / 'install.sh'], env=env, capture_output=True, text=True)
    assert result.returncode and 'already registered' in result.stderr
    assert log.read_text() == before
print('Pixel Weather package checks passed')
