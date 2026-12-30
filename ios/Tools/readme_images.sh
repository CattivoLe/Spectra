#!/bin/zsh
# The pictures of the README (docs/images/screen-*.png) from the App Store set, and the banner above them.
# The trap is not in the App Store edition: its picture is taken by hand, see docs/screenshots.md, and given here.
# Usage: Tools/readme_images.sh [trap.png]
set -e
cd "$(dirname "$0")/../.."
SET=ios/fastlane/screenshots/en-US
small() { sips --resampleHeightWidth 1174 540 "$1" --out "docs/images/screen-$2.png" >/dev/null }
small $SET/6.3-01-hotel.png hotel
small $SET/6.3-03-checkup.png checkup
small $SET/6.3-04-network.png lan
small $SET/6.3-05-device.png lan-device
small $SET/6.3-07-bluetooth.png bluetooth
small $SET/6.3-08-internet.png internet
small $SET/6.3-10-wifi.png wifi
if [[ -n $1 ]]; then small "$1" trap; fi
"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless=new --allow-file-access-from-files \
  --hide-scrollbars --window-size=2560,1100 --screenshot="$PWD/docs/images/banner.png" "file://$PWD/docs/banner.html" 2>/dev/null
