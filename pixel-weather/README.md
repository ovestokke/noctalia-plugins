# Pixel Weather

A weather plugin for Noctalia that renders live pixel-art scenes with real sun and moon lighting and forecasts from [MET Norway](https://www.met.no/).

It ships with three Norwegian scenes: Fjord (sailboat and kayaker), Bryggene (Trondheim wharves, Gamle Bybro with walkers, birds, and chimney smoke below 6 °C), and Tjern (forest tarn with ducks during the day). When the temperature drops to −4 °C or below, the water freezes over, adding skaters on Nidelva and a roe deer on the tarn. Between 20 December and 4 January, Christmas lights appear in each scene.

| Fjord | Bryggene | Tjern |
| --- | --- | --- |
| ![Fjord animated preview](previews/fjord.gif) | ![Bryggene animated preview](previews/bryggene.gif) | ![Tjern animated preview](previews/tjern.gif) |

## Plugin

| Field | Value |
| --- | --- |
| ID | `ovestokke/pixel-weather` |
| Entries | Bar widget: `bar`; dropdown panel: `panel` |

## Requirements

- Noctalia with plugin API 59 on Linux (`x86_64` or `aarch64`)
- `sh`, `uname`, and `xdg-open`

The Rust engine from [`ovestokke/pixel-weather`](https://github.com/ovestokke/pixel-weather) is built in GitHub Actions and bundled in `pixel-weather/bin/`. You do not need Rust or Cargo to install it.

## Install

Add this repository as a Git source in Noctalia and enable Pixel Weather:

```sh
noctalia msg plugins source add ovestokke git \
  https://github.com/ovestokke/noctalia-plugins
noctalia msg plugins enable ovestokke/pixel-weather
```

If you already use the `ovestokke` source, update it instead:

```sh
noctalia msg plugins update ovestokke
noctalia msg plugins enable ovestokke/pixel-weather
```

Add the Pixel Weather widget in Noctalia's bar editor. Open Settings → Plugins → Pixel Weather to pick a scene, set your location if you want to override Noctalia's, and turn on MET Norway forecasts.

To try the panel with bundled sample data and no network calls:

```sh
noctalia msg panel-open ovestokke/pixel-weather:panel fixture
```

## Usage

Click the cloud icon in your bar to open the dropdown panel, or run:

```sh
noctalia msg panel-toggle ovestokke/pixel-weather:panel
```

The scene shows the place name, current temperature, and wind speed and direction. Below it, warm bars show hourly temperatures and blue bars show precipitation in mm/h. Click any hour to preview that time in the scene without making new requests, and click Back to now to return. The bottom row shows the next seven days in your local time zone.

## Previews

| Fjord (day) | Bryggene (day) | Tjern (day) |
| --- | --- | --- |
| ![Fjord daytime](previews/fjord.png) | ![Bryggene daytime](previews/bryggene.png) | ![Tjern daytime](previews/tjern.png) |

| Bryggene (night snow) | Fjord (Kelvin) |
| --- | --- |
| ![Bryggene night snow](previews/bryggene-snow.png) | ![Fjord in Kelvin](previews/fjord-kelvin.png) |

## Settings

All options live under Settings → Plugins → Pixel Weather:

| Setting | Key | Notes |
| --- | --- | --- |
| Scene motif | `motif` | `fjord` (default), `bryggene`, or `tjern`. Changing it restarts the scene right away. |
| Temperature unit | `temp_unit` | `c` for Celsius (default) or `k` for Kelvin. Used in the scene, bar widget, hourly chart, and seven-day row. |
| Place name | `location_name` | Optional label shown in the scene. |
| Latitude and longitude | `latitude`, `longitude` | Decimal coordinates such as `63.4305` and `10.3951`. Leave both blank to follow Noctalia's location setting, with Trondheim as fallback. |
| MET Norway forecasts | `met_consent` | Off by default. Turn this on after reading the [MET API terms](https://api.met.no/doc/TermsOfService) to fetch forecasts. Leave it off for local sun, moon, and seasonal lighting only. |

## IPC

```sh
noctalia msg panel-toggle ovestokke/pixel-weather:panel
noctalia msg panel-open ovestokke/pixel-weather:panel location
noctalia msg panel-open ovestokke/pixel-weather:panel fixture
```

## Update and uninstall

Update the source manually at any time (or let Noctalia auto-update it):

```sh
noctalia msg plugins update ovestokke
```

To uninstall, remove the bar widget and disable the plugin:

```sh
noctalia msg plugins disable ovestokke/pixel-weather
```

If you do not use other plugins from this repository, remove the source too:

```sh
noctalia msg plugins source remove ovestokke
```

## Notes

- When `latitude` and `longitude` are empty, Pixel Weather reads Noctalia's own location setting or cache and falls back to Trondheim. It never runs an automatic IP lookup.
- With MET forecasts turned on, the engine sends coordinates rounded to four decimal places to `api.met.no` (Locationforecast 2.0 `compact`) and caches responses in `$XDG_CACHE_HOME/pixel-weather` (default `~/.cache/pixel-weather`). The plugin also saves the latest display snapshot in `last-status.json` inside its plugin data directory so the hourly and weekly bars draw immediately when you reopen the dropdown.
- Closing the panel stops the engine process. The bar widget does not run a background process.
- Linux binaries (`x86_64` and `aarch64`) are synced from [`ovestokke/pixel-weather`](https://github.com/ovestokke/pixel-weather) by [`.github/workflows/sync-pixel-weather.yml`](../.github/workflows/sync-pixel-weather.yml).

Forecast data comes from [MET Norway](https://www.met.no/) under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) and is subject to the [MET API terms](https://api.met.no/doc/TermsOfService).

All code and pixel art are original and MIT licensed, conceptually inspired by an X/Twitter post by Aaditya Chowdhury.
