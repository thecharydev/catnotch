# 0056. In-place update flow, levels, and Notch indicator

**Date**: 2026-12-06
**Status**: Accepted

## Summary

Fixes the update UX in Settings and the Notch. Builds on [0037](0037-update-restart-later.md) and [0054](0054-update-check-and-whats-new.md).

## Requirements

- **AC-1** Clicking **Update to X** in the top What's new card keeps the card and its release-note bullets visible in place through `.downloading`, `.installing`, `.installed` (**Restart now**), and `.failed` (**Try again**). No auto-scrolling.
- **AC-2** Both the top card and the bottom **Update** section show a determinate `ProgressView` bar and tabular percentage (`1%–100%`) when total size is known, an indeterminate `ProgressView` + `"Downloading…"` when unknown, an indeterminate `"Installing…"` while verifying and swapping, and a prominent **Restart now** button when installed.
- **AC-3** **What's new** shows an **Update level** badge (**Critical**, **Bug fix**, or **Info**), parsed from an optional `[critical]`, `[bug]`, or `[info]` marker in the Release body, falling back to **Bug fix** when any bullet has a `fix:`/`hotfix:` prefix and **Info** otherwise.
- **AC-4** **Bug fix** and **Info** updates show a **Hide** button in the top card. **Critical** updates omit **Hide**. Hiding records `dismissedUpdateVersion` in `CatNotchStore`, hiding the top card and the Notch indicator for that version until a newer Release arrives. The bottom **Update** section still offers **Update to X**.
- **AC-5** The Notch's `ViewSwitcher` replaces the orange dot on the gear with a dedicated `arrow.up.circle.fill` button next to the gear: `.orange` while `.available`, `.downloading`, or `.installing`, and `.green` when `.installed`. Clicking it opens Settings on General.

## Design

- `CatNotchCore/Update.swift`: `UpdateLevel` (`.critical`, `.bugFix`, `.info`), `ReleaseNotes.level(from:)`, `UpdateState.downloading(percent: Int?)`, `StoreData.dismissedUpdateVersion`, `WhatsNew.isHidden(version:level:dismissed:)`.
- `CatNotch/UpdateModel.swift`: `hide()`, `showIndicator`, `WhatsNewPage.level`, `DownloadProgress` handling `total <= 0` as `nil`.
- `CatNotch/SettingsWindow.swift`: in-place progress and `Restart now` in `whatsNewSection`, `UpdateLevel` badge, `Hide` button, and mirrored progress bar in `updateSection`.
- `CatNotch/NotchBody.swift`: `ViewSwitcher` `arrow.up.circle.fill` button.
