#!/bin/zsh
# App Store screenshots of the Store edition, Russian and English, dark mode. Built once; the two sizes are shot at the
# same time.
#   6.3 — iPhone 17 Pro, 1206x2622: the required "iPhone with Dynamic Island
#         (medium display)" slot in App Store Connect.
#   6.9 — iPhone 17 Pro Max, 1320x2868: the optional large-display slot.
# Usage: Tools/screenshots.sh [6.3|6.9|all]   (default: all)
# Output: fastlane/screenshots/{ru,en-US}/<size>-<n>-<name>.png, and the review
# screenshot of the Pro purchase in fastlane/iap/{ru,en-US}/review-<size>.png.
# What the app shows is made up (ScreenshotDemo); the map and the price of Pro come from Apple.
# The App Store takes ten pictures a size, in the order of the file names: Hotel or rental comes first.
set -e
cd "$(dirname "$0")/.."
xcodegen generate >/dev/null
OUT="$PWD/fastlane/screenshots"
IAP="$PWD/fastlane/iap"
mkdir -p "$OUT"
xcodebuild build-for-testing -quiet -project Spectra.xcodeproj -scheme SpectraScreenshots \
  -destination "generic/platform=iOS Simulator" -derivedDataPath build/screenshots ARCHS="$(uname -m)"

shoot() {
  local SIZE=$1 TYPE=$2
  local NAME="Spectra Shots $SIZE"
  local UDID=$(xcrun simctl list devices | grep "$NAME (" | grep -oE '[0-9A-F-]{36}' | head -1)
  if [[ -z "$UDID" ]]; then
    UDID=$(xcrun simctl create "$NAME" "com.apple.CoreSimulator.SimDeviceType.$TYPE")
  fi
  xcrun simctl boot "$UDID" 2>/dev/null || true
  xcrun simctl bootstatus "$UDID" >/dev/null
  xcrun simctl ui "$UDID" appearance dark
  xcrun simctl status_bar "$UDID" override --time "9:41" --batteryState charged --batteryLevel 100 \
    --wifiBars 3 --cellularBars 4 --dataNetwork wifi
  for LANG in ru en; do
    # Start each language from a clean app: no history, no known devices.
    xcrun simctl uninstall "$UDID" cattivole.probelab 2>/dev/null || true
    echo "== $SIZE $LANG"
    TEST_RUNNER_SHOT_DIR="$OUT" TEST_RUNNER_SHOT_LANG="$LANG" TEST_RUNNER_SHOT_PREFIX="$SIZE-" \
      xcodebuild test-without-building -project Spectra.xcodeproj -scheme SpectraScreenshots -destination "id=$UDID" \
      -derivedDataPath build/screenshots \
      | grep -E "error:|Test Suite .* (passed|failed)|TEST (SUCCEEDED|FAILED)" || true
    # The Pro sheet goes to the purchase, not to the app's page.
    local DIR=$([[ $LANG == ru ]] && echo ru || echo en-US)
    mkdir -p "$IAP/$DIR"
    mv "$OUT/$DIR/$SIZE-pro.png" "$IAP/$DIR/review-$SIZE.png"
  done
  xcrun simctl shutdown "$UDID" 2>/dev/null || true
}

case ${1:-all} in
  6.3) shoot 6.3 iPhone-17-Pro ;;
  6.9) shoot 6.9 iPhone-17-Pro-Max ;;
  all) shoot 6.3 iPhone-17-Pro & shoot 6.9 iPhone-17-Pro-Max & wait ;;
  *) echo "usage: $0 [6.3|6.9|all]"; exit 1 ;;
esac
ls -1 "$OUT"/*/
