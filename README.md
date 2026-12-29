<p align="center">
  <img src="docs/images/icon.png" width="112" alt="">
</p>

<h1 align="center">Sentinel Beeps</h1>

<p align="center">
  Get a siren and an iMessage when a cable comes unplugged or your Mac loses external power.<br>
  <strong>Apple silicon · macOS 27 · SwiftUI</strong>
</p>

<p align="center">
  <a href="#quick-start">Quick start</a> ·
  <a href="#alarm-modes">Alarm modes</a> ·
  <a href="#first-use">First use</a> ·
  <a href="#troubleshooting">Troubleshooting</a>
</p>

<p align="center">
  <img src="docs/images/all-connections.png" width="390" alt="Sentinel Beeps in light mode, ready to monitor USB-C and MagSafe connections">
  <img src="docs/images/power-only.png" width="390" alt="Sentinel Beeps in dark mode, armed to detect external power loss only">
</p>

Arm Sentinel Beeps from the menu bar before stepping away from your MacBook. It watches USB-C and MagSafe connections and plays a repeating siren through the built-in speakers, even if they were muted. **Reconnecting the cable won’t silence the alarm.** Disarm with Touch ID or your Mac password.

Only interested in power outages? Turn on **External power only** and you can unplug accessories without setting off the siren.

## Quick start

You’ll need an Apple silicon MacBook running macOS 27, Apple Command Line Tools with the macOS 27 SDK, and a signed-in iMessage account. Tested on macOS 27.3.1. There are no third-party dependencies.

From the project directory, run these commands to build, test, verify, and launch the app.

```sh
make
open "build/Sentinel Beeps.app"
```

If you prefer to keep the app in Applications, move it there before granting Messages access or enabling **Open at login**. The app starts disarmed every time.

## Alarm modes

Set **External power only** before arming. Sentinel remembers your choice and locks the switch while armed.

| What happens | Off · default | On · power only |
| --- | :---: | :---: |
| Unplug a detected USB-C accessory while the Mac stays on external power | Alarm | Quiet |
| Remove one charger while another keeps the Mac powered | Alarm | Quiet |
| Unplug the only active charger | Alarm | Alarm |
| Lose power at the wall with the charger still attached | Alarm | Alarm |
| Battery reaches 100% or charging pauses while power stays connected | Quiet | Quiet |

The default mode requires a detected USB-C connection, MagSafe connection, or external power. Power-only mode requires macOS to confirm external power. Even a brief loss reported during a charger switch can trigger the alarm.

## First use

> [!WARNING]
> The siren and its three-second test unmute the built-in speakers and raise their volume to **at least 85%**. This affects other audio on those speakers too. Choose a suitable place to test.

1. **Check iMessage.** Enter your iMessage email or phone number with country code. Click **Send test**, allow access to Messages, and check that your receiving device shows a notification.
2. **Try the siren.** Click **Test siren…** and confirm. Press the mute key during the test. The sound should resume, then your original volume and mute settings should return when the test ends.
3. **Arm the Mac.** Connect the charger or accessory, check **Connections**, and choose your mode. Click **Arm Sentinel** and wait for **Armed**. You can lock the screen and close the app window. Keep the lid open.
4. **Disarm.** Open Sentinel Beeps and select **Disarm**. During an alarm, select **Stop alarm and disarm**. Authenticate when macOS prompts you.

**Finding the window** — Click the menu bar shield (a bell during an alarm), click Sentinel Beeps in the Dock, or switch to it with **⌘Tab**. When Sentinel is active, **⌘1** opens its window. Closing the window leaves monitoring running.

To test both alerts together, unplug your only active charger while armed. The siren will sound and Sentinel will attempt to send a real iMessage. Avoid disconnecting mounted storage.

## Privacy and permissions

Monitoring runs locally in your login session. Sentinel stores the recipient and mode in your Mac’s preferences. It uses the [Messages script](Resources/Message.applescript) to send alerts through your account. There’s no separate server or sign-up.

Arming checks Messages access without sending anything. Each alarm makes one attempt to send a message like this one, with the Mac name, trigger, and time.

> Sentinel Beeps alarm on Alex’s MacBook — External power disconnected at Dec 29, 2026, 12:45:03 PM.

## Troubleshooting

<details>
<summary><strong>Messages access was denied or the alert didn’t arrive</strong></summary>

Check **System Settings → Privacy & Security → Automation → Sentinel Beeps → Messages**. Rebuilding or moving the app may require granting access again.

Sentinel can confirm submission to Messages. Delivery depends on iMessage and network connectivity. A message to your own account may sync silently. If a dock provides Ethernet, test with Wi-Fi available after disconnecting it. The local siren works independently of message delivery.

</details>

<details>
<summary><strong>A cable or power interruption went undetected</strong></summary>

Check whether the port changes state under **Connections**. macOS may expose no change for a passive cable or a device unplugged downstream of a hub. If the Mac exposes no port readings, Sentinel can still monitor external power. An outage must reach the Mac’s power sensor to register.

While armed, Sentinel requests that macOS prevent idle sleep. Closing the lid, forcing sleep, quitting the process, logging out, or shutting down can interrupt monitoring.

</details>

<details>
<summary><strong>The mute key briefly interrupted the siren</strong></summary>

Sentinel listens for speaker changes through Core Audio and checks again every 250 ms. A keypress can briefly interrupt playback. Normal disarming restores the saved settings. After a forced exit, check the speaker volume manually.

</details>

## Development

| Command | What it does |
| --- | --- |
| `make test` | Runs simulated disconnects and checks recipient validation, speaker levels, and the siren waveform without sending messages or playing sound. |
| `make probe` | Reads this Mac’s ports and power state, then runs a silent 3.5-second playback check without changing speaker levels. |
| `make verify` | Builds the app and checks its property lists and code signature. |

[Monitor.swift](Sources/Monitor.swift) samples port state every 250 ms while armed and listens for power changes. It tracks new connections and uses connection counters when available to catch quick reconnections. [SentinelService.swift](Sources/SentinelService.swift) coordinates the [siren](Sources/Siren.swift), [iMessage alert](Sources/Messages.swift), and authentication.

Local builds use ad hoc signing and are not notarized. To sign with an installed certificate, run `make SIGN_IDENTITY="your signing identity"`.
