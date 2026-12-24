# Noctalia plugins

Noctalia v5 plugins maintained by Ove Stokke.

## Plugins

| Plugin | Description |
| --- | --- |
| [`ovestokke/pixel-weather`](pixel-weather/) | Animated Norwegian pixel-art weather scenes (**Fjord**, **Bryggene**, **Tjern**) with hourly and seven-day MET Norway forecasts. Includes prebuilt static Linux binaries for `x86_64` and `aarch64`. |
| [`ovestokke/memos`](memos/) | Capture private Memos notes, browse recent notes, and receive synchronized reminders. |
| [`ovestokke/nodus`](nodus/) | Experimental Linux client for Nodus notes and checklists with a bundled helper for `x86_64` and `aarch64`. |

### Pixel Weather previews

| Fjord | Bryggene | Tjern |
| --- | --- | --- |
| ![Fjord animated preview](pixel-weather/previews/fjord.gif) | ![Bryggene animated preview](pixel-weather/previews/bryggene.gif) | ![Tjern animated preview](pixel-weather/previews/tjern.gif) |

| Bryggene (night snow) | Fjord (Kelvin) |
| --- | --- |
| ![Bryggene night snow](pixel-weather/previews/bryggene-snow.png) | ![Fjord in Kelvin](pixel-weather/previews/fjord-kelvin.png) |

## Install

Add this repository as a Noctalia Git source, then enable the plugins you want:

```sh
noctalia msg plugins source add ovestokke git \
  https://github.com/ovestokke/noctalia-plugins
noctalia msg plugins enable ovestokke/pixel-weather
```

No Rust, Go, or local build is required. The prebuilt Linux binaries for Pixel Weather and Nodus are built in GitHub Actions and shipped directly on `main`.

- **Pixel Weather**: add the `bar` widget from Noctalia's bar editor, then open **Settings → Plugins → Pixel Weather** to pick a scene motif (**Fjord**, **Bryggene**, or **Tjern**), set a location (or follow Noctalia's location), and turn on MET Norway forecasts. See [`pixel-weather/README.md`](pixel-weather/README.md).
- **Memos**: enable `ovestokke/memos`, add its bar widget, set your Memos URL in plugin settings, and save an access token in the panel. See [`memos/README.md`](memos/README.md).
- **Nodus**: enable `ovestokke/nodus`, add its bar widget, set your server in plugin settings, and pair the device in the panel. See [`nodus/README.md`](nodus/README.md).

## Update

Noctalia updates Git sources automatically when auto-updates are enabled. To update manually:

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

Noctalia reads `catalog.toml` at the repository root and loads each plugin from its subdirectory.
