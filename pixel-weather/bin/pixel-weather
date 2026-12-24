#!/bin/sh
# Select the bundled static Linux engine for this CPU architecture.
set -eu
case "$(uname -s):$(uname -m)" in
  Linux:x86_64) arch=x86_64 ;;
  Linux:aarch64|Linux:arm64) arch=aarch64 ;;
  *) echo 'Pixel Weather supports Linux x86_64 and aarch64 only.' >&2; exit 1 ;;
esac
bin_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
engine="$bin_dir/pixel-weather-linux-$arch"
if [ ! -x "$engine" ]; then
  echo 'The bundled Pixel Weather engine is missing or not executable; update or reinstall the plugin.' >&2
  exit 1
fi
exec "$engine" "$@"
