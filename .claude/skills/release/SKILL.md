---
description: Prepare a new version of Sentinel Beeps (version numbers, README, build, manual checks).
argument-hint: "<version, for example 1.3>"
disable-model-invocation: true
allowed-tools: Bash(git status *) Bash(git log *) Bash(git diff *) Bash(make) Bash(make probe) Bash(plutil -extract *) Bash(pgrep -fl SentinelBeeps)
---

# Prepare a release

- Requested version: `$ARGUMENTS`
- Current version: !`plutil -extract CFBundleShortVersionString raw Resources/Info.plist`
- Current build number: !`plutil -extract CFBundleVersion raw Resources/Info.plist`
- Uncommitted files:

```!
git status --short
```

A release ends with edited files and a built app in `build/`. Don't commit, tag, push, launch the app or write to `/Applications`.

## 1. Check before changing anything

Stop, say why and change nothing if any of these is true:

- No version was requested. Don't pick one.
- The requested version isn't `X.Y` or `X.Y.Z`, or isn't higher than the current one. Compare part by part as numbers, with a missing part as 0: `1.10` is higher than `1.9`, and `1.2.0` equals `1.2`.
- `Resources/Info.plist` or `README.md` already has uncommitted changes, because discarding the release would discard them too.

## 2. Find what changed since the last release

The last release is the commit that set the current version:

    git log -1 --format=%h -S'<string>CURRENT_VERSION</string>' -- Resources/Info.plist

Read `git diff THAT_COMMIT -- Sources Resources Makefile ':(exclude)*.md'`, and any untracked files in those places. If the app hasn't changed, say so first in the report, leave `README.md` alone and continue.

## 3. Raise both numbers in `Resources/Info.plist`

- `CFBundleShortVersionString` becomes the requested version.
- `CFBundleVersion` goes up by exactly 1, whatever the requested version is.

Change only those two values with the Edit tool. `plutil -replace` would rewrite the whole file.

## 4. Update `README.md`

Describe each change in user-visible behavior in the section that already covers it. The README has no version number or changelog, so don't add one.

## 5. Build and check

First run `pgrep -fl SentinelBeeps`. If the app is running from `build/`, ask before `make`, which overwrites that copy.

Run `make`, then `make probe`. Then read both numbers from `build/Sentinel Beeps.app/Contents/Info.plist` to confirm the built app has them. Run one `plutil -extract` command per value with the path written out, because chained commands and shell variables aren't pre-approved. If anything fails, stop and show the output.

## 6. Report

Use these headings, and keep each one short.

- **Version:** old and new version and build number.
- **Changes:** one line for each change since the last release.
- **README:** what you edited, or why nothing.
- **Build:** result of `make` with the test count, result of `make probe`, and the numbers in the built app.
- **Test by hand:** quit the installed copy, open the build, then arm and disarm. Add a check for each change in `SentinelService.swift`, `App.swift` or `Panel.swift`, which the tests don't cover. **Send test** and **Test siren…** send a real message and play a loud sound, so the user clicks them.
- **Screenshots:** whether to retake `docs/images/all-connections.png` (light mode, ready, watching all connections) or `docs/images/power-only.png` (dark mode, armed, external power only). They're needed only if the window looks different.
- **Install:** disarm and quit the running app, move the old copy in `/Applications` to the Trash, copy `build/Sentinel Beeps.app` there and open it. Because of ad hoc signing, macOS may ask again for Messages and Full Disk Access, so check **Send test**, the reply test if used, and **Open at login**.
- **Discard:** `git restore Resources/Info.plist README.md`, then `make`.
