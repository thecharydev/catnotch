# CatNotch Privacy Policy

_Last updated: 29 September 2026_

CatNotch is a macOS app that shows a notch at the top of your screen. It has no account, no analytics, no advertising and no server of its own. This page explains what it reads, what it keeps, and what, if anything, leaves your Mac.

## What stays on your Mac

CatNotch reads the following from your computer to show them in the notch. None of it is sent anywhere.

- **Media playing**: the title, artist and artwork of what is playing, so you can see and control it.
- **Bluetooth**: the names and battery levels of connected Bluetooth devices.
- **Screenshots**: images in your Screenshots folder and clipboard image captures (copied locally into `~/Library/Application Support/CatNotch/Clipboard Captures`), so the notch can offer them to you. Moving a screenshot to the Trash only happens when you ask.
- **Your most used apps**, from Spotlight's launch count, for the apps tray.
- **AI agent prompts & sessions (optional)**: if you turn this on in Settings → AI & Agents, CatNotch listens on `127.0.0.1` only (this Mac, never the network) so Claude Code, Codex, or Antigravity can send approval requests or questions. A secret token in the hook stops anything else from using it. What is shown is held in memory until you answer or 60 seconds pass (30 seconds for Antigravity); it is never saved or sent anywhere. For the AI sessions tab, CatNotch reads local session metadata and files on this Mac to show session titles, status and current activity in memory. Turning prompts on adds hook entries to the corresponding app's config file (`~/.claude/settings.json` with a one-time backup, `~/.codex/hooks.json`, or Antigravity's `hooks.json`), and turning it off removes them.
- **Calendar & Reminders (macOS only, optional)**: after you click Allow in the Calendar or Reminders view, CatNotch reads the events in your Mac's Calendar app (title, time, calendar colour, and any Zoom, Meet or Teams link) and your due Reminders via EventKit. They stay in memory on your Mac, are never saved, logged or sent anywhere, and CatNotch never creates, changes or deletes an event or reminder. macOS only offers Calendar read and write together as one permission, so the prompt says full access; the promise that we only read is kept by the code. Turn it off any time in System Settings, Privacy & Security.

## What CatNotch saves

Your settings, tasks, reminders, focus history, the files you put on the Shelf (as file paths) and, if you choose one, your companion photo, are saved in a file on your Mac. Uninstalling CatNotch removes the app; you can delete this file at any time.

## What leaves your Mac

- **AI usage (optional)**: if you use Claude Code or Codex on the same Mac, CatNotch reads the sign-in those tools already keep and sends it only to their own providers, Anthropic (`api.anthropic.com`) and OpenAI (`chatgpt.com`), to fetch how much of your usage limit is used. Antigravity usage is read locally from its language server on `127.0.0.1` and never leaves your Mac. Nothing is sent anywhere else. You can turn AI usage off per provider in Settings.
- **Updates**: the version downloaded from GitHub checks GitHub Releases for new versions. As with any web request, GitHub can see your IP address.

Links you choose to open open in your web browser.

## Children

CatNotch does not knowingly collect any information from anyone, including children.

## Changes

If this policy changes, the new version will be published at this address with a new date.

## Contact

Questions or concerns: [open an issue on GitHub](https://github.com/thecharydev/catnotch/issues).
