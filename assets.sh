#!/bin/sh
set -eu
cd "$(dirname "$0")"
mkdir -p Resources build/MagpieQuota.iconset
for path in Logos/*.svg; do
  name=$(basename "$path" .svg)
  if [ "$name" != App ]; then rsvg-convert -w 96 -h 96 "$path" > "Resources/$name.png"; fi
done
for n in 16 32 128 256 512; do
  rsvg-convert -w "$n" -h "$n" Logos/App.svg > "build/MagpieQuota.iconset/icon_${n}x$n.png"
  rsvg-convert -w "$((n*2))" -h "$((n*2))" Logos/App.svg > "build/MagpieQuota.iconset/icon_${n}x$n@2x.png"
done
iconutil -c icns build/MagpieQuota.iconset -o Resources/MagpieQuota.icns
