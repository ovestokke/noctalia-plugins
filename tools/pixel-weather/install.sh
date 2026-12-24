#!/bin/sh
# Optional installer for an extracted standalone archive. No downloads or sudo.
set -eu
fail() { printf 'Pixel Weather: %s\n' "$*" >&2; exit 1; }
cd -- "$(dirname -- "$0")"
id=ovestokke/pixel-weather
name=pixel-weather-standalone
dest=${XDG_DATA_HOME:-$HOME/.local/share}/$name
case "$dest" in /*) ;; *) fail 'Use an absolute XDG_DATA_HOME.' ;; esac
sources=$(noctalia msg plugins source list) || fail 'Start Noctalia first.'
plugins=$(noctalia msg plugins list) || fail 'Cannot read installed plugins.'
if printf '%s\n' "$sources" | grep -q "^$name "; then
  fail 'This source is already registered. No changes made.'
fi
if printf '%s\n' "$plugins" | grep -q "^$id "; then
  fail 'Another source already provides Pixel Weather. No changes made.'
fi
[ "$(./pixel-weather/bin/pixel-weather --version)" = "pixel-weather $(cat pixel-weather/bin/VERSION)" ] || fail 'The engine cannot run on this system.'
noctalia plugins lint ./pixel-weather
mkdir -p -- "$(dirname -- "$dest")"
mkdir -- "$dest" || fail "Cannot create $dest. Existing files will not be replaced."
cp -R -- catalog.toml pixel-weather "$dest/"
noctalia msg plugins source add "$name" path "$dest"
# Wait for the configuration reload before enabling the exact source we added.
for delay in 0.1 0.2 0.4 0.8 1 1; do
  sleep "$delay"
  plugins=$(noctalia msg plugins list)
  case "
$plugins
" in *"
$id [$name] "*)
    noctalia msg plugins enable "$id"
    printf 'Pixel Weather enabled. Open it with: noctalia msg panel-toggle %s:panel\n' "$id"
    exit 0 ;;
  esac
done
fail 'Could not confirm the source. Check Settings → Plugins before enabling Pixel Weather.'
