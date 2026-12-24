# Pixel Weather

Watch the light, seasons, and weather change over animated Norwegian pixel-art scenes — **Fjord**, **Bryggene**, or **Tjern**. Below −4 °C the water freezes over (quiet ice on the fjord, skaters on Nidelva by Bryggene, roe deer on the frozen tarn), and from 20 December to 4 January seasonal holiday lights appear. Select an hour to preview the forecast for that time, or check the next seven days below the scene.

## Plugin

| Field | Value |
| --- | --- |
| ID | `ovestokke/pixel-weather` |
| Entries | Bar widget: `bar`; panel: `panel` |

## Requirements

- Noctalia with plugin API 59 (Linux `x86_64` or `aarch64`).
- The static Linux `pixel-weather` engine from [`ovestokke/pixel-weather`](https://github.com/ovestokke/pixel-weather) is built in GitHub Actions and bundled in `pixel-weather/bin/` on the `main` branch. No Rust toolchain, local compilation, or separate download is needed.
- `sh`, `uname`, and `xdg-open` (from xdg-utils) to select the bundled engine and open the terms and attribution links.

## Install

Check existing plugin sources first if you previously installed an older Pixel Weather prototype:

```sh
noctalia msg plugins source list
```

If another source already provides `ovestokke/pixel-weather`, disable and remove that source first so Noctalia does not see duplicate plugin IDs.

Add this repository as a Noctalia Git source and enable Pixel Weather:

```sh
noctalia msg plugins source add ovestokke git \
  https://github.com/ovestokke/noctalia-plugins
noctalia msg plugins enable ovestokke/pixel-weather
```

If you already have the `ovestokke` source registered, update it instead of adding it again:

```sh
noctalia msg plugins update ovestokke
noctalia msg plugins enable ovestokke/pixel-weather
```

Test the offline sample forecast before configuring a location:

```sh
noctalia msg panel-open ovestokke/pixel-weather:panel fixture
```

Close the sample panel before opening the normal forecast.

## Usage

Add the `bar` widget in the bar editor and click the cloud icon to open the dropdown panel, or run:

```sh
noctalia msg panel-toggle ovestokke/pixel-weather:panel
```

The scene shows temperature in °C and wind speed in m/s with the direction the wind comes from. Warm bars show relative temperature and blue bars show precipitation in mm/h. Click a bar to preview that hour without requesting new data. **Back to now** restores the current forecast.

Times use your system time zone. The daily row starts tomorrow and shows a representative icon and the lowest and highest temperatures among available forecast samples. Days without samples are omitted.

## Settings

Configure Pixel Weather under **Settings → Plugins → Pixel Weather**:

- **Scene motif** (`motif`): choose between **Fjord** (`fjord`, default), **Bryggene** (`bryggene`), and **Tjern** (`tjern`). Changing the motif restarts the scene stream immediately.
- **Place name** (`location_name`): optional label shown in the weather scene.
- **Latitude** (`latitude`) and **Longitude** (`longitude`): decimal coordinates for your location, or leave both empty to follow Noctalia's system location (with Trondheim as fallback).
- **Enable MET Norway forecasts** (`met_consent`): turn this on after reviewing the [MET API terms](https://api.met.no/doc/TermsOfService) to fetch forecasts. Leave it off for local sun and moon positions only.

## IPC

Open the plugin settings directly, or preview sample forecasts without contacting MET:

```sh
noctalia msg panel-open ovestokke/pixel-weather:panel location
noctalia msg panel-open ovestokke/pixel-weather:panel fixture
```

## Update and uninstall

Noctalia updates Git sources automatically when plugin auto-updates are enabled. To update manually:

```sh
noctalia msg plugins update ovestokke
```

To uninstall, remove the optional bar widget, close the panel, and disable Pixel Weather:

```sh
noctalia msg plugins disable ovestokke/pixel-weather
```

If you do not use any other plugins from this catalog, you can also remove the source:

```sh
noctalia msg plugins source remove ovestokke
```

These steps do not delete saved location or forecast cache files. See below for their locations.

## Notes

- When latitude and longitude are empty in plugin settings, Pixel Weather falls back to Noctalia's local settings or location cache, with Trondheim as a fallback. It never triggers an automatic IP lookup.
- With **Enable MET Norway forecasts** turned on, the engine sends coordinates truncated to four decimal places to `api.met.no` for Locationforecast and caches responses under `$XDG_CACHE_HOME/pixel-weather` (default `~/.cache/pixel-weather`). Disabling forecasts does not erase existing cache files.
- Noctalia launches the bundled engine (`pixel-weather/bin/pixel-weather`) with the location as command-line arguments. The engine sends frames to the native pixel stream and exchanges status and hour selections via temporary files beside its socket in `$XDG_RUNTIME_DIR`. Closing the panel disconnects the stream and stops rendering. The bar widget runs no engine of its own.

## Engine pipeline and local development

The bundled Linux binaries (`x86_64` and `aarch64`) are built directly in GitHub Actions by [`.github/workflows/sync-pixel-weather.yml`](../.github/workflows/sync-pixel-weather.yml):

1. The workflow checks [`ovestokke/pixel-weather`](https://github.com/ovestokke/pixel-weather) `main` automatically every 6 hours and only rebuilds when a new engine commit is available. You can also trigger it immediately via **Actions → Sync Pixel Weather engine → Run workflow** (or `gh workflow run sync-pixel-weather.yml -f engine_ref=main`).
2. GitHub builds static musl binaries from [`ovestokke/pixel-weather`](https://github.com/ovestokke/pixel-weather) on native `x86_64` and `aarch64` runners, runs the engine stream check, updates `pixel-weather/bin/` with `SHA256SUMS` and `SOURCE`, validates the catalog and Lua/Python tests, and opens a pull request against `main`.
3. Merge the pull request to publish the update to all Noctalia users.

For local plugin development without a synced `pixel-weather/bin/` directory, `panel.luau` falls back to `pixel-weather` on Noctalia's `PATH`.

Forecast data: [MET Norway](https://www.met.no/) under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Pixel Weather rounds values and summarizes forecast samples. See the [MET API terms](https://api.met.no/doc/TermsOfService).
