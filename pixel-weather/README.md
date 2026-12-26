# Pixel Weather

Pixel-art weather panel for Noctalia, with sun and moon lighting for your coordinates and optional forecasts from [MET Norway](https://www.met.no/).

Five scenes are included: Fjord (sailboat and kayaker), Bryggene (Trondheim wharves, Gamle Bybro with walkers, birds, and chimney smoke at 6 °C or below), Tjern (forest tarn with ducks during the day), Munkegata (Trondheim’s Torvet with pedestrians, streetlights and reflections in puddles), and New York (a brick Manhattan side street framing the Empire State Building). At −4 °C or below, the water freezes: ice covers the fjord, skaters appear on Nidelva, and a roe deer stands on the tarn. From 20 December to 4 January, Christmas lights appear in each scene.

| Fjord | Bryggene | Tjern | Munkegata | New York |
| --- | --- | --- | --- | --- |
| ![Fjord animated preview](previews/fjord.gif) | ![Bryggene animated preview](previews/bryggene.gif) | ![Tjern animated preview](previews/tjern.gif) | ![Munkegata at night in the rain](previews/munkegata.gif) | ![New York animated preview](previews/new_york.gif) |

## Plugin

| Field | Value |
| --- | --- |
| ID | `ovestokke/pixel-weather` |
| Entries | Bar widget: `bar`; dropdown panel: `panel` |

## Requirements

- Noctalia with plugin API 59 on Linux (`x86_64` or `aarch64`)
- `sh`, `uname`, and `xdg-open`

The Rust engine lives in its own repository ([`ovestokke/pixel-weather`](https://github.com/ovestokke/pixel-weather)) so it can be built, tested, and released independently. GitHub Actions bundles the static Linux binaries into `pixel-weather/bin/` here, so Noctalia users do not need Rust or Cargo.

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

Then finish setup in Noctalia:

1. Add the Pixel Weather widget in Noctalia's bar editor.
2. Open Settings → Plugins → Pixel Weather.
3. Choose a scene motif and optionally set your coordinates.
4. Turn on MET Norway forecasts if you want live weather data.

To try the panel with sample data and no network calls:

```sh
noctalia msg panel-open ovestokke/pixel-weather:panel fixture
```

## Usage

Click the cloud icon in your bar to open the dropdown panel, or run:

```sh
noctalia msg panel-toggle ovestokke/pixel-weather:panel
```

The scene shows the place name, current temperature, and wind speed and direction. Below it, warm bars show hourly temperatures and blue bars show precipitation in mm/h. Click any hour bar to preview that time without a network request. Click Back to now to return to the current hour. The bottom row shows the next seven days in your local time zone.

## Previews

| Fjord (day) | Bryggene (day) | Tjern (day) | New York |
| --- | --- | --- | --- |
| ![Fjord daytime](previews/fjord.png) | ![Bryggene daytime](previews/bryggene.png) | ![Tjern daytime](previews/tjern.png) | ![New York](previews/new_york.png) |

| Bryggene (night snow) | Fjord (Kelvin) |
| --- | --- |
| ![Bryggene night snow](previews/bryggene-snow.png) | ![Fjord in Kelvin](previews/fjord-kelvin.png) |

## Settings

All options live under Settings → Plugins → Pixel Weather:

| Setting | Key | Details |
| --- | --- | --- |
| Scene motif | `motif` | `fjord` (default), `bryggene`, `tjern`, `munkegata`, or `new_york`. Changing this setting restarts the scene. |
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

Update the source manually, or let Noctalia auto-update it:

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

- When `latitude` and `longitude` are blank, Pixel Weather reads Noctalia's location setting or cache and falls back to Trondheim. It never runs an automatic IP lookup.
- When MET forecasts are on, the engine sends coordinates rounded to four decimal places to `api.met.no` (Locationforecast 2.0 `compact`) and caches responses in `$XDG_CACHE_HOME/pixel-weather` (default `~/.cache/pixel-weather`). The plugin also saves the latest display snapshot in `last-status.json` inside its plugin data directory so hourly and weekly bars appear right away when you reopen the dropdown.
- Closing the panel stops the engine process. The bar widget runs no background process.
- Linux binaries (`x86_64` and `aarch64`) are synced from [`ovestokke/pixel-weather`](https://github.com/ovestokke/pixel-weather) by [`.github/workflows/sync-pixel-weather.yml`](../.github/workflows/sync-pixel-weather.yml).

Forecast data comes from [MET Norway](https://www.met.no/) under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) and is subject to the [MET API terms](https://api.met.no/doc/TermsOfService).

All code and pixel art are original and MIT licensed, conceptually inspired by an X/Twitter post by Aaditya Chowdhury.
