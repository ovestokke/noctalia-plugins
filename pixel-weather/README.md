# Pixel Weather

Watch the light and weather change over a pixel-art fjord. Select an hour to see the forecast for that time, or check the next seven days below the scene.

## Plugin

| Field | Value |
| --- | --- |
| ID | `ovestokke/pixel-weather` |
| Entries | Bar widget: `bar`; panel: `panel` |

## Requirements

- Noctalia with plugin API 59 (tested on 5.8.0, Linux x86_64).
- `pixel-weather` 0.1.0, the separate Rust engine. Building it requires Rust 1.88 or newer, Cargo, Git and a C toolchain.
- `xdg-open` from xdg-utils to open the terms and attribution links.

## Install

### 1. Install the engine

The plugin does not download or update executables. Install the matching engine from the `v0.1.0` tag:

```sh
cargo install --locked --git https://github.com/ovestokke/pixel-weather \
  --tag v0.1.0 --root "$HOME/.local" pixel-weather
command -v pixel-weather
pixel-weather --version
```

Check that the commands report `$HOME/.local/bin/pixel-weather` and `pixel-weather 0.1.0`. Noctalia must also have `$HOME/.local/bin` on its `PATH`. If you change your desktop session's `PATH`, sign out and back in before enabling the plugin. If you already have the matching engine source, you can instead run `cargo install --locked --path . --root "$HOME/.local"` from that checkout.

### 2. Create a Pixel Weather source

Pixel Weather 0.1.0 is on the `pixel-weather-v0.1.0` branch, not `main`. Check existing sources first:

```sh
noctalia msg plugins source list
```

**Stop if another source provides `ovestokke/pixel-weather`.** The Python prototype uses the same ID. Do not register a second copy or overwrite the prototype's directory.

Clone the branch, then copy just Pixel Weather into a new directory. The staging script creates a one-plugin catalog, refuses to overwrite an existing destination and runs Noctalia's linter if available. It does not install the engine or register a source. Your existing Memos and Nodus sources can stay in place.

```sh
checkout="$HOME/.local/share/noctalia-plugins-pixel-weather-v0.1.0"
dest="$HOME/.local/share/pixel-weather-v010"
git clone --branch pixel-weather-v0.1.0 --single-branch \
  https://github.com/ovestokke/noctalia-plugins "$checkout" &&
sh "$checkout/tools/stage_pixel_weather_source.sh" "$dest" &&
noctalia msg plugins source add pixel-weather-v010 path "$dest"
```

### 3. Enable and test

Keep the staged directory in place. Once the catalog is available, enable Pixel Weather and check the sample forecast:

```sh
noctalia msg plugins enable ovestokke/pixel-weather
noctalia msg panel-open ovestokke/pixel-weather:panel fixture
```

Close the sample panel before opening the normal forecast. If the engine is missing, check the version and the `PATH` inherited by Noctalia.

## Usage

Add the optional `bar` widget in the bar editor. Click the cloud to toggle the `panel`, or run:

```sh
noctalia msg panel-toggle ovestokke/pixel-weather:panel
```

Open **Location** and enter coordinates. You can also use **Search** or **Suggest via IP**. Check the result before saving. Choose **Save without MET** for local sun and moon positions only, or read and accept the MET terms to enable forecasts. You can turn forecasts off again by saving without MET.

The scene shows temperature in °C and wind speed in m/s with the direction the wind comes from. Warm bars show relative temperature and blue bars show precipitation in mm/h. Click a bar to preview that hour without requesting new data. **Back to now** restores the current forecast.

Times use your system time zone. The daily row starts tomorrow and shows a representative icon and the lowest and highest temperatures among available forecast samples. Days without samples are omitted.

## IPC

Open the location editor directly, or preview sample forecasts without contacting MET or saving changes:

```sh
noctalia msg panel-open ovestokke/pixel-weather:panel location
noctalia msg panel-open ovestokke/pixel-weather:panel fixture
```

## Update and uninstall

Noctalia reads a copy, not the Git checkout. To prepare an update without changing the running plugin:

```sh
checkout="$HOME/.local/share/noctalia-plugins-pixel-weather-v0.1.0"
dest="$HOME/.local/share/pixel-weather-v010"
git -C "$checkout" pull --ff-only &&
sh "$checkout/tools/stage_pixel_weather_source.sh" "$dest.new"
```

After staging succeeds, close the panel and disable the plugin. Rename `pixel-weather-v010` to an unused backup name, then rename `pixel-weather-v010.new` to `pixel-weather-v010` in the same directory. Run `noctalia msg plugins update pixel-weather-v010` and enable the plugin again. The engine is installed separately; check the required version before updating it.

To uninstall, remove the widget from your bar if you added it, close the panel and disable the plugin:

```sh
noctalia msg plugins disable ovestokke/pixel-weather
```

Run `noctalia msg plugins source remove pixel-weather-v010`. You can then delete the staged directory and the separate clone if they contain no local work. Leave unrelated sources in place.

If you installed the engine with the command above and no other application needs it, run:

```sh
cargo uninstall --root "$HOME/.local" pixel-weather
```

These steps do not target saved location or forecast cache files. See below for their locations.

## Notes

- The first location suggestion comes from Noctalia's local settings or location cache, with Trondheim as a fallback. The plugin stores the name, coordinates and forecast consent in `place.json` in its data directory.
- **Search** sends the place name to `https://api.noctalia.dev/geocode`. **Suggest via IP** asks `https://api.noctalia.dev/geolocate` to estimate your location from your IP address. Neither runs automatically. Offline mode disables both and prevents new forecast requests.
- With consent, the engine sends coordinates truncated to four decimal places to `api.met.no` for Locationforecast and caches responses under `$XDG_CACHE_HOME/pixel-weather` (default `~/.cache/pixel-weather`). Disabling forecasts does not erase existing cache files.
- Noctalia launches `pixel-weather` with the location as command-line arguments. The engine sends frames to the native pixel stream and exchanges status and hour selections via temporary files beside its socket in `$XDG_RUNTIME_DIR`. Closing the panel disconnects the stream and stops rendering. The bar widget runs no engine of its own.

Forecast data: [MET Norway](https://www.met.no/) under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Pixel Weather rounds values and summarizes forecast samples. See the [MET API terms](https://api.met.no/doc/TermsOfService).
