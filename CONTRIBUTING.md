# Contributing

Bug reports, questions and ideas are welcome in
[Issues](https://github.com/CattivoLe/Spectra/issues). Pull requests are not
accepted: the code is public so that it can be read and checked, and the
[license](LICENSE) does not allow changed copies. If you know how to fix
something, describe it in an issue.

The rest of this file is the rules for changes to this repository.

## Ground rules

- **Defensive features only.** Changes that add frame injection,
  deauthentication, jamming, credential capture aimed at other people's
  networks, or similar offensive capabilities are not made. See
  [SECURITY.md](SECURITY.md).
- **No personal data in the repository.** Test fixtures use made-up SSIDs,
  documentation addresses (`192.0.2.0/24`, `198.51.100.0/24`,
  `203.0.113.0/24`) and MAC addresses with a vendor prefix plus an obvious
  pattern (`AA:BB:CC:00:00:01`). Never commit real captures (`.pcap`),
  screenshots of real networks, `local.properties`, signing files or models.
- **One change per branch**, with tests where the code has them.
- Keep the apps in step: a protocol change touches `docs/protocol.md`, the
  firmware, the iOS and the Android `SensorProtocol` together.

## Building and testing

See the Quick start in [README.md](README.md). Before merging a change:

```sh
cd android && ./gradlew :app:testDebugUnitTest
```

```sh
cd firmware && pio test -e native
```

and run the `Spectra` scheme's tests in Xcode for iOS changes.

## Style

- Follow the code around you. Kotlin and Swift use the platform's standard
  formatting; firmware is Arduino-flavoured C++.
- User-facing strings are in English in code. Android's Russian translations
  live in `android/app/src/main/resources/spectra/strings-ru.tsv`, keyed by
  the English text; iOS uses `Localizable.xcstrings`.
- Commit messages: a short summary line, then what changed and why.

## License

The apps are under the [Spectra License](LICENSE), the sensor firmware under
[MIT](firmware/LICENSE). Do not add code that does not fit them (for example,
code copied from a GPL project).
