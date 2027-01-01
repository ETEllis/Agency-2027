#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
# Recreate the checked-in app icon catalog from our original vector.
for os in Mac Mobile; do
  catalog="Artwork/$os.xcassets"
  mkdir -p "$catalog/AppIcon.appiconset"
  echo '{"info":{"author":"xcode","version":1}}' > "$catalog/Contents.json"
done
mac="Artwork/Mac.xcassets/AppIcon.appiconset"
phone="Artwork/Mobile.xcassets/AppIcon.appiconset"
printf '{"images":[' > "$mac/Contents.json"
sep=''
for pts in 16 32 128 256 512; do
  for scale in 1 2; do
    size=$((pts*scale))
    icon="mark-$pts-@$scale.png"
    rsvg-convert -w "$size" -h "$size" Artwork/Mark.svg > "$mac/$icon"
    printf '%s\n  {"filename":"%s","size":"%sx%s","scale":"%sx","idiom":"mac"}' "$sep" "$icon" "$pts" "$pts" "$scale" >> "$mac/Contents.json"
    sep=','
  done
done
printf '\n],"info":{"author":"xcode","version":1}}\n' >> "$mac/Contents.json"
rsvg-convert -w 1024 -h 1024 Artwork/Mark.svg > "$phone/icon.png"
echo '{"images":[{"filename":"icon.png","idiom":"universal","platform":"ios","size":"1024x1024"}],"info":{"author":"xcode","version":1}}' > "$phone/Contents.json"
