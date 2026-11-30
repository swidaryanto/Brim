#!/bin/zsh
set -euo pipefail

project_dir="$(cd "$(dirname "$0")/.." && pwd)"
xcassets="$project_dir/support/Assets.xcassets"
out_dir="$project_dir/support"

if ! xcrun --find actool >/dev/null 2>&1; then
  print -u2 'actool not found. Install Xcode (or run on a macOS runner with Xcode) to compile Assets.car.'
  exit 1
fi

tmp_plist="$(mktemp -t brim-assetcatalog).plist"
trap 'rm -f "$tmp_plist"' EXIT

xcrun actool "$xcassets" \
  --compile "$out_dir" \
  --platform macosx \
  --minimum-deployment-target 14.0 \
  --app-icon AppIcon \
  --output-partial-info-plist "$tmp_plist"

print "Compiled $out_dir/Assets.car and $out_dir/AppIcon.icns"
