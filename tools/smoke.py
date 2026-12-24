#!/usr/bin/env python3
"""Check the Noctalia plugin catalog and distribution files."""

from __future__ import annotations

import json
import re
import sys
import tomllib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PLUGIN = ROOT / "memos"


def fail(message: str) -> None:
    print(f"error: {message}", file=sys.stderr)
    raise SystemExit(1)


def load_toml(path: Path) -> dict:
    with path.open("rb") as handle:
        return tomllib.load(handle)


def main() -> int:
    manifest = load_toml(PLUGIN / "plugin.toml")
    catalog = load_toml(ROOT / "catalog.toml")

    if manifest.get("id") != "ovestokke/memos":
        fail("unexpected plugin id")
    if manifest.get("plugin_api") != 22:
        fail("plugin_api must stay at 22")
    catalog_plugins = catalog.get("plugin", [])
    catalog_by_id = {entry.get("id"): entry for entry in catalog_plugins}
    expected = {"ovestokke/memos", "ovestokke/nodus", "ovestokke/pixel-weather"}
    if len(catalog_by_id) != len(catalog_plugins) or set(catalog_by_id) != expected:
        fail("catalog must index Memos, Nodus and Pixel Weather once each")
    catalog_plugin = catalog_by_id["ovestokke/memos"]
    for field in (
        "id",
        "name",
        "version",
        "author",
        "license",
        "icon",
        "description",
        "plugin_api",
        "tags",
        "dependencies",
    ):
        if catalog_plugin.get(field) != manifest.get(field):
            fail(f"catalog and manifest field differs: {field}")

    nodus = load_toml(ROOT / "nodus" / "plugin.toml")
    for field in ("id", "name", "version", "author", "license", "icon", "description", "plugin_api", "tags", "dependencies"):
        if catalog_by_id["ovestokke/nodus"].get(field) != nodus.get(field):
            fail(f"Nodus catalog and manifest field differs: {field}")
    for kind in ("widget", "panel", "service"):
        for entry in nodus.get(kind, []):
            if not (ROOT / "nodus" / entry["entry"]).is_file():
                fail(f"missing Nodus {kind} entry")

    weather_dir = ROOT / "pixel-weather"
    weather = load_toml(weather_dir / "plugin.toml")
    weather_entry = catalog_by_id["ovestokke/pixel-weather"]
    for field in ("id", "name", "version", "author", "license", "icon", "description", "plugin_api", "tags", "dependencies"):
        if weather_entry.get(field) != weather.get(field):
            fail(f"Pixel Weather catalog and manifest field differs: {field}")
    weather_bin = weather_dir / "bin"
    if weather_bin.exists():
        if weather.get("dependencies") != ["sh", "uname", "xdg-open"]:
            fail("Bundled Pixel Weather must depend on sh, uname and xdg-open")
        import importlib.util
        spec = importlib.util.spec_from_file_location("sync_pw", ROOT / "tools/sync_pixel_weather_bundle.py")
        sync_pw = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(sync_pw)
        sync_pw.verify_bundle(weather_bin, expected_version=weather["version"], use_readelf=False)
    elif weather.get("dependencies") != ["pixel-weather", "xdg-open"]:
        fail("Source-only Pixel Weather must depend on pixel-weather and xdg-open on PATH")
    for kind, entry_id in (("widget", "bar"), ("panel", "panel")):
        items = weather.get(kind, [])
        if len(items) != 1 or items[0].get("id") != entry_id or not (weather_dir / items[0].get("entry", "")).is_file():
            fail(f"missing Pixel Weather {kind} entry: {entry_id}")
    labels = json.loads((weather_dir / "translations/en.json").read_text(encoding="utf-8"))
    panel = (weather_dir / "panel.luau").read_text(encoding="utf-8")
    if f'local UA = "PixelWeather/{weather["version"]} (https://github.com/ovestokke/noctalia-plugins)"' not in panel:
        fail("Pixel Weather panel User-Agent version must match plugin.toml version")
    for key in re.findall(r'\btr\("([a-z_]+)"\)', panel):
        if not labels.get(key):
            fail(f"missing Pixel Weather translation: {key}")

    entries = []
    for kind in ("widget", "panel", "service"):
        entries.extend(manifest.get(kind, []))
    for entry in entries:
        path = PLUGIN / entry["entry"]
        if not path.is_file():
            fail(f"missing entry file: {path.relative_to(ROOT)}")

    settings = {setting["key"] for setting in manifest.get("setting", [])}
    if settings != {"instance_url", "token_file"}:
        fail("the manifest must contain only instance_url and token_file settings")

    for locale in ("en", "nb"):
        path = PLUGIN / "translations" / f"{locale}.json"
        with path.open(encoding="utf-8") as handle:
            value = json.load(handle)
        if not isinstance(value, dict):
            fail(f"{path.relative_to(ROOT)} must contain a JSON object")

    source = "\n".join(path.read_text(encoding="utf-8") for path in PLUGIN.rglob("*.luau"))
    panel_source = (PLUGIN / "panel.luau").read_text(encoding="utf-8")
    service_source = (PLUGIN / "service.luau").read_text(encoding="utf-8")
    required = (
        "/api/v1/auth/me",
        "/api/v1/memos",
        "/api/v1/sse",
        "Authorization: Bearer ",
        'visibility = "PRIVATE"',
        "reminderTime",
        "noctalia.notify",
        "noctalia.httpStream",
    )
    for marker in required:
        if marker not in source:
            fail(f"missing required integration marker: {marker}")

    for key, hour in (("0700", 7), ("1200", 12), ("1600", 16), ("2000", 20)):
        if f'{{ key = "{key}", hour = {hour},' not in panel_source:
            fail(f"missing reminder preset: {key}")
    if "local initial = os.time() + 5 * 60" not in panel_source:
        fail("custom reminder must default to five minutes from now")

    # Preserve the locally tested stream handling; extra reconnect fetches
    # are intentionally outside this recovery change.
    if 'if line == ": connected" or line == ": heartbeat" then' not in service_source:
        fail("SSE connection and heartbeat handling changed")
    manual_refresh = re.search(
        r'if command\.action == "refresh" then\s+if connected then\s+'
        r'fetchMemos\(\)\s+fetchSpaces\(\)',
        service_source,
    )
    if manual_refresh is None:
        fail("manual refresh must reconcile memos and Spaces")

    if re.search(r"allow_insecure_tls\s*=\s*true", source):
        fail("TLS verification must not be disabled")
    if re.search(r"\bcurl\b", source):
        fail("credentials must stay in Noctalia's native HTTP client")
    if re.search(r"noctalia\.log\s*\(", source):
        fail("network code must not log credential-bearing values")

    print("Smoke checks passed.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
