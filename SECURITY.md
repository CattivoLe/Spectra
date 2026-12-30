# Security

## Reporting a vulnerability

Please report security problems privately through GitHub:
**Security → Report a vulnerability** on this repository (private
vulnerability reporting). Do not open a public issue for them.

Include what is affected (Android app, iOS app, tunnel extension, sensor
firmware, BLE protocol), the version or commit, and how to reproduce it.
This is a personal project maintained in spare time: expect an answer within
a couple of weeks, not hours. There is no bug bounty.

Problems that matter most here:

- anything that lets another device read or change data held by the app
  (scan history, the assistant's encrypted store, saved Wi-Fi
  credentials on the sensor);
- the local certificate authority used by the traffic inspector: its key
  leaving the device, or certificates it issues being trusted outside the
  app's own tunnel;
- the sensor accepting firmware, commands or Wi-Fi credentials over
  Bluetooth from a phone it should not trust;
- parsers that read untrusted input (802.11 frames, `.pcap` files, BLE
  advertisements, HTTP responses, web pages fetched by the assistant)
  crashing or misbehaving on crafted data.

## What Spectra is for

Spectra is a defensive tool for auditing **your own** networks and devices,
or ones you have written permission to test. It is built to observe:

- The sensor firmware listens in promiscuous mode. It **detects**
  deauthentication and disassociation frames sent by others; it does not
  transmit them, and it does not inject any 802.11 frames.
- The LoRa radio on the optional Cap LoRa-1262 is used **only to receive**.
- Raw frame capture to `.pcap` records management and data frames on one
  channel, optionally filtered to one BSSID. On a WPA network those frames
  include the four-way handshake of any client that joins. Capture only
  networks you own or are authorised to test, and treat the files as
  sensitive: they contain other people's device addresses and, on open
  networks, their traffic.
- The traffic inspector (iOS packet tunnel, Android `VpnService`) sees only
  the phone's own traffic. Decrypting TLS requires the user to install and
  trust a certificate authority that the app generates on the device.
- A sensor set as a trap (firmware 1.15.0) stands on one network of the owner's and
  answers whoever connects to it: it greets like a storage, a camera or a server and
  refuses every sign-in. It runs nothing it is sent and, unless its owner turns on the notices below, connects to nobody. The passwords
  guests try are shown to the owner, whose own may be among them: the sensor keeps them,
  not encrypted, until a phone confirms that it has them, and the phone keeps them in the
  app's own files, out of backups, until the guests are cleared. They are compared with the
  saved networks and the baits on the phone, and a notice never shows the password. One sent
  inside an address, as in `rtsp://name:password@host`, is hidden where the request is shown. A guest
  is named from what the phone knows, and the home router is asked about its address; the
  guest itself is asked only when the owner presses a button for it. The summary of a guest
  tells the assistant's model how many passwords were tried and whether one is the owner's,
  not the passwords themselves, and so does the summary of the whole trap; what the guest says about itself is cleaned first, decides no
  button and is not searched for on the web. An export of the guests has their addresses, device
  names (the owner's own labels too), the names they tried to sign in with, what they asked for and times. It has no password a
  guest tried, only whether one was a bait or the password of a saved network, and neither baits nor the
  sensor's id. The file is not encrypted. The password of the trap's network lies in the sensor's flash
  without encryption.
- A trap with firmware 1.16.0 can tell about its guests through an [ntfy](https://ntfy.sh) server
  while no phone of the owner is near. It is off until the owner turns it on. The server gets the
  trap's made-up name, how far the guest went, its address on the home network and the ports, and
  sees the home's public address, as any site does. It gets no passwords, no names tried, nothing the guest
  sent and not the network's name. ntfy does not encrypt end to end, and whoever knows the topic can
  read it and write to it: the app makes up a random one of 24 characters. The topic and the access
  token of a server of one's own lie in the sensor's flash without encryption.
- A sensor with firmware 1.15.0 obeys only the phones it is paired with, over an encrypted
  Bluetooth link (LE Secure Connections). The first phone that pairs with a new or erased sensor
  owns it, and others are taken only for the two minutes after its owner taps **Add a phone**. At
  every connection the sensor proves with a key of its own that it is the one the phone was paired
  with, and only then is it given the saved networks. Anyone else nearby sees that it is a Spectra
  sensor, its model and firmware, and whether it has an owner. What this does not cover:
  - A board without a screen has no code to compare. Whoever is nearby in the moment of pairing
    can get in between or pair first, so pair it at home. The Cardputer shows a six-digit code.
  - A stranger cannot command the sensor, but can hold its only connection for up to ten seconds
    at a time, or jam it, and so keep the owner's phone away.
  - Whoever holds the board in their hands can erase it with its button, flash it, and read its
    memory over the cable: the passwords of the saved networks, the guests and the keys are not
    encrypted there.
  - Any phone nearby can connect to a sensor with older firmware and command it. The app says so,
    and does not send it the saved passwords.
- LAN discovery and port checks run against the subnet the phone has joined.
- The checkup looks for devices and open ports only on a network the user has
  called their own. On any other it checks the connection, Bluetooth and the
  phone itself.
- The hotel check (second mode of the checkup) is the one place where the
  app looks at a network that is not the user's, and only after they tap **Check
  this network and Bluetooth**; until then, and with **Bluetooth only**, nothing is
  sent into it. It asks the devices what they are and nothing more: eight TCP ports
  (80, 443, 554, 7000, 8000, 8080, 8554, 62078), mDNS, UPnP descriptions, RTSP
  `OPTIONS` and the title of a start page. It never opens Telnet, NetBIOS, SMB or
  ADB, never asks the router about forwarded ports, never sends a password and never
  requests video. From what it finds there is no way to open the device. These questions
  go through the Wi-Fi alone. On the iPhone, before them, to learn whether iOS lets the app reach the
  local network, it announces there, for a moment, a Bonjour service named `Spectra-` and
  eight random characters. iOS makes that announcement and is not told to keep it to the
  Wi-Fi: with a cable plugged in it may go out there too.

Using these features against networks, devices or traffic you are not
authorised to inspect may be illegal where you live. You are responsible
for how you use this software.

## Handling sensitive data

- Scans, history and what the assistant wrote stay on the phone. The assistant
  runs locally; web lookups happen only when the user asks for them.
- Checkup results stay on the phone in a file of their own, `spectra-checkups.json`:
  names of networks and devices, their addresses and what was found. **Delete all
  checkups** erases them with the known devices and the answers about networks. For
  its connection part the checkup contacts Cloudflare (a small page and DNS over HTTPS),
  asks the network's own DNS for a few well-known names, and opens a TLS connection to
  Apple, Google, Cloudflare and Wikipedia to look at the certificate, without loading a
  page. When DNS answers differ it also opens one to the address DNS gave.
- The last hotel check is in `spectra-stays.json`: the name and range of the network,
  how many devices answered, and of the devices only those with a sign of a camera
  or a tag, with their local IP address. Hardware (MAC) addresses are never in it. It is
  erased with **Delete this check** and with **Delete all checkups**. Its only contact
  outside the local network is the same small Cloudflare page.
- A checkup's PDF report is made on the phone, without any network request, and leaves it
  only when the user shares it. It is not encrypted. By default it has no names of networks
  or devices and no addresses; with names turned on it has them and the local IP addresses.
  Hardware (MAC) addresses are never in it.
- A checkup reminder is a notification the phone makes itself, without any network request.
  Its text, which can be read on a locked phone, has only the date of the last checkup.
- The New devices widget (iOS) reads one file the app leaves in their shared folder on the phone,
  `new-devices.json`: the name or range of the network scanned last, the time of the scan, and the
  names of the devices new within a day. It makes no network request. On the Lock Screen it shows only
  a number. While Spectra is locked with Face ID, the file has no names of devices or of the network.
- Wi-Fi passwords entered on the sensor's **Join** screen are stored in the
  ESP32's NVS flash in plain text, so anyone with physical access to the
  board can read them. Erase the flash before giving a sensor away.
- The traffic inspector's certificate authority never leaves the phone. Its
  private keys are sealed with a key that cannot be exported (Android
  Keystore; on iOS a keychain item marked "this device only"), and its
  directory is excluded from backups and device transfers. Saved decrypted
  traffic is excluded from backups too, as are the assistant's encrypted
  summaries on Android.
- Recorded traffic can hold passwords, tokens and other people's messages once
  TLS is decrypted. Bodies are kept in the app's own storage, up to 64 MB for a
  recording. A ✨ summary of it and the model behind the summary get the kind and
  the place of what was found, not the values, and nothing from it goes to the
  web search. What a path says in ordinary words, such as a user name, is not
  hidden. The real server's certificate is checked on both platforms before
  any request is sent to it (iPhone up to 2.1.0 did not check it).
- A JWT or Base64 value opened in a recorded request is decoded in memory: it is not
  saved, logged or passed to the ✨ summaries. A token's signature is not checked, so
  its contents may be forged.
- Exported `.pcap` and HAR files, copied cURL commands and history exports are
  not encrypted and hold everything they were made from.
