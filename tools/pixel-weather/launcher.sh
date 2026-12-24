#!/bin/sh
# Only the universal, standalone catalog uses this launcher.
set -eu
case "$(uname -m)" in
  x86_64) arch=x86_64 ;;
  aarch64|arm64) arch=aarch64 ;;
  *) echo 'Pixel Weather needs Linux x86_64 or aarch64.' >&2; exit 1 ;;
esac
exec "${0%/*}/pixel-weather-linux-$arch" "$@"
