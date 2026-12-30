<p align="center">
  <img src="docs/images/banner.png" alt="Spectra: see what is around you and what it says about your security">
</p>

<p align="center">
  An audit of your own wireless surroundings: Wi‑Fi, the local network,<br>
  Bluetooth and the internet connection. Android and iPhone, with an optional ESP32 sensor.
</p>

<p align="center">
  <a href="https://apps.apple.com/app/id6832088075"><b>App Store</b></a> ·
  <a href="https://veilixlab.com/en/spectra/"><b>Website</b></a> ·
  <a href="https://veilixlab.com/flash/"><b>Flash a sensor</b></a>
</p>

<p align="center">
  <a href="../../releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/CattivoLe/Spectra?label=APK&color=4c1"></a>
  <a href="../../actions/workflows/ci.yml"><img alt="CI" src="https://img.shields.io/github/actions/workflow/status/CattivoLe/Spectra/ci.yml?branch=main&label=tests"></a>
  <img alt="Android 8.0+" src="https://img.shields.io/badge/Android-8.0%2B-3ddc84">
  <a href="LICENSE"><img alt="Source-available" src="https://img.shields.io/badge/license-source--available-blue"></a>
</p>

<p align="center">
  <img src="docs/images/screen-checkup.png" width="200" alt="The checkup: what to fix first on the network and the phone">
  &nbsp;
  <img src="docs/images/screen-hotel.png" width="200" alt="Hotel or rental: something on the network looks like a camera">
  &nbsp;
  <img src="docs/images/screen-lan.png" width="200" alt="Devices on the local network around the router, red lines to those that need attention">
  &nbsp;
  <img src="docs/images/screen-lan-device.png" width="200" alt="A router with ports open to the internet">
</p>

<p align="center">
  <img src="docs/images/screen-wifi.png" width="200" alt="Wi-Fi networks as humps over their channels">
  &nbsp;
  <img src="docs/images/screen-bluetooth.png" width="200" alt="Bluetooth devices around the phone and a tracker">
  &nbsp;
  <img src="docs/images/screen-internet.png" width="200" alt="The way out to the internet, speed and a link checker">
  &nbsp;
  <img src="docs/images/screen-trap.png" width="200" alt="A sensor set as a trap and the guests that tried to get in">
</p>

<p align="center"><sub>The iPhone app; Android has the same screens. All data is made up (<a href="docs/screenshots.md">how they are made</a>).</sub></p>

Spectra shows what is around you and what it says about your security, in
plain words. Nothing is sent to a server: scans, history and the on-device
assistant (llama.cpp) all stay on the phone. Three things go out, and only when
you ask: with web search turned on, the assistant sends a short query (a
device's maker and model, never an address or a name) to the search service you
pick; the **Look up in the NVD database** button on a device's screen sends
the device's model and the programs it names to the public vulnerability
database; and a sensor left as a trap can post its guests to an ntfy server, once
you turn that on. The checks of the connection contact a few public services, such as
Cloudflare; the screen names them.

## What it does

- **Checkup.** One button on the first tab goes through the network, the
  connection, Bluetooth and the phone itself, and says what to fix first and how. It
  names what it could not check and why, compares the result with the last checkup of
  the same network and, once something is put right, counts how many problems there were
  and how many are left. The first time on a network it asks whether the network is yours:
  on someone else's it does not look for devices. It needs neither the assistant's model nor
  a sensor. Past checkups are kept, any of them can be shared as a PDF report without names
  or addresses unless you turn them on, and a reminder can call you for the next one once a
  week, a month or three months.
- **Hotel or rental.** The checkup's second mode, for a place you stay at: looks for
  devices that answer or call themselves like a camera, for tags nearby and, with a sensor,
  for devices that keep sending over Wi-Fi, and gives a list to look around the room with.
  It looks at the network only after you agree, asks no passwords and opens no video. It
  cannot find a camera that is off, records to a card or is on another network, and
  says so in every result.
- **Wi‑Fi.** Networks with channel, security, Wi‑Fi generation, signal over
  time and the clients on them, and whether the network protects its
  management frames (802.11w) against forged "disconnect" frames. With the
  sensor: deauthentication attacks, hidden networks, a device that keeps sending like a camera or a microphone
  (named by its maker and address), and phones probing for networks they joined
  before. On Android the phone joins a network through the system's own "save
  network" sheet. **Saved networks** keeps the passwords that worked (they go
  to the sensor too).
- **LAN.** The network drawn around its router, with a red line to each device
  that needs attention. Every device with its maker, open ports and what they
  mean: Telnet, open shares, camera streams, unencrypted web pages, UPnP port
  forwarding on the router. Smart-home appliances that open no TCP port at all,
  such as Xiaomi Mi Home devices, are found by their own UDP hello. A device
  new to the network gets a notification; on Android the network can also be
  watched in the background, scanned about once an hour. The web pages of your own devices can
  be kept in a list that opens them with a tap. A device's known
  vulnerabilities can be looked up in the NVD by its model and by the versions
  of the programs it names, with the ones used in real attacks marked. A
  sleeping computer can be woken with a Wake-on-LAN packet; an iPhone may send it only
  to the computer's last address, so there it hardly works for one switched off. A
  sensor on the same Wi-Fi fills in the MAC addresses the phone may not see and
  sends the packet to the whole network. A Samsung TV on standby ignores that packet and is
  turned on by its power key instead, once its owner has allowed that on the TV's screen.
- **Internet.** The way out as a picture that shows where it is cut. A
  connection check, a link checker for phishing and look-alike names, a speed
  test and traceroute on a map. The connection check also asks who answers the
  name lookups and compares the answers for a few well-known sites with an
  independent resolver, to catch substituted ones. Wi‑Fi, the mobile network
  and a VPN are measured apart; when a VPN lets no app around it, the Android
  app says so instead of passing the VPN off as Wi‑Fi. On Android and in the
  full iPhone edition, **Value decoder** opens a pasted JWT, Base64 or
  URL-encoded value on the phone.
- **Traffic.** A recording of the phone's own traffic, like Charles on the
  phone: HTTP/1.1, HTTP/2 and WebSocket, bodies of any type with JSON coloured
  and searchable, timing and sizes. Requests as a list or grouped by endpoint,
  filters by method, errors and protocol, repeat and edit, Map Local,
  throttling, HAR and cURL export, and a list of hosts to decrypt. JWT and
  Base64 values open in place, down to what is inside them. HTTPS is
  read only after you install the app's own certificate; pinned apps pass
  through unread. ([More](#recording-traffic))
- **Bluetooth.** Nearby devices drawn around the phone, the louder the nearer,
  with their names, makers and signal, and trackers (Find My, Tile, SmartTag,
  Chipolo, Pebblebee) that may be following you.
- **Trap.** A sensor left on your network can pretend to be a storage, a camera or a Linux
  server and tell the phone over Bluetooth who tries to get in, and whether they know a
  password of yours. ✨ on a guest's page sums up what it did and what to do about it,
  ✨ on the trap's page sums up all guests and what ties them together.
  Away from home it can tell you through [ntfy](https://ntfy.sh) or your own ntfy server,
  if you turn that on.
  The guests can be saved to a file for Plexis Graph, without the passwords they tried.
  It does not scan meanwhile: a board has one radio, so to have both, use two.
  Not in the App Store edition.
- **Assistant.** A language model on the phone that explains a scan
  (Android 12+, downloaded once). ✨ on a screen opens a summary card: the
  findings at once, the model's plain words under them, and buttons for the
  next check. **More detail** and **Deep analysis** can also search the web for
  the device's model and known problems and show its photo, with the sources
  listed. In recorded traffic ✨ works on the whole recording, an endpoint, a
  request and a connection. Summaries are filed in folders.
- **History.** Finished scans are kept per network and day; the clock on each
  tab opens that tab's own history, and a session opens onto its records. A
  saved network, host or Bluetooth device opens the same card as a live one,
  and "first seen" is the earliest date in all of History.

iOS does not let apps list nearby networks, so on iPhone the Wi-Fi list comes
from the sensor: an M5Stack Cardputer, a bare ESP32-S3, an ESP32-C5 or an
ESP32-WROOM-32 scans and sends every access point it hears to the app over
Bluetooth LE. Android can also scan with the phone's own radio.

```
android/    Android app (Kotlin, Jetpack Compose) and the llama.cpp engine module
ios/        iPhone app in two editions and its extensions (XcodeGen project)
firmware/   PlatformIO project for the sensor (Cardputer, ESP32-S3, ESP32-C5, WROOM-32)
docs/       BLE protocol between the apps and the sensor
data/       Catalogs shared by both apps (MAC vendors, Bluetooth IDs, RDAP) and their build scripts
```

> **Use it on networks and devices you own or are allowed to test.** Spectra
> is a defensive tool. It listens; it does not attack. Some features (raw
> 802.11 frame capture to `.pcap`, decrypting your own phone's TLS traffic,
> port scans of the local network) can reveal other people's data if pointed
> at a network that is not yours. Capturing or inspecting traffic you are not
> authorised to see is illegal in many countries. See [SECURITY.md](SECURITY.md).

## Download

**iPhone:** [Spectra in the App Store](https://apps.apple.com/app/id6832088075), iOS 18 or
later, free with one optional purchase. It leaves out some of what is described here, see
[the two editions](#ios-app); the full one is built from source.

Get the APK (arm64 phones) and the sensor firmware for all four boards from
[**Releases**](../../releases/latest), with checksums and build attestations.
How they are built and how to check them: [docs/releasing.md](docs/releasing.md).

The APK is signed with a certificate whose SHA-256 fingerprint is

```
D3:AD:5E:D1:B3:95:EB:0E:1C:0F:0A:47:DB:29:B6:A0:ED:29:95:69:EC:C9:AC:85:C8:63:B1:C0:C4:4F:F0:7E
```

(`apksigner verify --print-certs` prints it as `d3ad5ed1b395eb0e1c0f0a47db29b6a0ed299569ecc9ac85c863b1c0c44ff07e`.)
An APK with any other signature was not built by this project.

## Quick start

| Part | Needs | Build |
|------|-------|-------|
| Android | Android Studio, JDK 17+, Android SDK 36, NDK 29 | `android/scripts/fetch-llama.sh`, then `cd android && ./gradlew :app:assembleDebug` |
| iOS | Xcode 27, [XcodeGen](https://github.com/yonaskolb/XcodeGen), iOS 18 device or simulator | `ios/Tools/build-llama.sh` once (~15 min), copy `ios/Config/Signing.local.xcconfig.example` to `Signing.local.xcconfig`, `cd ios && xcodegen generate`, open `Spectra.xcodeproj` |
| Sensor | [PlatformIO](https://platformio.org) | `cd firmware && pio run -t upload` |

`android/local.properties` (with `sdk.dir=...`) and
`ios/Config/Signing.local.xcconfig` are per-machine and git-ignored. The
assistant's language models are downloaded by the app on first use; they are
not part of this repository.

Tests: `./gradlew :app:testDebugUnitTest` in `android/`, the `Spectra` scheme
in Xcode, and `pio test -e native` in `firmware/`.

To build the app for your own phone, use your own identifiers: `SPECTRA_BUNDLE_ID` in
`Signing.local.xcconfig`, plus the app group (`group.cattivole.Spectra` in
the `.entitlements` files of the app and the tunnel, in `TrafficSniffer.swift`,
`PacketTunnelProvider.swift` and `Editions/Full/Edition.swift`, and as
`SPECTRA_APP_GROUP` in `ios/project.yml`) and the tunnel's bundle id in the Xcode project.
The packet tunnel needs the paid Network Extensions capability; everything
else runs with a free developer account.

## Firmware

```sh
cd firmware
pio run -t upload
```

Headless boards have no screen and no keyboard. The phone starts scans over
Bluetooth. Flash them with their own environment (4 MB flash, two app slots;
8 MB on the bare S3):

```sh
pio run -e esp32-c5-n4 -t upload          # ESP32-C5 N4, 2.4 and 5 GHz
pio run -e esp32-wroom32-ch340 -t upload  # ESP32-WROOM-32, CH340 USB serial
pio run -e esp32-s3-n8 -t upload          # a bare ESP32-S3 board with 8 MB of flash
```

The bare ESP32-S3 build is for any S3 board plugged in by the chip's own USB
port. It has the Cardputer's chip, so the apps tell it apart by its name,
`ESP32-S3`.

The C5 dev board uses its USB-Serial/JTAG port. The WROOM-32 board uses the
CH340 UART; if the upload never starts, set `upload_speed = 115200` for that
environment. These builds report no battery and no LoRa cap. Rebuild the
Android app after `pio run` and **Flash over USB** on the Sensor screen writes
the image that matches the chip. A Cardputer and a bare ESP32-S3 have the same
one, so the app asks which of them is plugged in. A blank
chip is already in the ROM bootloader. Later images can also arrive over
Bluetooth.

Or install through Launcher: copy `firmware/.pio/build/m5stack-cardputer-adv/firmware.bin`
(after `pio run`, also saved as `firmware/Spectra.bin`) to the SD card and
choose **SD** → file → **Install**. Use the app image, not a merged one with
bootloader and partitions, or it overwrites Launcher.

The Cardputer advertises as `M5Cardputer` (older firmware as `Spectra-XXXX`).
Its screen shows the link state and the strongest networks. Fn and the horizontal arrows move between Wi-Fi,
LAN, BLE, LoRa and Join; the vertical arrows scroll the list. **Enter** scans.
It works on its own: scans are saved to flash with the side button and uploaded
the next time a phone connects. **Join** picks a network and shows the password
in the clear; nothing connects until Enter confirms it. The credentials are
remembered so the password comes back next time. A LAN scan walks the link
only while it is already up.

Firmware 0.6.0 and newer can also be installed from the Sensor screen: **Update
firmware**, then pick `firmware.bin` from `pio run` — the same app image
Launcher takes, not a merged one. The phone sends it over Bluetooth; the
sensor checks the image and reboots into it. An image the app offers by itself
is chosen by the chip and the fixed name the sensor reports: the Cardputer and a
bare ESP32-S3 share a chip but not a firmware, so a sensor that does not tell
which one it is gets no offer. A blank chip, or older
firmware, has to be flashed once before that works. On Android, **Flash over
USB** on the Sensor screen writes the bootloader, partition table and app from
the phone: a blank ESP32-S3 is already in the ROM bootloader, and a chip that
is running something else needs G0 held while reset is tapped. A computer
(`pio run -t upload`) or the SD-card launcher still work. The partition
table (`default_8MB.csv`) has two app slots, which is what makes the later
Bluetooth swap possible.

The ESP32-S3 hears 2.4 GHz only. An ESP32-C5 also hears 5 GHz. A WROOM-32
hears 2.4 GHz only.

A Cap LoRa-1262 on the Cardputer-Adv EXT header adds two more radios. Its
GNSS fix is kept with any scan the side button stores, so a walk without
the phone still has a position when the capture is uploaded. **LoRa** on
the device, or **Scan LoRa** in the app, listens across the EU868 and RU864
channels and lists the transmitters it hears. The cap is optional; without it the
LoRa list says `No LoRa cap` and the app hides the section. A crosshair in the
header means the cap's GNSS is present (green when it has a fix), and an
antenna means the LoRa radio answered.

## iOS app

Copy `ios/Config/Signing.local.xcconfig.example` to
`ios/Config/Signing.local.xcconfig`, set your team, run `xcodegen generate` in
`ios/`, open `Spectra.xcodeproj` and run the `Spectra` scheme. Requires iOS 18.
The project file is not in git: its source is `ios/project.yml`, so run
`xcodegen generate` again after adding or removing files.

The app is split into a shared part and editions. `ios/Spectra` is shared and
never asks which edition it is in; it uses the types `Edition`,
`SavedNetworkList` and `RecordedTraffic`, and each folder of `ios/Editions` has
its own. `Editions/Full` is the app described here: the traffic recorder, saved
networks and joining them, places on the map, the hashcat export and the Cap
LoRa-1262.

`Editions/Store` is the App Store edition,
[published](https://apps.apple.com/app/id6832088075) as an update of Probe Lab:
its bundle identifier, purchase and file names stay as they were (`Edition.storage`),
so history, labels, summaries and Pro carry over. So does its icon. It has none of the parts above, and
its Wi‑Fi tab appears with the first sensor (`Edition.showsWiFiWithoutSensor`): until
then the way in is **Wi‑Fi sensor…** in the menu of the LAN tab. It carries no firmware
images, and **Check for new firmware** asks veilixlab.com for the newest one;
instead it has Spectra Pro (one purchase: the assistant, the map, export, all of the
history and more; copies bought while the app was paid have it already) and an About
screen. The `SpectraStore` scheme runs it, with a local StoreKit configuration. Both
editions have a Share extension that checks a link from Safari, Mail or Messages on
the phone, and a widget with the devices that are new on the network within a day. The
widget shows the last scan and when it was made; it does not scan by itself.

On a wide screen (an unfolded iPhone Duo, or an iPad in the Full edition) every tab shows its
list on the left and the open page on the right (`ListAndPage`); folded, the page stays open.

The shared code must build with both, so run both schemes' tests after changing it:

| Folder | Runs in |
|--------|---------|
| `SpectraTests` | both editions |
| `FullTests` | `Spectra`: the recorder, saved networks, the hashcat export |
| `StoreTests` | `SpectraStore`: Pro, names of stored data, and the data of Probe Lab 1.2 in `Fixtures/v1.2`, which every later version has to read |

One string catalog serves both; a build step of the Store app
(`Tools/strip_strings.py`) leaves out the texts that only Full uses.
`Tools/check_store_binary.py <app>` searches a built Store app for anything of the
Full edition and fails if it finds some; CI runs it on a release build.

The checkup lives in `Model/Checkup*.swift`. `CheckupRules` holds the table of rules as pure
functions, and its codes, weights and order have to stay the same as in the Android app;
`CheckupRunner` runs the checks with their time limits, and gets them as closures so
that the tests can put in their own. Its results are in `spectra-checkups.json`,
apart from History. `CheckupReminder` counts the dates of the reminders from the last
checkup, and the phone itself makes the notifications: on the iPhone three are scheduled
ahead, on Android a deferred job makes each. No server takes part.

The check of a hotel room is in `Model/Stay*.swift` and `UI/StayView.swift`, on Android in
`core/Stay*.kt`, `platform/Stay*.kt` and `ui/StayScreens.kt`. `StayRules` is its
table of rules, the same on both like that of the checkup; `StayScan` has the whole list
of what is sent into someone else's network, apart from the scan of the LAN tab, and
`StayRunner` starts it only after the consent. A stream the sensor hears is judged by one
constant, `StayRules.streamWeight`: it stays "good to know" until it has been tried on real
cameras. The last check is in `spectra-stays.json`.

The iPhone app has the Android app's version and the same tabs: Checkup (with the
assistant and its folders of summaries), Wi‑Fi, LAN, Internet and Bluetooth. What iOS does
not allow is left out: the phone's own Wi-Fi scan, flashing the sensor over
USB, and a broadcast miIO hello (the iPhone asks each address in turn). The
assistant and the whole app can be locked with Face ID. If the matching
`firmware/.pio/build/` directory is present, the Full build embeds each board's
`firmware.bin` for updating the sensor over Bluetooth; a git worktree takes
them from the main checkout. A build of another version than
`firmware/src/main.cpp` stops the app's build for a device; for the simulator it
is left out with a warning. For a board without an image inside, the app asks
veilixlab.com, and only when you tap the button (`SensorFirmware`): the file is the
one the web flasher writes, and its size, checksum and chip are checked before
anything goes to the sensor.

iOS does not report local network access directly, so a LAN scan first
publishes and browses for a throwaway Bonjour service, `_spectra._tcp`, and
waits for the answer to the system prompt: until it is answered every packet
to the subnet is dropped. If access was turned off, the LAN tab links to
Settings. Addresses that stayed quiet in the first TCP pass are asked once
more, because a cold ARP cache does not finish within the 1.5 s timeout.

On the Sensor screen (the sensor capsule on the Wi‑Fi tab), **Find sensor**
lists the sensors in range; the app reconnects to the last one by itself. Bluetooth is
not touched for a sensor before that button is pressed for the first time, and
**Remove sensor** goes back to that state once no sensor is left; saved scans stay in History.
The first phone that pairs with a sensor owns it (firmware 1.15.0), and **Add a phone** on its page
lets another one in; the BOOT button held for 5 seconds and let go erases the sensor
([docs/protocol.md](docs/protocol.md), "Whose the sensor is"), and **Pair anew** takes such a
sensor back. **Add another sensor** puts more of them on the list: `SensorLink` talks to the one that
scans, `TrapGuard` (Editions/Full/Trap) to every one set as a trap, and the role each
sensor reports decides which of the two has it. `-trapDemo` as a launch argument fills
the trap's screens in the simulator. In the
simulator, which has no Bluetooth, **Find sensor** connects a demo sensor that feeds
made-up networks through the same protocol, so the app can be worked on without the
hardware.

The Bluetooth tab listens from the iPhone itself, with CoreBluetooth. It
lists nearby Bluetooth Low Energy devices — name, signal, company, services
and the Apple messages they broadcast (AirPods, Find My, HomeKit). iOS does
not reveal the hardware address, and it does not hear classic Bluetooth.

## Android app

```sh
cd android
./gradlew :app:assembleDebug
```

Open `android/` in Android Studio. Requires Android 8 or newer. The package
id is `cattivole.spectra`.

The whole app can be locked behind the fingerprint, the face or the phone's
screen lock: **App lock…** in the menu of the Sensor screen and of the
Checkup tab.

If the matching `firmware/.pio/build/` directory is present, the Android build
packs `bootloader.bin`, `partitions.bin`, `boot_app0.bin` and `firmware.bin`
for the Cardputer, the bare ESP32-S3, the ESP32-C5 and the WROOM-32. **Flash
over USB** on the Sensor screen asks the chip which it is and writes that image;
where two boards share the chip it asks you. The bootloader
sits at `0` on the S3, `0x2000` on the C5 and `0x1000` on the WROOM-32. The
same zip can be picked by hand: `flash.json` names the chip and lists each
file with its offset. A build of another version than `firmware/src/main.cpp`
is not packed, and the APK is not made until it is rebuilt or deleted.

The phone radio is a second source of networks, which iOS does not allow.
It hears 5 GHz and 6 GHz (the Cardputer is 2.4 GHz only) and it is throttled
by the system to a few scans per two minutes. A BSSID the sensor still sees
keeps the sensor's record: clients, ciphers, the 40 MHz side, probes and
deauth frames are not in a phone scan. On Android 13 and newer the app asks
for nearby Wi-Fi and Bluetooth without turning those scans into location;
older releases still need fine location, and location services have to be on
or the scan comes back empty.

The Bluetooth tab shows the hardware address and whether it is public or
random. Classic inquiry is a separate switch: on many controllers it pauses
low-energy scanning until it finishes. The GATT link asks for a larger ATT
MTU itself (iOS does that automatically) and reconnects to the last sensor
by its address.

Saved scans keep the records themselves, so a network, host or Bluetooth
device opens the same card from History. The interface follows the system
language (English or Russian); strings live in
`android/app/src/main/resources/spectra/strings-ru.tsv`, keyed by the English text.

The LAN tab reads `/proc/net/arp`. Android 10 and newer keep that table from
apps, so there a neighbour's hardware address is known only when the device
gives it away itself. The tab walks the joined Wi-Fi or Ethernet subnet. A prefix
wider than /20 is limited to the local /24. There is no raw ICMP, so a host
counts as present when a TCP connect opens or is refused, ARP already has it,
or it answers the miIO hello on UDP 54321 (Xiaomi Mi Home appliances). Their
model is read from an `_miio._udp` mDNS name when the device announces one.

### Assistant and the web

Web search is off by default (Checkup → ⋮ → Internet). It works with
SearXNG (your own server, no key) or a service with your own API key:
Brave Search, Tavily, Exa, Firecrawl, You.com or Serper (Google). Keys are
kept encrypted on the phone. Tavily, Exa, Firecrawl and You.com read the
pages themselves, so the sites see the service rather than the phone; Brave,
Serper and SearXNG return links that the phone then reads. Each query can be
shown for approval before it goes out. **Searches** lists every query sent and,
for a day, what it found: a similar query is answered from there. On a summary
card only the device's maker and model (or a link's domain) is searched: never
an IP or MAC address, a network name or a name someone gave their device.
Nothing from recorded traffic is searched for.

The vulnerability lookup is separate from web search and needs no key. A
device's screen, and the step on its ✨ summary, ask the NVD
(`services.nvd.nist.gov`) two kinds of question: the words of the model
(«DCS-932L», «TP-LINK AX21») and a program with its version from a banner
(«lighttpd 1.4.35»). The screen shows the exact words before anything is sent.
Entries found by a model's name may already be fixed in the firmware the device
runs, which a scan cannot see; a program is matched by its version. Entries on
CISA's list of vulnerabilities used in real attacks are marked. The answers are
kept on the phone.

The App Store edition was called Probe Lab until version 1.2 and keeps that app's icon.
The design is the same: here and on Android it has an amber beam and red pixels, in the
App Store edition it is all cyan. Each edition has its own in `ios/Editions`.

## Recording traffic

Internet → **Traffic** sends the phone's own traffic through a local VPN
(a packet tunnel on iOS, `VpnService` on Android); the recording stays on it.
Without a certificate it lists the connections: site, protocol, size. To read
HTTPS, turn on **Decrypt TLS**, export the certificate the app made for this
phone and trust it:

- **iPhone:** install the profile in Settings, then turn it on in General →
  About → Certificate Trust Settings.
- **Android:** install it as a CA certificate in the security settings. Only
  apps that trust user certificates can be read: Chrome does, most apps do not.

An app that pins its certificate refuses it: such a connection goes through
unread and is marked. **Hosts to decrypt** narrows decryption to some hosts or
leaves some out. The real server's certificate is checked while a connection is
decrypted, as the app itself would have done. One that does not pass is stopped
before any request is sent; on iPhone it is marked, and the next connections to that
server go through unread, so the app decides for itself.

**Requests** can be grouped by endpoint: method, server and path, with numbers,
UUIDs and long tokens in the path shown as `{id}`. A body opens full screen,
with a search over all of it. The ✨ summaries look for passwords, tokens and
keys, unencrypted HTTP, errors, slow answers, needless repeats and weak
cookies. They name the kind and place of a secret, never its value. An ordinary
word in a path, such as a user name, is not recognised as private and is shown.

A **JWT** or **Base64** label under a header, a cookie or a parameter opens what is
inside: a token's header and payload with its dates and whether it has expired, text,
JSON, a picture, unpacked gzip or deflate, or the bytes. A value inside a value opens
further, with the steps shown on top. A body only says how many encoded values it has,
until you tap. The rules are strict, so a value that merely looks like Base64 has no
label; paste it into **Value decoder** to try anyway. A token's signature is
never checked, and what you open is neither saved nor given to the ✨ summaries.

## Protocol

See [docs/protocol.md](docs/protocol.md). The app's `SensorProtocol` and the
firmware's `main.cpp` both implement it; the tests in `ios/SpectraTests`
check the app against byte layouts written out from the document.

## Security, contributing, licenses

- Reporting a vulnerability, and what Spectra is not for: [SECURITY.md](SECURITY.md).
- Bug reports and ideas: [CONTRIBUTING.md](CONTRIBUTING.md).
- Third-party code, data and the downloadable models:
  [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md).
- License: [Spectra License](LICENSE). You can read the code, check it and build the
  apps for yourself. Copying it into other products, publishing changed versions and
  selling it need written permission; this is not an open-source license. The sensor
  firmware in `firmware/` is under [MIT](firmware/LICENSE).
