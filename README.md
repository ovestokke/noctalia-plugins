# Noctalia plugins

Noctalia v5 plugins by Ove Stokke.

## Plugins

| Plugin | What it does |
| --- | --- |
| [`ovestokke/pixel-weather`](pixel-weather/) | Pixel-art weather scenes (Fjord, Bryggene, Tjern, Munkegata, New York) with hourly and seven-day MET Norway forecasts. Bundles static Linux binaries for `x86_64` and `aarch64`. |
| [`ovestokke/memos`](memos/) | Capture private Memos notes, browse recent notes, and get synchronized reminders. |
| [`ovestokke/nodus`](nodus/) | Experimental Linux client for Nodus notes and checklists, with a bundled helper for `x86_64` and `aarch64`. |

| Fjord | Bryggene | Tjern | Munkegata | New York |
| --- | --- | --- | --- | --- |
| ![Fjord animated preview](pixel-weather/previews/fjord.gif) | ![Bryggene animated preview](pixel-weather/previews/bryggene.gif) | ![Tjern animated preview](pixel-weather/previews/tjern.gif) | ![Munkegata at night in the rain](pixel-weather/previews/munkegata.gif) | ![New York animated preview](pixel-weather/previews/new_york.gif) |

| Bryggene (night snow) | Fjord (Kelvin) |
| --- | --- |
| ![Bryggene night snow](pixel-weather/previews/bryggene-snow.png) | ![Fjord in Kelvin](pixel-weather/previews/fjord-kelvin.png) |

## Install

Add this repository as a Noctalia Git source and enable the plugins you want:

```sh
noctalia msg plugins source add ovestokke git \
  https://github.com/ovestokke/noctalia-plugins
noctalia msg plugins enable ovestokke/pixel-weather
```

You do not need Rust, Go, or a local build step. The Linux binaries for Pixel Weather and Nodus are built in GitHub Actions and checked into `main`.

See [`pixel-weather/README.md`](pixel-weather/README.md), [`memos/README.md`](memos/README.md), and [`nodus/README.md`](nodus/README.md) for settings and details for each plugin.

## Update

Noctalia updates custom Git sources automatically when auto-updates are on. To update by hand:

```sh
noctalia msg plugins update ovestokke
```

## Local development

Add a local checkout as a `path` source:

```sh
noctalia msg plugins source add ovestokke-dev path /path/to/noctalia-plugins
noctalia msg plugins enable ovestokke/pixel-weather
noctalia msg plugins enable ovestokke/memos
noctalia msg plugins enable ovestokke/nodus
```

Noctalia reads `catalog.toml` from the repository root and loads each plugin from its own directory.
