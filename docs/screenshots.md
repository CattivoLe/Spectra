# Screenshots

The pictures in `docs/images/` are from the iPhone app; the Android app has the same screens.
Real scans would show other people's network names, MAC addresses and devices, so the
screenshots never use them: everything on them is made up.

## The README

`screen-*.png` are the [App Store pictures](#the-app-store-pictures) at 540×1174, and the
banner is drawn from [`banner.html`](banner.html), which takes three of them and the app icon.
After new App Store pictures (macOS, with Chrome):

```sh
ios/Tools/readme_images.sh
```

The App Store edition has no trap, so `screen-trap.png` is taken by hand from the `Spectra`
scheme in the simulator, in the dark appearance:

```sh
xcrun simctl ui booted appearance dark
xcrun simctl status_bar booted override --time "9:41" --batteryState charged --batteryLevel 100 --wifiBars 3 --cellularBars 4 --dataNetwork wifi
xcrun simctl spawn booted defaults write cattivole.Spectra sensorAdded -bool true
xcrun simctl launch booted cattivole.Spectra -trapDemo -AppleLanguages "(en)" -AppleLocale en_US
```

Open the sensor capsule on the Wi‑Fi tab → **Hallway**, scroll to the guests, then:

```sh
xcrun simctl io booted screenshot trap.png
ios/Tools/readme_images.sh trap.png
```

## The Android app

Its demo mode ([`DemoMode.kt`](../android/app/src/main/kotlin/cattivole/spectra/DemoMode.kt))
works only in a debuggable build. It turns on the built-in demo sensor
(made-up Wi‑Fi networks, clients, probes and deauth frames), lists made-up LAN
hosts and feeds made-up Bluetooth advertisements. The phone's own Wi‑Fi scan,
the LAN sweep and the Bluetooth radio stay off. The names are invented; MAC
addresses are a real vendor prefix, so the maker shows, plus an obvious
pattern; IP addresses are in `192.168.1.0/24`.

```sh
cd android
./gradlew -Pabi=arm64-v8a :app:assembleDebug
adb install -r -g app/build/outputs/apk/debug/app-debug.apk
adb shell cmd uimode night yes
adb shell cmd locale set-app-locales cattivole.spectra --locales en-US
adb shell am start -n cattivole.spectra/.MainActivity --ez demo true
adb exec-out screencap -p > shot.png
```

Do not pull a list down to refresh it: in demo mode the scan never ends, so the refresh
indicator stays on screen.

## The App Store pictures

The App Store edition has its own set, taken in the iOS simulator with made-up
data ([`ScreenshotDemo.swift`](../ios/Spectra/Model/ScreenshotDemo.swift), debug
builds in the simulator only).

```sh
cd ios
Tools/screenshots.sh            # or 6.3, 6.9: one display size
python3 Tools/creative_assets.py  # header and search pictures, from the 6.9" set
python3 Tools/iap_image.py        # the picture of the Spectra Pro purchase
```

They land in `ios/fastlane/screenshots`, `creative` and `iap`; the texts of the
store page are next to them in `metadata`. The store shows the pictures in the order
of their names and takes ten: Hotel or rental first, then the checkup, then the tabs.
The hotel, its network and its camera are made up in `StayChecks.pretend()`.
