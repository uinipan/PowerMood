# PowerMood 2.4.1

[简体中文](README.md) · English · [MIT](LICENSE)

PowerMood shows battery power, charge and estimated time in the macOS menu bar. It reads local telemetry using AppKit and IOKit. It does not control charging or require external packages.

<img src="docs/charging-en.png" width="320" alt="Charging at 14.7 watts"> <img src="docs/draining-en.png" width="320" alt="Losing charge while connected">

The examples use simulated data. A positive reading means power is flowing into the battery. A negative reading means the battery is supplying power. Adapter rating describes capacity. Input measures power entering the Mac. A dash means the reading is unavailable.

## Download and compatibility

[Download PowerMood 2.4.1 (DMG)](https://github.com/uinipan/PowerMood/releases/download/v2.4.1/PowerMood-2.4.1-universal.dmg) · [Installation and checksum](https://github.com/uinipan/PowerMood/releases/tag/v2.4.1)

**macOS 12 is the minimum deployment target.** The download includes Apple silicon and Intel builds. We ran the self-tests on Apple silicon. We haven’t verified the app on Intel hardware or every macOS version. Battery data varies by Mac model and OS version. A dash (`—`) can mean the system doesn’t expose that reading.

Still stuck? Give your AI agent the [source code](https://github.com/uinipan/PowerMood) and try this prompt 😄 Replace the brackets with your details.

> I’m using PowerMood on [macOS version] with [chip model]. I’m seeing [specific problem]. Check whether this is an OS limitation, missing hardware data or a compatibility bug. If the code needs a fix, make the smallest local change, run `./build.sh --test` and explain how to verify it. Don’t upload logs or personal information.

## Build and run

Use macOS 12 or later with Xcode Command Line Tools and a logged-in desktop session.

```sh
./build.sh --universal --test
open build/PowerMood.app
```

Omit `--universal` for a native-only build. The universal build contains arm64 and x86_64. Tests run on the host in both languages. The app is ad hoc signed and has not been notarized. Quit any previous version before copying the app to Applications. Enable launch at login after moving the app. The public build has its own preferences, login item and notification permissions.

## Using PowerMood

> [!TIP]
> To move PowerMood to the right side of the menu bar, hold **⌘ Command** and drag PowerMood into place. Release the mouse button first, then the key. Fixed items such as the clock may limit how far right you can drag it.

- Click the menu bar item. Press ⌘R to refresh or ⌘E to open Energy check. Press ⌘R in that window for a new three-second sample.
- In Settings, toggle power and percentage independently, choose emoji or a color dot, and set battery thresholds. The defaults are 20% and 80%. Choose 2, 5 or 10 seconds in Auto-refresh on the main panel or in Settings → Advanced. After two automatic samples the panel shows their measured time gap. Manual refreshes are excluded. System scheduling can affect timing.
- Battery trends retains up to five minutes of samples and session peaks. Clear history there. Time estimates require at least three recent samples with enough current.
- Alerts warn after 30 seconds of sustained discharge on external power, after 10 seconds at 20% or below, or after two readings at 10% or below. Use Settings → Alerts to send a test.
- The app follows your preferred language, using English if the first language is not Chinese. Launch the executable with `--en` or `--zh` to override.

<img src="docs/energy-en.png" width="740" alt="Sample activity grouped by app with CPU, wakeups, disk and process counts">

Energy check groups helper processes with their app. Show all includes background processes. More metrics adds sorting by wakeups or disk activity. CPU at 100% represents one core. These measurements cannot establish energy use in watts.

## Privacy and removal

Power and process readings stay local. Review output from `--snapshot` and `--energy-check` before sharing it. Use `build/PowerMood.app/Contents/MacOS/PowerMood --ui-preview --en` for synthetic screenshots in `build/previews/`.

Disable launch at login, quit and remove the app. The login file is `~/Library/LaunchAgents/org.powermood.PowerMood.login.plist`.

## What’s next and how to help

We plan to make charging and discharging trends easier to read, then refine the menu bar icons and simplify settings.

[Open an issue](https://github.com/uinipan/PowerMood/issues) to report a bug or suggest an improvement. For unexpected readings, include your macOS version, chip model, whether the Mac was plugged in, and what you expected to see. Steps to reproduce the issue are especially helpful.

Issues are public. Before posting screenshots or logs, hide usernames, file paths, serial numbers and any app names you want to keep private.
