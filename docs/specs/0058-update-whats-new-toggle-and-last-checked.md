# 0058. Collapsed What's new toggle and last checked timestamp

**Date**: 2026-12-13
**Status**: Accepted

## Summary

Refines the Update section in Settings. Builds on [0054](0054-update-check-and-whats-new.md) and [0056](0056-update-flow-and-levels.md), replacing **Hidden update** (`dismissedUpdateVersion`) with an on-demand **What's new** show/hide toggle and adding a **Last checked** timestamp.

## Requirements

- **AC-1** When an update is available (`.available`, `.downloading`, `.installing`, `.installed`, or `.failed`), **What's new** release notes are collapsed by default in Settings.
- **AC-2** A compact row in the Update section shows the offered version, its **Update level** badge (`Critical`, `Bug fix`, or `Info`), and a toggle button labelled **What's new** when collapsed and **Hide** when expanded (available for all update levels).
- **AC-3** Expanding **What's new** shows only the release-note bullets (or GitHub fallback text) and **View on GitHub**, without duplicate `Update to X` / `Restart now` buttons.
- **AC-4** **Hide** only collapses the release-notes list in Settings; the Notch `arrow.up.circle.fill` indicator remains visible whenever an update is available or installed.
- **AC-5** After restarting into a newly installed version (`justUpdated == true`), Settings still opens once on **What's new** for that version.
- **AC-6** The Update section displays `"Last checked: <date/time>"` (or `"Last checked: Never"` when `lastUpdateCheck` is `nil`) under **Check automatically**, updated only on successful update checks.

## Design

- `CatNotchCore/Update.swift`: `UpdateSchedule.lastCheckedText(_:locale:calendar:)`; removed `dismissedUpdateVersion`, `UpdateLevel.canHide`, and `WhatsNew.isHidden`.
- `CatNotch/UpdateModel.swift`: `lastChecked`, `isWhatsNewExpanded`, `canToggleWhatsNew`, `toggleWhatsNew()`; `showNotchIndicator` is `hasUpdate || isInstalled`.
- `CatNotch/SettingsWindow.swift`: `lastCheckedText` caption under `Check automatically`, compact level + **What's new** / **Hide** row, and streamlined expanded notes.
