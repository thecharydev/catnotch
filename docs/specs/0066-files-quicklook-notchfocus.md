# 0066: Files QuickLook, Pinning, Auto-Cleanup, and NotchFocus

## Summary

Extends the Files & Screenshots page (`FilesViews.swift`, `Shelf.swift`, `Screenshots.swift`) with Finder-style selection, QuickLook preview, pinning, shelf reordering, age-based auto-cleanup, and panel keyboard focus management (`NotchFocus`).

## Behavior

- **Selection (`FileSelectionState`)**: Supports click, Cmd+click, Shift+click range, marquee selection, arrow-key navigation, `selectAll`, and `toggleSelectAll` (header button selects all or deselects all when everything is selected).
- **QuickLook (`QuickLookCoordinator`)**: Space opens/closes `QLPreviewPanel` for the selected or focused item(s) and supports Left/Right/Up/Down/Space/Escape inside the panel.
- **Shelf Pinning & Auto-Cleanup (`Shelf.swift`, `ShelfModel.swift`)**: Items can be pinned (kept at the front) and reordered; age-based auto-cleanup (`shelfAutoCleanupDays`) removes only expired unpinned entries from the store and never deletes original files.
- **Screenshots & Recordings (`Screenshots.swift`, `ScreenshotModel.swift`)**: Includes screen recordings (`.mov`/`.mp4`), clipboard monitoring (`clipboardScreenshotsEnabled`), and pinned-aware history limits (`screenshotHistoryLimit`).
- **NotchFocus (`NotchFocus.swift`)**: Tracks keyboard focus ownership for the notch panel and restores the previous active application when focus is released. Hovering takes the keyboard, but an alert card that appears or grows under a resting pointer does not, until the pointer moves (specs 0002 AC-3, 0005 AC-10, 0040 AC-1).
