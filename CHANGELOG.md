# Changelog

All notable changes to CatNotch. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow the project version (`MARKETING_VERSION`). Release assets and generated notes are on [Releases](https://github.com/thecharydev/catnotch/releases).

## [Unreleased]

### Fixed
- A failed install with an administrator password no longer removes the CatNotch that was already there.
- Files that could not be moved to the Trash stay on the Shelf (and screenshots stay pinned), with a message saying so.
- A failed update check no longer hides an update that was already found.
- Reordering the Shelf puts a file where the drop line shows, and pinned files stay in front.
- Settings opens on Updates & About after an update, and on AI & Agents from the AI sessions page.
- An alert card that appears under a resting pointer no longer takes the keyboard from the app you are typing in.
- The closed bar on external displays no longer shows a calendar event as "now" until it ends.
- Quitting during a focus session asks first from the dock button and Cmd+Q too, not only from Settings.
- Show All on the Files page is separate on each display.
- Right-clicking or Control-clicking a file or screenshot opens its menu again.
- First-run setup turns on every AI agent you tick, not only the first, and reports any that fail in Settings.
- The welcome cat glides into its Home tile before setup opens.
- With the Notch on several displays, an AI prompt no longer goes to a display where a full-screen app hides the Notch.
- Help text on the AI sessions page and in setup, and long places in Settings search, are no longer cut off.
- Settings no longer says there are no calendars when the Calendar page is only turned off.
- A connected headphone's name no longer runs behind the camera on the closed bar.
- Dragging a page out of the list in Settings puts the saved order back.

## [2.0.11] - 2026-12-13

### Added
- Reorderable Home tiles via Command-drag, and a Tasks Home tile with one-click completion and due-date labels.

### Changed
- Collapsed What's new in Settings behind an on-demand toggle and added a Last checked timestamp.

### Fixed
- Unified Notch close animations with flicker-free key handoff when answering a Request.
- Preserved unreadable and symlinked `~/.claude/settings.json` files when syncing hooks.
- Reset MediaRemote adapter retry count after healthy uptime.

## [2.0.10] - 2026-12-09

### Added
- Multi-select, Cmd-drag into apps, and "Show All" in the file Shelf.

### Changed
- Update flow UI and release levels, with hook-driven AI usage updates and escalating backoff.

### Fixed
- Now playing autoplay gap between tracks.
- Antigravity approval submission using `auto_approve`.
- Cancelled fetches no longer trigger AI usage backoff.

## [2.0.9] - 2026-12-05

### Added
- Hourly option for automatic update checks.

### Changed
- Replaced the expanded Screenshots back button with a single expand/minimize toggle in the card header.

### Fixed
- Sidebar GitHub link spacing and Cmd-drag of screenshots into copy-only apps.

## [2.0.8] - 2026-12-05

### Added
- CatNotch checks for updates by itself and shows what's new after an update.
- A "Check automatically" setting in Update: Daily, Weekly, Monthly or Never.
- The Screenshots card shows clipboard captures and every screenshot, with select, remove and Show All.

## [2.0.7] - 2026-12-03

### Changed
- Antigravity usage also reads from the Antigravity IDE, not just the app.
- While Antigravity is closed, its usage card keeps the last reading and says how old it is ("as of 2h ago").
- The first ring of each usage group takes the companion's colour, so a week-only plan's week ring does too.

### Fixed
- Antigravity sessions are no longer checked while Antigravity is switched off.

## [2.0.6] - 2026-12-02

### Added
- Codex sessions show on the AI sessions page with what Codex is doing, and the notch opens with "<title> finished" when one finishes.
- Codex approvals and Plan-mode questions come to the notch; a question card opens the session in Codex to answer it.
- Antigravity usage shows on Home as activity rings per model group.
- Antigravity approvals come to the notch, with Approve once and Decline.

### Changed
- Settings' AI page is grouped by app: Claude, Antigravity and Codex, each with its usage, its prompts and a sound.
- Each app's sound plays only when it finishes, not when an approval arrives.
- Turning prompts on or off for an app asks first and names the file CatNotch will change. Codex asks you to trust its new hooks once.

### Fixed
- Screenshots show from any save folder, and the Files card offers Allow Access when macOS blocks the folder.

## [2.0.5] - 2026-11-26

### Added
- The clock shows battery levels for connected Bluetooth devices that report them.
- AI usage has a reload button, refresh status, and per-provider visibility settings.
- MIT license, contributing guide, code of conduct, security policy, issue and pull request templates.
- CodeQL analysis and Dependabot updates for GitHub Actions.

### Changed
- The clock drops the microphone and camera indicators, and the notch drops its top rim line.
- GitHub Actions are pinned to commit SHAs, and the release workflow only gets write access in its release job.

### Fixed
- The calendar hides the TODAY button when today is already selected.

## [2.0.4] - 2026-11-12

### Added
- Claude sessions are named by their title (Claude's own title, else the start of your first message, else the folder), and each row shows the tool Claude is running, such as `Bash: swift test`.
- The state of a session is a small animation instead of a word: a spinner while working, a squeezing dot while compacting, a slow amber pulse while waiting, a checkmark when done. Reduce Motion shows it still.
- The notch opens briefly with "<title> finished" when a session finishes. The sound plays then, not for a new question.

### Changed
- AI usage refreshes when the notch opens.
- The sound picker in Settings is "Sound when Claude finishes".

### Fixed
- A question or permission you answer in the terminal or VS Code now leaves the notch.

## [2.0.3] - 2026-11-12

### Added
- An update now installs first and stops at "installed", and a Restart now button restarts into the new version when you choose.

### Fixed
- The notch no longer stays hidden on other desktops after leaving a fullscreen app, and it hides over fullscreen apps that split their window in two, such as Ghostty.

## [2.0.0] - 2026-11-09

The native rewrite, and the Bridge release: it keeps the old `CatNotch-VERSION-universal-mac.zip` and `latest-mac.yml` names so installed 1.0.x apps can update to it.

### Changed
- CatNotch is now a native Swift and SwiftUI app. Electron is removed. See [ADR 0001](docs/adr/0001-rewrite-as-native-macos-app.md).
- Requires Apple silicon and macOS 14 or newer. Intel Macs and macOS 13 stay on 1.0.x.
- The first launch imports your DeskNotch settings once. macOS asks for permissions again once, because the app was renamed.

### Added
- A native notch panel per display with hover to open and click-through elsewhere, Default and Glass styles, and display rules.
- Focus timer, tasks, now playing, file shelf with screenshots, calendar and reminders, AI usage rings, system glance tiles, the cat companion and other characters.
- Claude Code on the notch: permission popups, questions, a session list and chat.
- In-app update from Settings.

## [1.0.8] - 2026-11-03

### Added
- Update CatNotch from Settings.

## [1.0.7] - 2026-11-02

### Removed
- Windows support. CatNotch is macOS only.

## [1.0.6] - 2026-10-31

### Added
- Renamed from DeskNotch to CatNotch, with a cat icon and a macOS release flow.
- Tests for the Claude hook server, and a CI test workflow.

### Fixed
- Hover behaviour on the notch.
- The macOS release no longer publishes through electron-builder.

[Unreleased]: https://github.com/thecharydev/catnotch/compare/2.0.0...HEAD
[2.0.0]: https://github.com/thecharydev/catnotch/compare/1.0.8...2.0.0
[1.0.8]: https://github.com/thecharydev/catnotch/compare/1.0.7...1.0.8
[1.0.7]: https://github.com/thecharydev/catnotch/compare/1.0.6...1.0.7
[1.0.6]: https://github.com/thecharydev/catnotch/releases/tag/1.0.6
