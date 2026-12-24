#!/bin/sh
# Build a private path source, never modifying the active Python prototype.
set -eu
engine=${1:-"$HOME/Projects/pixel-weather/target/release/pixel-weather"}
engine=$(realpath "$engine")
cd "$(dirname "$0")/.."
root=${XDG_DATA_HOME:-$HOME/.local/share}/pixel-weather-rust-test
plugin=$root/pixel-weather-test
if ! test -x "$engine"; then echo "Missing executable: $engine" >&2; exit 1; fi
usage=$("$engine" --help 2>&1)
if ! printf '%s' "$usage" | grep -q -- '--offline.*--fixture.*--met-user-agent' ||
   ! printf '%s' "$usage" | grep -q -- '--hud-locale en|nb'; then
  echo 'Build the current engine with a pixel HUD and explicit forecast modes before staging.' >&2
  exit 1
fi
mkdir -p "$plugin/bin" "$plugin/translations"
sed -e 's/^dependencies = \[.*\]$/dependencies = ["xdg-open"]/' -e 's|ovestokke/pixel-weather"|ovestokke/pixel-weather-test"|'  -e 's/^name = "Pixel Weather"/name = "Pixel Weather (Rust test)"/' pixel-weather/plugin.toml > "$plugin/plugin.toml"
sed 's|ovestokke/pixel-weather:panel|ovestokke/pixel-weather-test:panel|' pixel-weather/bar.luau > "$plugin/bar.luau"
cp pixel-weather/panel.luau "$plugin/"
cp pixel-weather/translations/en.json "$plugin/translations/"
install -m 755 "$engine" "$plugin/bin/pixel-weather.new"
mv "$plugin/bin/pixel-weather.new" "$plugin/bin/pixel-weather"
{ echo '[[plugin]]'; sed '/^\[\[widget\]\]/,$d' "$plugin/plugin.toml"; echo 'deprecated = false'; } > "$root/catalog.toml"
noctalia plugins lint "$plugin" >&2
printf '%s\n' "$root"
