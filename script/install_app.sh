#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
repo="$(pwd -P)"

launch=true
for arg in "$@"; do
  case "$arg" in
    --no-launch) launch=false ;;
    *) echo "Unknown option: $arg" >&2; exit 2 ;;
  esac
done

key="$(printf '%s' "$repo" | shasum -a 256 | cut -c 1-12)"
base="/Volumes/T5/Codex"
if [[ -d "$base" && -w "$base" ]]; then
  derived="$base/DerivedData/DaySpool-Release-$key"
else
  derived="$HOME/Library/Developer/Xcode/DerivedData/DaySpool-Release-$key"
fi

args=(
  -project DaySpool.xcodeproj
  -scheme DaySpool
  -configuration Release
  -destination 'platform=macOS'
  -derivedDataPath "$derived"
)
if [[ -f Config/LocalDevelopment.xcconfig ]]; then
  args+=(-xcconfig Config/LocalDevelopment.xcconfig)
fi

xcodebuild "${args[@]}" build -quiet

product_dir="$(xcodebuild "${args[@]}" -showBuildSettings | awk '/^[[:space:]]+TARGET_BUILD_DIR = / && !seen++ { sub(/^[^=]*= /, ""); print }')"
built_app="$product_dir/DaySpool.app"
test -x "$built_app/Contents/MacOS/DaySpool"

pkill -TERM -x DaySpool >/dev/null 2>&1 || true
for _ in {1..15}; do
  pgrep -x DaySpool >/dev/null 2>&1 || break
  sleep 0.2
done
pkill -KILL -x DaySpool >/dev/null 2>&1 || true

dest="/Applications/DaySpool.app"
staging="/Applications/.DaySpool.app.staging.$$"
rm -rf "$staging"
ditto "$built_app" "$staging"
rm -rf "$dest"
mv "$staging" "$dest"

codesign --verify --deep --strict "$dest"
echo "Installed $dest"

if [[ "$launch" == true ]]; then
  /usr/bin/open "$dest"
fi
