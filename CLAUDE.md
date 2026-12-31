# Sentinel Beeps

A macOS menu bar app (SwiftUI and AppKit) that sounds a siren and sends an iMessage to the owner when someone unplugs a cable. It is local only, with no server side; iMessage is its only integration. `README.md` describes user-facing behavior.

Triggers are any USB-C or MagSafe disconnect (including data accessories and quick replugs) or loss of external power. "External power only" mode limits this to power loss.

## Commands

There is no Xcode project, `Package.swift` or third-party dependency: the `Makefile` calls `swiftc` directly. It targets Apple silicon and macOS 27.

| Command | What it does |
| --- | --- |
| `make` | Builds the app, runs tests, verifies |
| `make test` | Runs tests without real messages or sound |
| `make probe` | Reads real ports and power, plays 3.5 s of silence |
| `make verify` | Builds, checks plists and code signature |

The app is built to `build/Sentinel Beeps.app`. Ad hoc signing means macOS may ask the user to grant Messages and Full Disk Access again after a rebuild.

## Real side effects

`make test` and `make probe` are safe to run. `make` and `make verify` overwrite `build/Sentinel Beeps.app`, so ask first if it's running from there. Using the running app has real effects, so ask before doing it:

- **Send test**, or a triggered alarm, sends a real iMessage.
- **Test siren**, or a triggered alarm, unmutes the speakers and raises them to at least 85%.

## Adding files

The `Makefile` is only partly automatic:

- The app compiles `Sources/*.swift`, but tests and probe use the hand-written `CORE` list. A `CORE` file can't depend on `App`, `Panel` or `SentinelService`.
- There is no XCTest. A new test file must be added to the `build/tests` rule and called from `Tests.main`.
- A new file in `Resources/` must be added to the `app` rule, which copies each one by name.

## Conventions

- User-facing strings use the typographic apostrophe (`’`).
- Comments are rare and explain why, not what.
- A change in user-visible behavior also updates `README.md`.
