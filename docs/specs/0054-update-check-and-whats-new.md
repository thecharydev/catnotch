# 0054. Automatic update check and What's new

**Date**: 2026-12-04
**Status**: Accepted

## Summary

Issue #84. CatNotch looks for a new Release by itself and tells the user what is in it, so people do not stay on old versions. Builds on [0028](0028-native-in-app-update.md) and [0037](0037-update-restart-later.md). Checking still never installs: the Update button is the only way in. It changes two lines of those specs: automatic checks are no longer out of scope (0028), and the Notch now shows a dot on the gear (0037 said "the Notch shows nothing").

## Requirements

- **AC-1** A Release build checks about 10 s after launch if the last check is a day old (or there is none), then whenever a day has passed while it runs. The time of the last check is kept in the store. Debug builds never check by themselves.
- **AC-2** A failed automatic check shows nothing and is tried again at the next hourly wake-up. A manual check still reports "Could not check for updates".
- **AC-3** While a newer version is known and not installed, the gear on the open Notch carries a dot. The closed Notch stays quiet.
- **AC-4** Settings shows a **What's new** section at the top of General for that version: its short note titles, **Update to X** (while it can be installed) and **View on GitHub**.
- **AC-5** Note titles come from the Release body (`/releases/tags/<version>`): one per bullet, without the `by @x in <url>` tail or a `type(scope):` prefix, with `chore` and `docs` lines skipped. Only the latest Release is shown; **View on GitHub** opens its Release page.
- **AC-6** If the notes cannot be fetched, the section says the notes are on GitHub and **View on GitHub** opens the Releases page. The update is still offered.
- **AC-7** After a restart into a newer version, Settings opens once on What's new for the running version. The newest version shown is kept in the store. A launch with nothing kept (a fresh install) records the running version and shows nothing.
- **AC-8** The foot of the Settings sidebar has a GitHub mark and "GitHub", opening the repo, in every section.

## Design

- `CatNotchCore/Update.swift`: `UpdateSchedule.isDue`, `ReleaseNotes.titles(from:)`, `WhatsNew.shouldShow(seen:running:)`, and `StoreData.lastUpdateCheck` and `.seenVersion` (settings keys of the same names). Tests in `UpdateTests.swift`.
- `UpdateModel`: takes the store; `check(quiet:)`, `startAutomatic()` (hourly wake-ups asking `UpdateSchedule`), `showWhatsNewIfUpdated()`, `hasUpdate`, `whatsNew`.
- The Notch's gear dot is `ViewSwitcher.updateAvailable`; the section and the sidebar link are in `SettingsWindow.swift`; the mark is the `GitHubMark` template vector.

## Out of scope

Notes for versions skipped on the way (the Releases page lists them), a dot on the closed Notch, notes written by hand (the body is GitHub's generated list), a separate What's new window. The network calls, the dot and the Settings section are checked by hand.
