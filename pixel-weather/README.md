# Pixel Weather

Animated Norwegian pixel-art weather scenes for Noctalia, backed by live astronomical lighting and optional forecasts from [MET Norway](https://www.met.no/).

Choose between three scenes — **Fjord** (with sailboat and kayaker), **Bryggene** (with walkers on Gamle Bybro, animated birds, and chimney smoke at `<= 6 °C`), and **Tjern** (with a daytime pair of swimming ducks). Below −4 °C the water freezes over (quiet ice on the fjord, skaters on Nidelva by Bryggene, roe deer on the frozen tarn), and from 20 December to 4 January seasonal Christmas lights appear. Click any hour bar to preview the sky and forecast for that hour, or scan the next seven days below.

| Fjord | Bryggene | Tjern |
| --- | --- | --- |
| ![Fjord animated preview](../docs/pixel-weather/fjord.gif) | ![Bryggene animated preview](../docs/pixel-weather/bryggene.gif) | ![Tjern animated preview](../docs/pixel-weather/tjern.gif) |

## Plugin

| Field | Value |
| --- | --- |
| ID | `ovestokke/pixel-weather` |
| Entries | Bar widget: `bar`; dropdown panel: `panel` |

## Requirements

- Noctalia with plugin API 59 on Linux (`x86_64` or `aarch64`).
- `sh`, `uname`, and `xdg-open` (from `xdg-utils`).
- The static Linux `pixel-weather` engine from [`ovestokke/pixel-weather`](https://github.com/ovestokke/pixel-weather) is bundled in `pixel-weather/bin/`. No Rust toolchain, local compilation, or separate download is needed.

## Install

Add this repository as a Noctalia Git source and enable Pixel Weather:

```sh
noctalia msg plugins source add ovestokke git \
  https://github.com/ovestokke/noctalia-plugins
noctalia msg plugins enable ovestokke/pixel-weather
```

If you already added the `ovestokke` source earlier, update it instead:

```sh
noctalia msg plugins update ovestokke
noctalia msg plugins enable ovestokke/pixel-weather
```

Add the **Pixel Weather** bar widget in Noctalia's bar editor. Then open **Settings → Plugins → Pixel Weather** to pick a scene motif, configure your location (optional), and enable MET Norway forecasts.

To preview the panel with sample data without contacting MET:

```sh
noctalia msg panel-open ovestokke/pixel-weather:panel fixture
```

## Usage

Click the cloud icon in the bar to open the dropdown panel, or toggle it with:

```sh
noctalia msg panel-toggle ovestokke/pixel-weather:panel
```

- The scene and bar widget display the current temperature in °C or Kelvin (K), and the scene shows the place label and wind speed in m/s with wind direction.
- Warm bars show relative hourly temperature and blue bars show precipitation in mm/h; the header shows the active hour's temperature and precipitation.
- Click any hour bar to preview that hour in the scene without making new network requests. Click **Back to now** to return to the current hour.
- The seven-day row starts tomorrow and shows daily low/high temperatures (in °C or K) and a representative weather icon in your local time zone.

## Previews

Static captures from the v0.3.0 Rust engine (512×380, daytime, night snow with holiday lights, and Kelvin HUD):

| Fjord (day) | Bryggene (day) | Tjern (day) |
| --- | --- | --- |
| ![Fjord daytime](../docs/pixel-weather/fjord.png) | ![Bryggene daytime](../docs/pixel-weather/bryggene.png) | ![Tjern daytime](../docs/pixel-weather/tjern.png) |

| Bryggene (night snow) | Fjord (Kelvin) |
| --- | --- |
| ![Bryggene night snow](../docs/pixel-weather/bryggene-snow.png) | ![Fjord in Kelvin](../docs/pixel-weather/fjord-kelvin.png) |

## Settings

Configure Pixel Weather under **Settings → Plugins → Pixel Weather**:

- **Scene motif** (`motif`): choose **Fjord** (`fjord`, default), **Bryggene** (`bryggene`), or **Tjern** (`tjern`). Changing the motif restarts the scene immediately.
- **Temperature unit** (`temp_unit`): choose **Celsius (°C)** (`c`, default) or **Kelvin (K)** (`k`). Applies to the scene HUD, bar widget, hourly chart, and seven-day row.
- **Place name** (`location_name`): optional label shown in the scene.
- **Latitude** (`latitude`) and **Longitude** (`longitude`): decimal coordinates (for example `63.4305` and `10.3951`). Leave both empty to follow Noctalia's own location setting, with Trondheim as fallback.
- **Enable MET Norway forecasts** (`met_consent`): off by default. Turn this on after reviewing the [MET API terms](https://api.met.no/doc/TermsOfService) to fetch live forecasts. Leave it off for local sun, moon, and seasonal lighting only.

## IPC

```sh
# Toggle the dropdown panel
noctalia msg panel-toggle ovestokke/pixel-weather:panel

# Open Pixel Weather plugin settings
noctalia msg panel-open ovestokke/pixel-weather:panel location

# Preview offline sample forecast without contacting MET
noctalia msg panel-open ovestokke/pixel-weather:panel fixture
```

## Update and uninstall

Noctalia updates Git sources automatically when auto-updates are enabled. To update manually:

```sh
noctalia msg plugins update ovestokke
```

To uninstall, remove the bar widget and disable the plugin:

```sh
noctalia msg plugins disable ovestokke/pixel-weather
```

If you do not use other plugins from this catalog, you can also remove the source:

```sh
noctalia msg plugins source remove ovestokke
```

## Notes

- When latitude and longitude are left empty, Pixel Weather reads Noctalia's local location setting or location cache (falling back to Trondheim). It never performs automatic IP geolocation.
- With **Enable MET Norway forecasts** enabled, the engine sends coordinates rounded to four decimal places to `api.met.no` (Locationforecast 2.0 `compact`) and caches responses under `$XDG_CACHE_HOME/pixel-weather` (default `~/.cache/pixel-weather`). The plugin also keeps a short-lived display cache (`last-status.json` in its plugin data directory) so hourly and weekly bars appear immediately when reopening the dropdown.
- Closing the panel disconnects the pixel stream and stops the engine process cleanly; the bar widget runs no background process.
- Engine binaries (`x86_64` and `aarch64`) are synced automatically from [`ovestokke/pixel-weather`](https://github.com/ovestokke/pixel-weather) by [`.github/workflows/sync-pixel-weather.yml`](../.github/workflows/sync-pixel-weather.yml).

Forecast data: [MET Norway](https://www.met.no/) under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). See the [MET API terms](https://api.met.no/doc/TermsOfService).

All code and pixel art are 100% original (MIT licensed), conceptually inspired by an X/Twitter post by Aaditya Chowdhury.
