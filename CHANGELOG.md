# Changelog

Each `## X.Y.Z` section is the text of the GitHub release for tag `vX.Y.Z`
(see [docs/releasing.md](docs/releasing.md)). The version is the Android app's
`versionName`; the sensor firmware keeps its own version, which the release
notes name.

## Unreleased

- Android: the heading of "Flash over USB" says when the flashing is done, cancelled or did not work,
  instead of "Flashing" all along.
- Android: "No risky services found" on the LAN tab and a few more headings take a second line instead
  of being cut in Russian.

## 2.5.0 (2026-12-30)

A trap can now tell about its guests when you are away from home. This release also mends the pairing
of sensors: **if yours has firmware 1.15.0, update it to 1.16.0**, the apps offer it. A sensor that
lets no phone in and so cannot be updated over Bluetooth is freed by holding BOOT (G0 on a Cardputer)
for 5 to 15 seconds and letting go, which erases what it keeps, or is flashed over USB.

- Sensor: pairing no longer gets stuck. Firmware 1.15.0 took a phone for the owner even when the
  pairing broke off halfway, and then let nobody in until it was erased. The new firmware frees
  itself from that. It also hung up on its own phone when that came back too quickly, for example
  after the sensor was restarted. When a sensor was erased or flashed, the app has a "Pair anew" button.
- Trap (Android, and iPhone except the App Store edition; sensor firmware 1.16.0): notices away from
  home. When no phone of yours is near, the sensor sends a message about a guest through
  [ntfy](https://ntfy.sh), a free open service, or through your own ntfy server. Off until you turn it
  on. Passwords and the names tried stay at home.
- Notices away from home: on Android the app no longer offers to install ntfy when it is already on
  the phone. An iPhone does not let the app see that, so there the row leads to its App Store page.
- Trap (Android, and iPhone except the App Store edition): "Export guests…" saves the guests of a trap
  to a file that Plexis Graph Full can import. It has their addresses, names, the names they tried to
  sign in with and times, and no passwords.
- iPhone Duo and iPad: on a wide screen every tab shows its list on the left and what you open on the
  right, on the two sides of the fold. Folding the phone keeps the open page. The iPhone app from the
  App Store runs on an iPad as before.
- Android: importing a history file leaves out records of kinds the app does not know. Before, such a
  record was counted as a new scan that no tab showed.
- "Which board to buy" is folded into one row.
- App Store edition: after a checkup with good news the app may ask for a rating, at most once in a
  version and once in four months. "About" has a link to rate it at any time.

## 2.4.0 (2026-12-29)

A sensor can now be a trap: left on your own network, it tells who tries to get in. The checkup
learns to look around a hotel room, stands on the first tab and shows what you have put right, and
there can be several sensors. The sensor firmware is 1.15.0, and the apps offer the update; a sensor
on older firmware keeps working, without the trap, and misses cameras on a fast Wi-Fi link.

**Trap** (Android, and iPhone except the App Store edition)

- The sensor pretends to be a storage, a camera or a Linux server and lets nobody in. Over
  Bluetooth it tells the phone who knocked, what they asked for and which names and passwords they
  tried, so that you see if one of them is yours. While the phone is away it remembers the last 48
  guests.
- A password of a network saved in the app is recognized and gets a notice of its own. So does a
  bait: a file with a made-up password that you leave where nobody should look.
- A guest is shown by your own label or by the name it had in earlier scans or has at the router,
  and "Find out its name" asks the device itself. Guests that go through the ports are marked as
  scanners, with the program when it gives itself away: Nmap, masscan and others.
- ✨ on a guest's page sums up what it did, how fast and with which program, and what to do about
  it. With two or more guests the trap's own page has ✨ too: who matters most, who tried the same
  password, came together or came back.
- "Check the trap" knocks at it from the phone and tells whether the notice gets through. A device
  that scans the network by itself can be left out of the alerts.
- What it cannot do: it does not scan while it stands guard, does not notice quick half-open scans
  (`nmap -sS`), and SSH guests leave no password, because the trap hangs up before they send it.

**Whose sensor it is**

- A sensor obeys only your phones now. The first phone that connects to it is asked to pair and
  owns it; before, any phone nearby could command it. A Cardputer shows a six-digit code to type
  in; a board without a screen has none, so pair it at home.
- "Add a phone" on the sensor's page lets another one in for two minutes. The page also forgets the
  other phones, or erases the sensor. When the phone is lost, hold the BOOT button (G0 on a
  Cardputer) for 5 seconds and let go.
- The saved passwords go only to a sensor that has proved to be the one you paired with. One on
  older firmware is no longer given them: update it.

**Several sensors**

- The Sensor screen lists all of them, each with a name of your own. One scans at a time, and any
  number can be traps. While none scans, the Wi‑Fi tab shows the trap and its guests instead of "No
  sensor".

**Hotel or rental**

- A second mode of the checkup, under its card on the Checkup tab. It looks for devices on the
  Wi-Fi that answer or call themselves like a camera, and for tags nearby; a connected sensor also
  listens for devices that keep sending. A list helps to look around the room yourself. The network
  is looked at only after you agree, without passwords or video, and "Bluetooth only" sends nothing
  into it. It cannot find every camera, and each result says which ones. In the App Store edition it
  is free.

**Sensor**

- A camera on a fast Wi-Fi link is noticed. The sensor does not hear the video itself, so it counts
  by the short frames in which the camera asks for the air and the access point says what arrived.
- An ESP32-C5 no longer restarts now and then during a sweep: its scan for networks takes 19
  seconds, and the watchdog gave it 20.
- The ESP32-S3 board shows that it has power, with a faint green light, and blinks on findings like
  the ESP32-C5. The LED switch on the Sensor tab turns both off.
- The app has the firmware of the ESP32-S3 board and updates it over Bluetooth. Over a USB cable it
  asks which board is plugged in when the chip fits two: before, an ESP32-S3 board got the
  Cardputer's firmware. (Android)
- A firmware update from an Android phone no longer stops at once with “The sensor lost its place in
  the image”: when the sensor was ready before Android confirmed the first command, the second part
  of the image was sent before the first. On both phones the update waits long enough for a sweep of
  both bands to end.
- The Sensor screen opens the flasher page instead of offering to send its address. (iOS)

**Checkup and screens**

- The Internet tab no longer switches to the mobile network while the phone is on Wi-Fi: it did so
  whenever iOS kept back the name of the network, and the check, the speed test and the traceroute
  then used mobile data. The mobile network saved this way is dropped once; choose it again if you
  want it. (iOS)
- LAN search finds a device by its kind: "camera", "gateway", in the language of the app.
- A tag without a name of its own is titled by its kind on its page too, and the page first says
  whether to worry. Tile, SmartTag and Chipolo are no longer said to be away from their owner: they
  do not tell.
- A deauth event is shown once, under Threats or below, and is called an attack only when there are
  enough frames for one.
- "Resources" on the Internet tab is now "Site availability".
- Names on the channel chart no longer cover each other, and screen readers read the charts as a
  phrase.
- The LAN tab keeps its title: History moved into its menu. LAN and Internet have different icons (iOS)
- Small grey text is darker in the light theme, and the buttons of the room list no longer look
  switched off (iOS)
- The Assistant tab is now the Checkup tab and stands first. The ✨ summaries stay on their screens
  and are kept under the checkup, as before. That there is no model yet is said in the settings of
  the summaries, not on the first screen.
- Nothing is asked for at the first start. The checkup says what each access is for before the
  system asks, and the Wi-Fi tab asks when it is opened. (iOS: location in the Full edition;
  Android: location and nearby devices)
- An access that was refused has a button to the app's settings next to it, and a network without a
  name says why it has none.
- The answers to "Is this your network?" look like buttons, and a switched off Continue no longer
  flashes by (iOS)
- The main button of a screen is filled with the accent: Start, Continue, Check, Create report, Scan.
  The others are quiet, and the two answers to "Is this your network?" look the same.
- One scale of urgency on every screen: red is Now, amber is Soon, grey is Good to know. The same finding
  has the same color and word in the checkup, on the LAN, Wi-Fi, Bluetooth and Internet tabs and in the
  ✨ summaries. Before, everything but trifles was red on the LAN tab. Red is kept for what someone can
  use right now, such as Telnet, folders open without a password or a tag that follows you. An open
  network is red only when you said it is yours, a device marked Trusted is judged a step milder, and
  no internet is amber: it is a breakdown, not a danger. Screen readers say the level where only the
  color showed it.
- One set of signs next to it, so a level is told by its shape too: an octagon for Now, a triangle for
  Soon, an “i” for Good to know, a tick when all is well and a question mark for what was not checked.
  They replace the colored dots, the traffic light of the Internet tab, and the shields, seals and
  bulbs that used to say the same in different ways.
- The first checkup of a network no longer has an empty "Since the last checkup", and what was not
  checked is named in one place, with the reasons.
- The page of a Wi-Fi network is laid out like the page of a device: the picture, the name once, whether
  its protection is fine and what to do about it, then the buttons to watch it and to copy its name.
- Without a sensor the Wi-Fi tab says what one adds, which boards fit and what they cost, about. Find
  sensor starts the search at once instead of leading to a second button.
- Bluetooth that is still starting is shown as waiting, not as a fault.
- Plainer words on the Wi-Fi tab: "Devices are being forced off Wi‑Fi" instead of "Deauth attack",
  "looking for a network" instead of "probing". Signal levels in the lists have their unit, dBm, with a
  word on how to read it, and the band is no longer written twice above the channel chart.
- The status at the top of the LAN, Wi-Fi and Bluetooth tabs is no longer cut: it says the network and
  how long ago it was scanned, in words short enough for the largest text of the bar. (iOS) A long
  status wraps instead of running off the screen. (Android)
- With large text, names in the lists wrap instead of being cut, from a smaller text size than before.
  On the Wi-Fi tab History then moves into the menu, so that the title stays whole. (iOS)
- Check again on a finding of the last checkup looks only at what it is about, one device or one
  setting, instead of the whole network, and takes up to half a minute. What was put right moves to
  "Fixed", also in the report. No answer does not count as fixed, and an open port with a password
  behind it is said to be still reachable: the password cannot be seen from outside. Tracking tags
  have no such button: half a minute of silence does not prove that a tag is gone.
- Folders open to guests, a video stream or a page of a device are no longer warned about after they
  were closed: the app remembered them until it was started again.
- The checkup of your own network shows how far you have come: "Problems: 5 before, 2 left", counted
  over the kept checkups of this network. It appears once something is put right. A device that is
  away or a block that was not checked is counted apart as "not checked", never as fixed.
- "Since the last checkup" no longer says that the question about a folder's password was put right
  when the folder had in fact become open to guests.
- The Spectra Pro screen starts with the price and the button; what Pro adds comes below, the checkup
  report and the reminders first. While the price is loading, it no longer says that the App Store is
  not reachable. (App Store edition)
- New devices widget for the Home and Lock Screens: how many devices have appeared on your network within
  a day, their names on the medium size, and when the network was scanned. It shows the last scan and does
  not scan by itself; after a day it says that the scan is old instead of "No new devices". Tap it to open
  the LAN tab. The Lock Screen has no names, and with the Face ID lock on there are none anywhere. (iOS)

**Fixes and smaller things**

- Tags of Google's Find My Device network are recognised by their own signal too, also on the
  Bluetooth tab, with a word when one is away from its owner.
- A device made by Murata is no longer taken for a camera because its maker's name has
  "ring" among its letters: makers of cameras are matched by whole words, in the usual scan of
  the LAN tab too.
- The answer of a camera that does not close the connection is no longer lost when the network is
  scanned. (Android)
- A scan of the network no longer closes the app when a device gives an impossible port in the
  address of its description, or hangs up while it is being asked. (iOS)
- A computer or a network drive that hangs up during the scan no longer closes the app, and one
  that keeps silent no longer holds the scan. (Android)
- A check started from further down a screen brings the screen up to its progress: the checkup,
  Hotel or rental, the scan of the network and of every port, the connection, the speed and the
  route.

## 2.3.0 (2026-12-27)

Reminders of the next checkup, and whole texts from the assistant. The sensor firmware is the
same, 0.13.0: a sensor that has it needs no update.

- Checkup reminders on iPhone and Android: a notification once a week, a month or three months
  that it is time for the next checkup. They are off until you turn them on: the
  Reminders row is in the result of the last checkup, below Past checkups. A reminder only
  opens the app, and after three without a checkup they stop until you open it. In the App
  Store edition they are part of Pro.
- The assistant's texts on iPhone and Android no longer stop in the middle of a sentence, and in
  a traffic capture the broadcast address is no longer taken for a device.

## 2.2.0 (2026-12-27)

A checkup of the network and the phone with one button, a report of it to share as a PDF, and
JWT and Base64 opened in place in the traffic. The sensor firmware is the same, 0.13.0: a
sensor that has it needs no update.

New license. The code stays public: you can read it, check it and build the apps for
yourself. Copying it into other products, publishing changed versions and selling it now
need permission. The sensor firmware stays under MIT.

Checkup, on top of the Assistant tab, on iPhone and Android: one button goes through the
Wi-Fi, the devices and open ports of the network, the ports open to the internet, the
connection, DNS, the tracking tags nearby and the phone itself.

- The result is a short list of what to fix, the urgent first, each with the reason and
  the steps. An action can be hidden; it returns when it gets worse or another device has
  the same problem.
- What was not checked is named together with the reason, and the next checkup of the same
  network says what was fixed and what is new.
- Past checkups: the clock on the Assistant tab lists the last 100 by day, each opens with the
  verdict it had, and one or all of them can be deleted. In the App Store edition without Pro
  the list shows the last 7 days; older ones are kept.
- A checkup, the last or a past one, can be shared as a PDF report; the names of devices and of the
  network and their addresses are left out unless you turn them on (in the App Store edition, with Pro).
- The app asks whose network it is. Someone else's is not scanned.
- A checklist for what an app cannot see, such as the router's password.
- It works without the assistant's model, and in the App Store edition without Pro. Opening
  the Assistant tab no longer loads the model: the first summary does. A new installation
  opens on this tab.

Devices with the same maker's name, such as two cameras of one model, are told apart, on iPhone
and Android: the second one is marked as new, Android sends a notification about it, the checkup
reports it, and it no longer gets the name, the note or the "trusted" of the first.

Sensor, on iPhone and Android: when the sensor's firmware is newer than the one inside the
app, the app no longer offers to install the older one.

Traffic on iPhone: while a connection is decrypted, the real server's certificate is now
checked against the issuers the phone trusts and against the server's name. Before, a
forged one on somebody else's network went unnoticed. A connection to a server that does
not pass is stopped before any request is sent, and the recording says why. The next ones to it
go through unread until the recording is started again, so the app checks the certificate
itself. Android has always checked it.

Traffic, on iPhone (the full edition) and Android: JWT and Base64 values open in place.

- Headers, cookies, parameters of the address and of forms, and text fields of a JSON body
  that hold a JWT or Base64 have a grey label. A tap shows what is inside: JSON, text, a
  picture, or the size and the bytes. gzip and deflate inside are unpacked.
- A JWT shows its header and payload, its dates, and whether it has expired. A token with
  no signature (`alg: none`) is marked. The app says that it did not check the signature.
- A value inside a value opens further, with the steps shown on top.
- A body says only how many encoded values it has, until you tap.
- "Value decoder", a new tool on the Internet tab and on the Traffic screen, does the same
  for text you paste, URL encoding included.
- Everything stays on the phone: what you open is not saved, and the ✨ summaries still
  never get the value of a secret.

Traffic on Android: a body with very deeply nested JSON no longer closes the app. It is
shown as it came.

## 2.1.0 (2026-12-25)

Computers and Samsung TVs can be woken from the app, the traffic light is back, and
the sensor firmware is 0.13.0. The iPhone app now comes in two editions.

Wake-on-LAN through the sensor, on iPhone and Android (firmware 0.13.0, protocol 12):

- After a LAN scan the sensor finds the MAC addresses the phone may not see, so a
  computer can be woken without typing its address in.
- The sensor sends the wake-up packet to the whole network when the phone may not: from
  an iPhone, and from Android behind a VPN.
- The sensor has to be on the phone's Wi-Fi. A Cardputer can be joined to it from its own
  keyboard. Otherwise the app names the network, and a sensor that has its password joins
  it for the question and leaves a few seconds later; for that the app has to know the
  network's name and password. The App Store edition never asks a sensor to join.
- When the sensor could not find an address, the device's screen says why, and has buttons
  to give the sensor the network's password and to ask it again. The other band of the same
  router will do: "Home" for "Home-5G".
- TVs, set-top boxes and players have the Wake button too once their MAC address is known.
- A Samsung TV on standby is turned on by the power key, as from its remote control, and
  the app says whether it came on. This needs no sensor and no MAC address. The TV asks
  once, while it is on, whether Spectra may control it.

Internet, on iPhone and Android:

- The traffic light is back on the Internet tab and in the connection report, on iPhone
  and Android: green when everything opens, yellow when some services are blocked or only
  an allow-list works, red when there is no internet.
- "Check again" is a round arrow, so that the verdict has room next to it.

Two editions of the iPhone app, from the same code:

- The full one is as before, built from source. The App Store one, which used to be the
  separate app Probe Lab, leaves out the traffic recorder, LoRa, joining Wi-Fi networks
  and locations. It is not in the App Store yet.
- The sensor's firmware is picked by the board and not only by its chip, on iPhone and
  Android: a Cardputer and a bare ESP32-S3 need different images. A board that does not
  say what it is gets no offer.

## 2.0.0 (2026-12-25)

A new look for the Android and iPhone apps, Wake-on-LAN, and sensor firmware 0.11.1,
which puts the Cardputer's screen the right way round.

LAN on iPhone, a new look:

- The tab opens with the network as a small scene: the router in the middle and
  up to seven devices around it, a red line leading to each that needs
  attention. A tap on a device opens it, and rings run out from the router while
  a scan is on.
- Every kind of device has a drawing of its own instead of a system symbol; one
  that could not be recognised is a plain box, no longer a computer.
- Devices that need attention are in a section of their own, each with the
  reason. It replaces the filter. MAC addresses and ports are on the device's
  screen; search still finds a device by its MAC.

Android has the same new look:

- The background, the cards and the colours are new on every screen: red for a
  problem, amber for something worth a look, one quiet accent for the rest.
- LAN: the scene, the drawings and the devices that need attention on top with
  the reason.
- A device: it stands on its stage over buttons for its page, its stream and a
  scan, with open ports as tiles. Touch and hold a tile to keep a page in Web
  interfaces or to copy its address.
- Wi-Fi: the networks of a band stand as humps over the channels they cover, as
  tall as they are loud; tap one to open it. A red lock marks a network anyone
  can listen in on. Channels are a button at the top, the order of the list is in
  the menu.
- Internet: the way out as a picture, from the phone through the router, red with a
  cross where it is cut and dashed where some services are blocked. The check runs
  on the tab itself, and the sites are chips with a dot under it.
- Bluetooth: the devices stand around the phone, the louder the nearer, each drawn as
  what it says it is. A red line leads to a tag that keeps following you, and a tap on a
  device opens it.
- The other screens: traffic, History, the sensor, the speed test and the Assistant use
  the same colours, with a tint left only on what needs a look. The speed test shows a
  button instead of two dashes until something is measured.

A device's screen on iPhone, a new look:

- The device stands at the top, lit red when it needs attention, with buttons
  under it: open its web page, watch its stream, scan its ports.
- Open ports are tiles: a tap opens a web page or a stream, the risky ones have a
  red outline. The bookmark that keeps a page in Web interfaces is now in the menu
  under touch and hold.
- In Security only what needs attention is red; the rest is grey.

Wi-Fi on iPhone, a new look:

- The tab opens with the air of the band: each network is a hump over the
  channels it covers, as tall as it is loud, and the quietest channel is named.
  A tap on a hump opens the network, and the humps move with every scan.
- The bands are chosen over the picture; Open and Known stay by the list.
- A network's row has its hump instead of the Wi-Fi symbol. Red is for threats
  and for networks without a password or with broken encryption.

Internet on iPhone, a new look:

- The tab opens with the way out: the phone, the router and the internet, joined
  by a line. Where the way is cut, the line is red with a cross; where some
  services are blocked, it is dashed. The mobile network has no router on the way.
- The connection check runs on the tab itself and shows its speed there. A tap on
  the verdict opens the whole report.
- The sites are chips with a dot; the plus after them adds one.
- Fixed: with the network's name unknown, the switch went back to Cellular each
  time it was scrolled into view.

Bluetooth on iPhone, a new look:

- The tab opens with this phone and the devices around it: the stronger the
  signal, the nearer one stands. Headphones, watches, tags, computers and others
  are drawn; those nothing is known about are dots. A tap opens a device, and a
  red line leads to a tag that has stayed near you without its owner.
- A device's own page opens with its drawing.
- What a device is comes from its name, its services and its maker, not only from
  Apple's signals: bands, keyboards, mice, gamepads and bulbs have drawings too.

The other screens on iPhone:

- The connection report, speed test, traceroute, traffic, channels, a network,
  History, the sensor and the Assistant have the same background and cards.
- One set of colours everywhere: red for a problem, amber for something worth a
  look, and the accent for what is fine. The traffic light in the connection
  report is now a sign in a ring.

Wake-on-LAN, on iPhone and Android:

- The screen of a computer or a network storage has a Wake button, also in History,
  where a sleeping one stays after it has dropped out of the scan. A device Spectra
  could not recognise has it too: often that is a computer behind a firewall.
- The MAC address is filled in by itself when the computer tells it: many with Windows
  do, and some with Linux. Otherwise the app asks for it once, since phones may not
  look it up. The address can also be set under a device's name and trust, which gives
  the button to any device.
- The app says only that the packet was sent: Wake-on-LAN has no reply, and the
  computer wakes only if that is turned on in its settings.
- iOS lets an app send to the whole network only with a permission from Apple, which
  Spectra does not have. The iPhone sends the packet to the computer's last address
  alone, which can wake a sleeping computer but hardly one that is switched off.

Fixed, on Android:

- With large text the names of the tabs shrink to fit instead of being cut.
- The spinner of "pull to refresh" no longer hangs over the list after a refresh.
- A long value next to a long label is no longer broken in the middle of a word, and with
  large text the line under a screen's title is no longer cut.

Fixed, on iPhone:

- In Channels the numbers stand under their lines, and the last one is no longer cut. The
  chart has the colours of the picture on the Wi-Fi tab.

Fixed, on iPhone and Android:

- Port 5000 was always called UPnP. It is now told by what answers on it: a web
  page (a Synology NAS), UPnP, or AirPlay on a Mac.
- The connection check showed no upload speed on a fast line. It now sends a
  second, larger piece when the first one went through too quickly to measure.

Sensor:

- Firmware 0.11.1: the Cardputer's screen is no longer turned a quarter. The image
  in Spectra 1.3.0 was built with M5Unified 0.3.0, where the same rotation means
  something else for this board, so update a Cardputer that was flashed from it.
  M5GFX and M5Unified are now held at the versions used before. For the other
  boards nothing changed but the number.
- A build for a bare ESP32-S3 board with 8 MB of flash (`esp32-s3-n8`), in
  the release as `spectra-flash-esp32s3-n8-…zip`. The apps do not offer it the
  Cardputer's firmware.

Web interfaces:

- A list of your devices' web pages on the LAN tab, on Android and iPhone: a tap
  opens one in the browser, without a scan first. A page is added with the
  bookmark next to its port on the device's screen; its name, address, icon
  and colour can be changed, with icons suggested by what the device is, and the
  links put in any order. When the router gives the device another address, the
  next LAN scan updates the link.

Assistant:

- A ✨ summary now ties its subject to what the app's other screens know about
  it, on Android and iPhone. A device of the local network shows the Wi-Fi
  network it is on and its signal at the sensor, the ports the router forwards
  to it from the internet (and whether they answer right now), a steady data
  stream the sensor counted from it, its Bluetooth side, and the phone's
  recorded traffic to it. A Wi-Fi network shows the devices of the LAN scan
  on it, its router, and the connection check made through it. The internet
  summary names the device behind each port that is open from outside, and
  recorded traffic names a server that is a device of your own network.
- The local network summary counts devices the sensor hears on your Wi-Fi
  that the network scan did not find.
- The summary of a capture names whose its busiest addresses are: a device of
  the LAN scan, an access point, a client of a network. The summary of a link
  says when the link leads to a device of your own network, and when the
  phone's recorded traffic already goes to that site.

LAN:

- Android: **Watch this network in the background** in the LAN menu. About once
  an hour the network is scanned without the app being open, and a device the
  earlier scans did not show gets a notification, once. In the background
  Android does not say which Wi-Fi the phone is on, so the network is known by
  its router: the name of its UPnP device and the certificate of its web page.
  A network whose router answers otherwise, or not at all, is not scanned, even
  with the same addresses; a router that offers neither cannot be watched. No
  new permission is asked for. The iPhone app does not have this yet.

- **Known vulnerabilities** on a device's screen, on Android and iPhone. A
  button asks the NVD, the public vulnerability database, about the device's
  model and about the programs its web, UPnP and RTSP services name with a
  version (lighttpd, nginx, Apache, MiniUPnPd, GoAhead, RomPager and others).
  The screen lists the entries, the worst first, with their rating, and marks
  the ones on CISA's list of vulnerabilities used in real attacks; a tap opens
  the entry. Only those words go out, and the screen shows them beforehand;
  never an address or a name someone gave the device. A model is found by its
  name, so an entry may already be fixed in the firmware the device runs; a
  program is found by its version. The device's ✨ summary offers the same
  lookup as a step and counts what was found.

Wi-Fi:

- A network's screen and its ✨ summary say whether its management frames are
  protected (802.11w, PMF): required with WPA3 and OWE, optional on a
  WPA2/WPA3 network, impossible with WEP and WPA, not known for plain WPA2.
  Forged "disconnect" frames, which is what a deauthentication attack sends,
  only work without that protection. On Android the phone's own scan states it
  outright when the system reports it.
- Deauthentication frames against a network that requires the protection are a
  warning, not an alarm, and the finding says that its devices ignore them.
- Android: a WPA3-only network heard by the phone's own scan was shown as
  WPA2/WPA3.

Internet:

- The connection check compares the phone's name lookups with an independent
  resolver (Cloudflare over HTTPS) for a few well-known sites, on Android and
  iPhone. An answer that is a local address, or one that differs and where the
  server cannot show the site's certificate, is reported as a substitution; a
  different server of the same site is not.

Saved networks:

- The Wi-Fi passwords the app keeps are no longer stored as plain text in its
  settings. On iPhone the list is in the Keychain, on Android it is sealed by a
  key of the Android Keystore; either way it stays on this phone and is left
  out of backups, so it does not move to a new phone. The list an earlier
  version saved is moved on the first start and its plain copy erased.

App lock:

- Android: the whole app can be locked, as on iPhone. It opens with your
  fingerprint or face, or with the phone's screen lock, and locks again after
  the app has been out of sight: at once, after a minute (the default) or after
  five. With the lock on, Spectra can also be kept out of the recent apps. The
  switch is under **App lock…** in the Sensor screen's menu and the Assistant's.

Traffic recording:

- Repeat works for a request that went over plain HTTP, on Android and iPhone.
  Neither system lets an app's usual connection send one, so such a request
  never left the phone and the screen showed only an error. It now goes over a
  connection of the app's own. An answer that never ends, such as a camera's
  picture stream, is cut at 4 MB.

Other:

- Android: the maps are signed "© OpenStreetMap contributors".
- The app opens on the tab it was left on.
- The icon is now Spectra's own: the beam is amber and the scattering pixels
  are red, so it no longer looks the same as Probe Lab's on the home screen.

## 1.3.0 (2026-11-25)

Android and iPhone apps. The sensor firmware is unchanged.

Wi-Fi handshakes:

- The pcap decode screen now shows whether a capture holds each of the EAPOL
  4-way handshake messages (M1-M4), on Android and iPhone.
- During a sensor capture the same M1-M4 indicator fills in live, as the
  frames arrive.
- A captured handshake can be exported from the decode screen as a hashcat
  22000 file (`WPA*02` for the 4-way handshake, `WPA*01` for a PMKID), to
  recover the password of a network you own with hashcat on a computer.

Speed test:

- Upload gives a figure on a slow mobile uplink. Every stream used to send a
  whole megabyte at a time, which counts only once the server has answered; on a
  slow line none was answered within the eight seconds. Bodies start at 16 KB
  now and grow with the line.
- iPhone: a stalled stream no longer keeps the test going past its end, an
  upload connection that drops is opened again, and a direction that could not
  be measured says so.

## 1.2.1 (2026-11-23)

Android and iPhone apps. The sensor firmware is unchanged.

Traffic recording:

- An app is answered only after the server is. On a network whose IPv6 leads
  nowhere, apps stayed with the dead address while recording; they go on to IPv4
  now. A refused connection is reported to the app at once (iPhone).
- Android: an app that refuses the certificate no longer leaves its host unread
  for other apps.
- The screen says that an installed certificate needs nothing else, and, when
  only apps that refuse it were used, how to check that decryption works.

## 1.2.0 (2026-11-23)

Android and iPhone apps, sensor firmware 0.11.0. The iPhone app is level with
the Android one and has the same version from now on.

Traffic recording:

- Everything Charles shows: request and response bodies of any type, timing and
  sizes, HTTP/2 and WebSocket messages, HAR and cURL export, and a list of hosts
  to decrypt. Requests can be repeated and edited, answered by the phone (Map
  Local), and connections slowed down.
- Requests and connections have a screen of their own, with filters on it (GET,
  POST, PUT, PATCH, DELETE, errors, WebSocket; HTTP, TLS, DNS, TCP, UDP). TCP and
  UDP show everything that went over them. JSON bodies are coloured, and the
  whole body can be searched.
- Requests can be grouped by endpoint: method, server and path, with numbers,
  UUIDs and long tokens in the path shown as `{id}`. A group shows how many
  requests it has, how many failed, the typical and the longest time, the size
  and the last request; filters and search work inside it.
- ✨ on a recording, an endpoint, a request and a connection: whom it goes to,
  what is wrong and what to check next. The app's own rules look for passwords,
  tokens and keys, unencrypted HTTP, errors, slow and large answers, needless
  repeats, missing compression and caching, weak cookies, known analytics and
  advertising services, and refused certificates. Values never reach the summary
  or the model, only their kind and place, and nothing from recorded traffic
  goes to the web search.
- Android: the certificate can be saved and installed again. iPhone: HTTPS is
  really decrypted now; it never was before, and a refused certificate no longer
  stops the recording.

Sensor and Wi‑Fi:

- A stream is traced to the device that sends it. The sensor (protocol 10) counts
  what each client sends and receives, says for how long it listened, and stays
  longer on channels with access points. A device that keeps sending like a
  camera or a microphone for three sweeps is named with its maker, address and
  LAN name. With an older sensor the network is judged, at about 320 kbit/s kept
  up for three sweeps; before, only a feed of 4 Mbit/s was noticed. The limits
  are not calibrated on a real camera yet.
- The sensor's own alert uses the same rule and sounds once per device. The
  estimated bitrate is counted over the time the sensor listened.
- "Connected" follows the network the phone is on, and an error is not shown
  once it is there. "Out of range" moved from the chips to the menu. No "Open
  Wi‑Fi" warning when a password is saved for the network or another reading of
  it is protected.

Everywhere:

- "First seen" of a network, a host and a Bluetooth device is the earliest date
  in History (records from other phones do not count).
- History: a session opens onto its records, with no page in between.
- Bluetooth filters are chips on the screen. The search log and the saved
  searches are one list, with what each search found.
- Texts and translations were checked throughout.

Android:

- VPN: a VPN that lets no app around it is no longer measured as if it were
  Wi‑Fi or the mobile network. The connection check, the speed test, the
  traceroute and the device scan say so instead, and follow the VPN as it is
  turned on and off. A VPN that leaves the local network or the internet alone
  does not get in the way. HTTPS banners of LAN devices went into the VPN even
  when it could be bypassed; they no longer do.
- The connection check moved to the mobile network by itself on a phone that
  hides the Wi‑Fi name (location off or not allowed). It now does so only when
  there is no Wi‑Fi.
- Assistant: the old chats are gone. The assistant has worked through summary
  cards since 1.0.0, and the chats it kept from before could only be read; they
  are erased once on the first start of this version. Summaries and their
  folders stay. The code behind the chat is removed with them.

iPhone:

- Assistant: summary cards instead of the chat, as on Android. ✨ on a screen
  opens a card with the findings, the model's words and buttons for the next
  check; More detail and Deep analysis can search the web for the device's
  maker and model. Summaries live in folders. The old chats and the dossier
  are erased on the first start. The Face ID lock stays.
- Tabs: Wi‑Fi, LAN, Internet, Bluetooth and Assistant. The new Internet tab
  holds the link check, the connection check, your sites, traceroute, the
  speed test and the phone's traffic. The clock on each tab opens that tab's own
  history, and deleting or clearing there removes only that tab's records.
- LAN: the scan waits for the local network permission and asks quiet addresses
  once more. Xiaomi Mi Home appliances are found through their UDP hello and
  `_miio._udp`; a full port scan stands for 30 minutes across a rescan.
- Wi‑Fi: a Saved networks screen with the passwords that worked; the join prompt
  can show the password and offers the saved one.
- Bluetooth: the Trackers section is folded to the tags that need a look.

## 1.1.0 (2026-11-22)

Android app. The sensor firmware is unchanged.

- New icon, shared with Probe Lab.
- Assistant: **More detail** and **Deep analysis** on a summary card can search
  the web for the device's maker and model (never an address or a name) and
  show its photo and the sources; every query is listed under What was sent.
  New search services: Tavily, Exa, Firecrawl, You.com and Serper (Google),
  besides SearXNG and Brave.
- Assistant: a stopped summary can be continued; folders live on the main
  screen (tap shows a folder, hold picks where new summaries go, a new folder
  is named by its date); the phone gives a short vibration when the text is written.
- Assistant: the dossier is gone. It could no longer gain notes, and History
  already tells the model what was seen before.
- Wi-Fi: joining uses Android's own "save network" sheet, so the phone really
  switches; WPA3-only and OWE networks work. New **Saved networks** screen with
  the passwords that worked.
- LAN: Xiaomi Mi Home appliances (no TCP ports) are found through their UDP
  hello; a full 65535-port scan is remembered and not offered again.
- Layout: the Check button on narrow screens, a slim "add a site" field, a
  speed chart with a filled curve and a scale, a folded board list and the
  licenses in the Sensor menu.
- Fixed: deleting a summary while it was being written closed the app.

## 1.0.0 (2026-11-22)

First public release.

- Android app (arm64 phones): Wi-Fi networks around you, devices
  on your local network, nearby Bluetooth devices and your internet connection,
  with an on-device assistant (llama.cpp) that explains the results.
- Sensor firmware for the M5Stack Cardputer ADV (ESP32-S3), ESP32-C5 and
  ESP32-WROOM-32. The app flashes and updates it; the same images are attached
  here for flashing over USB.
