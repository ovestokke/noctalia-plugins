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
sync_spec = importlib.util.spec_from_file_location('weather_sync', ROOT / 'tools/sync_pixel_weather_bundle.py')
syncer = importlib.util.module_from_spec(sync_spec)
sync_spec.loader.exec_module(syncer)


def elf(arch, dynamic=False):
    header = bytearray(64 + 56)
    header[0:7] = b'\x7fELF\x02\x01\x01'
    header[18:20] = builder.MACHINES[arch].to_bytes(2, 'little')
    header[32:40] = (64).to_bytes(8, 'little')
    header[54:56] = (56).to_bytes(2, 'little')
    header[56:58] = (1).to_bytes(2, 'little')
    header[64:68] = (3 if dynamic else 1).to_bytes(4, 'little')
    return bytes(header)


def make_assets(directory, arch='both', version=builder.ENGINE, dynamic=False):
    directory.mkdir()
    names = (builder.MACHINES if arch == 'both' else [arch])
    files = {'VERSION': version + '\n', 'LICENSE': 'MIT\n', 'THIRD-PARTY-NOTICES.txt': 'Notices\n'}
    for name in names:
        files[f'pixel-weather-linux-{name}'] = elf(name, dynamic=dynamic)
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
    assert (universal / 'pixel-weather/bin/VERSION').read_text() == f'{builder.ENGINE}\n'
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

    # Verify launcher selection, argument boundaries and error handling.
    launcher_dir = root / "plugin's bin"
    launcher_dir.mkdir()
    launcher_path = launcher_dir / 'pixel-weather'
    launcher_path.write_text((ROOT / 'tools/pixel-weather/launcher.sh').read_text())
    launcher_path.chmod(0o755)
    shim_bin = root / 'shim-bin'
    shim_bin.mkdir()
    for tool in ('dirname', 'pwd'):
        resolved = subprocess.check_output(['sh', '-c', f'command -v {tool}'], text=True).strip()
        if resolved.startswith('/'):
            (shim_bin / tool).symlink_to(resolved)
    for machine, arch in (('x86_64', 'x86_64'), ('aarch64', 'aarch64'), ('arm64', 'aarch64')):
        uname = shim_bin / 'uname'
        if uname.exists():
            uname.unlink()
        uname.write_text(f'#!/bin/sh\ncase "$1" in -s) echo Linux;; -m) echo {machine};; esac\n')
        uname.chmod(0o755)
        fake_engine = launcher_dir / f'pixel-weather-linux-{arch}'
        fake_engine.write_text('#!/bin/sh\nprintf "%s\\n" "$0" "$@"\n')
        fake_engine.chmod(0o755)
        res = subprocess.run(
            ['/bin/sh', str(launcher_path), '--place-label', "Oslo 'fjord' $(false)"],
            env={'PATH': str(shim_bin)}, text=True, capture_output=True, check=True,
        )
        assert res.stdout.splitlines() == [str(fake_engine), '--place-label', "Oslo 'fjord' $(false)"]
    (launcher_dir / 'pixel-weather-linux-aarch64').unlink()
    missing = subprocess.run(['/bin/sh', str(launcher_path)], env={'PATH': str(shim_bin)}, text=True, capture_output=True)
    assert missing.returncode == 1 and 'missing or not executable' in missing.stderr
    (shim_bin / 'uname').write_text('#!/bin/sh\necho Darwin\n')
    unsupported = subprocess.run(['/bin/sh', str(launcher_path)], env={'PATH': str(shim_bin)}, text=True, capture_output=True)
    assert unsupported.returncode == 1 and 'Linux x86_64 and aarch64 only' in unsupported.stderr

    # Verify GitHub Actions bundle sync into an isolated repo copy.
    fake_repo = root / 'repo'
    (fake_repo / 'pixel-weather').mkdir(parents=True)
    for rel in ('catalog.toml', 'pixel-weather/plugin.toml', 'pixel-weather/panel.luau'):
        (fake_repo / rel).write_text((ROOT / rel).read_text(encoding='utf-8'), encoding='utf-8')
    x64 = root / 'dist-x86_64'
    arm64 = root / 'dist-aarch64'
    make_assets(x64, arch='x86_64', version='0.1.1')
    make_assets(arm64, arch='aarch64', version='0.1.1')
    commit = 'a' * 40
    with mock.patch.object(syncer, 'ROOT', fake_repo), \
         mock.patch.object(syncer, 'PLUGIN', fake_repo / 'pixel-weather'), \
         mock.patch.object(syncer, 'BUNDLE', fake_repo / 'pixel-weather/bin'), \
         mock.patch.object(syncer.subprocess, 'check_output', return_value=''):
        args = mock.Mock(release_dir=None, x86_64=x64, aarch64=arm64, source_repo='ovestokke/pixel-weather', source_ref='v0.2.0', source_commit=commit)
        assert syncer.sync_bundle(args) == '0.1.1'
        assert syncer.verify_bundle(fake_repo / 'pixel-weather/bin', expected_version='0.1.1', use_readelf=True) == '0.1.1'
    synced_manifest = tomllib.loads((fake_repo / 'pixel-weather/plugin.toml').read_text(encoding='utf-8'))
    synced_catalog = tomllib.loads((fake_repo / 'catalog.toml').read_text(encoding='utf-8'))['plugin']
    pw_entry = next(entry for entry in synced_catalog if entry['id'] == 'ovestokke/pixel-weather')
    assert synced_manifest['version'] == '0.1.1' and pw_entry['version'] == '0.1.1'
    assert synced_manifest['dependencies'] == ['sh', 'uname', 'xdg-open']
    assert pw_entry['dependencies'] == ['sh', 'uname', 'xdg-open']
    assert 'local UA = "PixelWeather/0.1.1 (https://github.com/ovestokke/noctalia-plugins)"' in (fake_repo / 'pixel-weather/panel.luau').read_text(encoding='utf-8')
    assert f'commit={commit}\n' in (fake_repo / 'pixel-weather/bin/SOURCE').read_text(encoding='utf-8')

    # Flat --release-dir mode (GitHub Release assets in one directory) must also work.
    flat_release = root / 'flat-release'
    make_assets(flat_release, arch='both', version='0.2.0')
    with mock.patch.object(syncer, 'ROOT', fake_repo), \
         mock.patch.object(syncer, 'PLUGIN', fake_repo / 'pixel-weather'), \
         mock.patch.object(syncer, 'BUNDLE', fake_repo / 'pixel-weather/bin'), \
         mock.patch.object(syncer.subprocess, 'check_output', return_value=''):
        args = mock.Mock(release_dir=flat_release, x86_64=None, aarch64=None, source_repo='ovestokke/pixel-weather', source_ref='v0.2.0', source_commit=commit)
        assert syncer.sync_bundle(args) == '0.2.0'
        assert syncer.verify_bundle(fake_repo / 'pixel-weather/bin', expected_version='0.2.0', use_readelf=True) == '0.2.0'
    assert 'local UA = "PixelWeather/0.2.0 (https://github.com/ovestokke/noctalia-plugins)"' in (fake_repo / 'pixel-weather/panel.luau').read_text(encoding='utf-8')

    # Dynamic ELF binaries and cross-architecture metadata mismatches must be rejected.
    dyn_x64 = root / 'dyn-x86_64'
    make_assets(dyn_x64, arch='x86_64', version='0.1.1', dynamic=True)
    with mock.patch.object(syncer, 'ROOT', fake_repo), \
         mock.patch.object(syncer, 'PLUGIN', fake_repo / 'pixel-weather'), \
         mock.patch.object(syncer, 'BUNDLE', fake_repo / 'pixel-weather/bin'), \
         mock.patch.object(syncer.subprocess, 'check_output', return_value=''):
        try:
            syncer.sync_bundle(mock.Mock(release_dir=None, x86_64=dyn_x64, aarch64=arm64, source_repo='ovestokke/pixel-weather', source_ref='v0.1.1', source_commit=commit))
        except SystemExit as error:
            assert 'dynamic interpreter' in str(error)
        else:
            raise AssertionError('dynamic ELF accepted')
    mismatch_arm = root / 'mismatch-aarch64'
    make_assets(mismatch_arm, arch='aarch64', version='0.1.2')
    with mock.patch.object(syncer, 'ROOT', fake_repo), \
         mock.patch.object(syncer, 'PLUGIN', fake_repo / 'pixel-weather'), \
         mock.patch.object(syncer, 'BUNDLE', fake_repo / 'pixel-weather/bin'), \
         mock.patch.object(syncer.subprocess, 'check_output', return_value=''):
        try:
            syncer.sync_bundle(mock.Mock(release_dir=None, x86_64=x64, aarch64=mismatch_arm, source_repo='ovestokke/pixel-weather', source_ref='v0.1.1', source_commit=commit))
        except SystemExit as error:
            assert 'differs between x86_64 and aarch64' in str(error)
        else:
            raise AssertionError('mismatched VERSION accepted')
print('Pixel Weather package checks passed')
