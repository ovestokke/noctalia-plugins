# Noctalia plugins

Noctalia v5 plugins maintained by Ove Stokke.

## Plugins

| Plugin | Description |
| --- | --- |
| [`ovestokke/memos`](memos/) | Capture private Memos notes, browse recent notes, and receive synchronized reminders. |
| [`ovestokke/nodus`](nodus/) | Experimental Linux client for Nodus notes and checklists. Includes its helper for x86_64 and ARM64; not production-ready. |
| [`ovestokke/pixel-weather`](pixel-weather/) | Animated Norwegian pixel-art weather scenes (Fjord, Bryggene, Tjern) with hourly and seven-day forecasts from MET Norway. Includes the static Linux engine for x86_64 and ARM64. |

## Install

Add this repository as a Noctalia git source, then enable the plugins you want:

```sh
noctalia msg plugins source add ovestokke git \
  https://github.com/ovestokke/noctalia-plugins
noctalia msg plugins enable ovestokke/pixel-weather
```

For **Pixel Weather**, no Rust toolchain, local build, or separate engine install is needed once the `main` branch has been synced by GitHub Actions. If you previously installed an older prototype or local test source with the same `ovestokke/pixel-weather` ID, disable and remove that source first.

For **Memos**, enable `ovestokke/memos` from the same source:

```sh
noctalia msg plugins enable ovestokke/memos
```

Add the Memos bar widget from Noctalia's widget picker. Under **Settings → Plugins → Memos**, configure the Memos instance URL. Open the plugin panel's settings view to save a personal access token locally.

Noctalia updates custom git sources automatically when plugin auto-updates are enabled. To update this source manually:

```sh
noctalia msg plugins update ovestokke
```

To use Nodus, enable `ovestokke/nodus` from the same catalog and add its bar widget. Set the server under **Settings → Plugins → Nodus**, then select **Pair device** in its panel. No clone, Go installation or helper build is needed.

See [`memos/README.md`](memos/README.md), [`nodus/README.md`](nodus/README.md), and [`pixel-weather/README.md`](pixel-weather/README.md) for setup, security details, tests, and current limitations.

## Local development

Add the repository root as a path source:

```sh
noctalia msg plugins source add ovestokke-dev path /path/to/noctalia-plugins
noctalia msg plugins enable ovestokke/memos
# Nodus uses its bundled helper; pair through the plugin panel:
noctalia msg plugins enable ovestokke/nodus
# Pixel Weather requires pixel-weather 0.1.0 on Noctalia's PATH:
noctalia msg plugins enable ovestokke/pixel-weather
```

Noctalia expects `catalog.toml` at the repository root and each plugin in its own subdirectory.
