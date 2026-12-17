# CatNotch
<img src="docs/images/notch-glance.png" alt="CatNotch open on Glance, showing the cat companion, now playing and AI usage" width="100%">


**The notch for macOS.**

[![Tests](https://github.com/thecharydev/catnotch/actions/workflows/test-macos.yml/badge.svg)](https://github.com/thecharydev/catnotch/actions/workflows/test-macos.yml) [![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE) ![macOS 14+](https://img.shields.io/badge/macOS-14%2B-lightgrey?logo=apple) ![Apple silicon](https://img.shields.io/badge/Apple%20silicon-only-lightgrey)

[![Download for macOS](https://img.shields.io/github/v/release/thecharydev/catnotch?label=Download%20for%20macOS&logo=apple&style=for-the-badge)](https://github.com/thecharydev/catnotch/releases/latest/download/CatNotch.dmg)

> **macOS says "CatNotch Not Opened"?** The build is not notarized, so the first open is blocked. Click **Done** (not Move to Bin), then open **System Settings, Privacy and Security** and click **Open Anyway**, or run `xattr -cr /Applications/CatNotch.app` in Terminal. [Full steps](#catnotch-not-opened).

[Website](https://catnotch.pages.dev) · [Install steps](#install).

CatNotch sits at the top centre of your screen as a slim bar. Hover it, and it opens into your music, a focus timer with a small companion, your tasks, calendar, reminders, a shelf for files and screenshots, your AI usage, AI session prompts and your most-used apps. Move away, and it folds back out of your way.

> **Beta.** CatNotch is in public testing. Things may break; [feedback](#feedback) is very welcome.

**Desk**: a focus timer beside your tasks.

<img src="docs/images/notch-desk.png" alt="Desk: focus timer and tasks" width="80%">

**Shelf**: drop files on the notch to park them.

<img src="docs/images/notch-shelf.png" alt="Shelf: dropped files and screenshots" width="85%">

---

## Highlights

### A notch that is always useful, even closed
- **Now playing**: album art and a live pulse while anything plays (and stays visible while paused for up to 30 minutes), from Spotify to a YouTube tab.
- **Focus countdown**: a tiny ring and the time left while a session runs.
- **Clock**: 12-hour time whenever nothing else needs the space.
- **Headphones**: a brief indicator in the left wing when headphones connect.

### Six views, one hover away
- **Home**: up to three tiles: your companion with a live clock (and connected Bluetooth device battery), now playing with controls and scrubber, and AI usage (Claude, Codex and Antigravity limits as rotating dotted orbs or Activity Rings), plus a next-event line when Calendar is allowed.
- **Focus & tasks**: a focus timer beside your whole task list.
- **Calendar**: a full month grid with Today & Tomorrow or selected-day events, inline tasks, and one-click **Join** for Zoom, Meet and Teams links. Birthdays get a cake icon and holidays or festivals from a read-only calendar get a flag, listed first under "Special days".
- **Reminders**: read-only view of your Mac's Reminders app (Overdue, Today, Later).
- **Files**: drop files anywhere on the notch to park them on the Shelf, with thumbnails; drag them back out, or use the **Screenshots** card (including clipboard captures) with multi-select, drag-out and Show All grid view.
- **AI sessions**: lists live Claude Code, Codex and Antigravity sessions on your Mac with their activity, state glyph, window focus and archive controls.

### A companion with a job
- **Ten characters**: Ghost (default), Catppuccin cat, Claude Code, six other bots, or your own photo.
- **Live clock & day wave**: click the companion tile to unfold the day's daylight wave.
- **Focus timer**: preset lengths from 1 to 60 minutes (`1, 2, 5, 10, 15, 20, 25, 30, 45, 60`).
- **It reacts**: tracks your pointer, reacts to music, tasks and timer changes, and sleeps at night (23:00–06:00) when enabled in Settings.

### AI agents on the notch (Claude Code, Codex & Antigravity)
- **Permission & approval popups**: when Claude Code (in the terminal or VS Code), Codex, or Antigravity needs approval or asks a question, a slim strip peeks open at the top of the notch with the project, provider badge, command and native controls (**Allow** / **Always** / **Deny** or **Approve once** / **Decline**, plus **Ask in terminal** / **Answer in Codex** / **Answer in Antigravity**). Hovering a permission expands the command; hovering a Claude question opens a multi-option card with custom input.
- **Safe by default**: takes keyboard focus only when you click the answer box, waits 60 seconds (30 seconds for Antigravity) while pausing on hover or typing, then hands the prompt back to the agent. If CatNotch is closed, the agent asks as usual.
- **Setup**: **Settings → AI apps** (Claude, Antigravity and Codex). Turning prompts on or off asks first and shows which hook config file CatNotch will change (saving a backup for `~/.claude/settings.json` the first time). Each app also has its own usage toggle and completion sound, and **AI sessions** shows a brief `<title> finished` banner when a session ends its turn.

### Your calendar & reminders on the notch
- **Private**: asks first (only when you click **Allow**), reads only via EventKit, and keeps nothing. Switch single calendars off in **Settings → Calendar**.

### Your apps, your way
- **Apps tray**: your top two most-used apps (via Spotlight), one tap to open beside the open notch.

### Looks that fit your desktop
- **Three styles**: **Black** (solid hardware blend), **Transparent** (tinted), and **Glass** (smoked live blur of whatever is behind it), with three Catppuccin flavours (**Mocha**, **Macchiato**, **Frappé**), custom background, accent rim, opacity and optional ambient music glow.
- **Your layout**: hide any Notch pages you don't use in **Settings → General → Notch pages**, and choose which displays show the notch.
- **Keyboard navigation**: `Cmd+Option+.` toggles the notch, `Cmd+Option+,` opens Settings, Left/Right arrows switch pages, `Esc` closes the notch, and arrow keys navigate days in Calendar.
- **Settings that read like System Settings**: one section at a time, every option explained in a line.

---

## Install

Requires macOS 14 (Sonoma) or newer on Apple silicon. On a MacBook with a notch, CatNotch wraps the real notch. On any other screen it shows a slim pill instead.

### Homebrew (recommended)

```sh
brew install --cask thecharydev/tap/catnotch
```

To upgrade or uninstall later:

```sh
brew upgrade --cask catnotch
brew uninstall --cask catnotch          # add --zap to also remove app data
```

### Direct DMG download

[![Download for macOS](https://img.shields.io/github/v/release/thecharydev/catnotch?label=Download%20for%20macOS&logo=apple&style=for-the-badge)](https://github.com/thecharydev/catnotch/releases/latest/download/CatNotch.dmg)

1. Download [**CatNotch.dmg**](https://github.com/thecharydev/catnotch/releases/latest/download/CatNotch.dmg) (Apple silicon). Older versions are on [Releases](https://github.com/thecharydev/catnotch/releases).
2. Open it and drag CatNotch to Applications.
3. Open CatNotch. macOS will block the first launch (see below).

### "CatNotch Not Opened"

The build is not notarized (that needs a paid Apple account), so the first open shows:

> "CatNotch" Not Opened. Apple could not verify "CatNotch" is free of malware that may harm your Mac or compromise your privacy.

Do not click **Move to Bin**. Click **Done**, then fix it either way:

- **Settings:** open **System Settings, Privacy and Security**, scroll down and click **Open Anyway** next to CatNotch, then confirm.
- **Terminal:** if there is no Open Anyway button, run this once and open the app again:

  ```sh
  xattr -cr /Applications/CatNotch.app
  ```

You only need to do this once per downloaded version.

Settings tells you when a newer version is out. Press Update there and CatNotch downloads it, replaces itself and restarts. Nothing updates until you press it.

**Coming from 1.0.x?** 2.0 is a native rewrite. CatNotch imports your old DeskNotch settings once on first launch, and the Update button in 1.0.x finds it. It needs Apple silicon and macOS 14 or newer.

**Permissions**, each asked only when its feature needs it:
- **Location**: to show the Wi-Fi network name. Say no and you get a plain "Wi-Fi" moment.
- **Calendar** and **Reminders**: only when you open the calendar or reminders view. CatNotch only reads them. Say no and those views stay empty.
- **Keychain**: only after you agree to AI usage, so CatNotch can read the Claude Code sign in.

macOS ties these approvals to the app's signature, which changes with every build. After an update you may be asked again.

## Build from source

Requires Xcode 26 or newer and `cmake` (`brew install cmake`, for the now playing adapter).

```bash
macos/scripts/build-adapter.sh      # build the now playing adapter (once, or when it changes)
open macos/CatNotch.xcodeproj       # run the CatNotch scheme
xcodebuild test -project macos/CatNotch.xcodeproj -scheme CatNotch -destination 'platform=macOS'
```

## Privacy

Everything stays on your computer. Media, Bluetooth, screenshots and app usage are read from your system locally and never leave it. AI usage is read with the logins Claude Code and Codex already keep on your machine (and locally from Antigravity on `127.0.0.1`), and those tokens are sent only to their own providers (Anthropic and OpenAI).

## Known limits (beta)

- **Apple silicon and macOS 14 or newer only.** Intel Macs and macOS 13 stay on 1.0.x, which will not update to 2.0.
- **AI usage** appears only if you use Claude Code, Codex or Antigravity on the same Mac.
- Most-used apps rely on Spotlight (`mdls`). If Spotlight indexing is switched off, the apps tray stays empty.
- Now playing uses a private Apple interface that Apple can change in a future macOS release.

## How it works

CatNotch is one native Swift app with no third-party packages (under `macos/`, with `linux/` and `shared/` reserved for future Linux support and shared resources).

- **One panel per display.** `NotchController` and `NotchPanel` make a transparent, always on top panel for each screen. `NotchHover` decides when the pointer is over the notch, so everywhere else clicks go through.
- **Logic in `CatNotchCore`, wiring in `CatNotch`.** `macos/CatNotchCore/` is a library of pure, tested logic (focus timer, tasks, layout, hover, Claude hooks and sessions, update). `macos/CatNotch/` holds the AppKit window code, SwiftUI views and the `*Model.swift` models that connect Core to the system.
- **One JSON store.** Settings and data live in `catnotch-store.json` in `~/Library/Application Support/CatNotch`. An unreadable store is moved aside, never overwritten.
- **Claude Code hooks.** A small local server receives Claude Code's permission and question hooks, and CatNotch keeps its own entries in `~/.claude/settings.json` in sync with the server's port.
- **Now playing** goes through a vendored [MediaRemote adapter](macos/vendor/mediaremote-adapter) (BSD-3).

Design decisions are in [`docs/adr/`](docs/adr), per-feature build specs in [`docs/specs/`](docs/specs), and the vocabulary in [`GLOSSARY.md`](GLOSSARY.md).

## Roadmap

Ideas and votes are welcome in [issues](https://github.com/thecharydev/catnotch/issues). See also the [changelog](CHANGELOG.md).

## Contributing

Bug reports, fixes, tests and docs are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md) for the setup, branch and commit rules, and how to run the tests. Everyone taking part is expected to follow the [Code of Conduct](CODE_OF_CONDUCT.md).

## Feedback

Found a bug or have an idea? [Open an issue](https://github.com/thecharydev/catnotch/issues/new/choose) with what you did, what happened, and a screenshot if something looked off.

## Security

Please report vulnerabilities privately, not in a public issue. See [SECURITY.md](SECURITY.md).

## License

[MIT](LICENSE). The vendored MediaRemote adapter in `macos/vendor/mediaremote-adapter/` is BSD 3-Clause, with its own [license](macos/vendor/mediaremote-adapter/LICENSE).

## Credits

CatNotch is built on [DeskNotch](https://github.com/yashsrivasta7a/deskNotch) by Yash Srivastava (yashsrivasta7a.in), and is developed further by Chary ([thecharydev](https://github.com/thecharydev)).

The notch themes (Mocha, Macchiato, Frappé) use the [Catppuccin](https://github.com/catppuccin/catppuccin) colour palette, and the cat companion is our own drawing of the Catppuccin mascot. Catppuccin is MIT licensed, Copyright (c) 2021 Catppuccin. CatNotch is an independent app and is not affiliated with or endorsed by Catppuccin.

---

Copyright © 2026 Chary · App ID `com.thecharydev.catnotch`. Based on DeskNotch, Copyright © Yash Srivastava.
