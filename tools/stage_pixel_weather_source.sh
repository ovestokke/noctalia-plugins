#!/bin/sh
# Copy just the production plugin into a new Noctalia path source.
set -eu
if [ "$#" -ne 1 ] || [ -z "$1" ]; then
  echo "Usage: $0 DEST" >&2
  exit 2
fi
repo=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
src=$repo/pixel-weather
dest=$1
# Only create the parent recursively. mkdir must fail even for an empty DEST.
mkdir -p -- "$(dirname -- "$dest")"
mkdir -- "$dest"
plugin=$dest/pixel-weather
mkdir -p -- "$plugin/translations"
for file in plugin.toml bar.luau panel.luau README.md thumbnail.webp translations/en.json; do
  cp -- "$src/$file" "$plugin/$file"
done
if [ -d "$src/bin" ]; then
  cp -R -- "$src/bin" "$plugin/bin"
fi
if [ -d "$src/previews" ]; then
  cp -R -- "$src/previews" "$plugin/previews"
fi
awk '
  /^\[\[plugin\]\]/ { if (found) exit; entry = "" }
  { entry = entry $0 ORS }
  $0 == "id = \"ovestokke/pixel-weather\"" { found = 1 }
  END { if (!found) exit 1; printf "%s", entry }
' "$repo/catalog.toml" > "$dest/catalog.toml"
if command -v noctalia >/dev/null 2>&1; then
  noctalia plugins lint "$plugin"
fi
printf 'Pixel Weather source ready: %s\n' "$dest"
