# 0054. Screenshots card: show all, select, remove

**Date**: 2026-12-04
**Status**: Accepted

## Summary

Issue #85. The Screenshots card showed only the 6 newest captures, one at a time. It now shows every screenshot and handles them in bulk. Follows 0024, 0049 and 0053. Terms: Screenshots card, Clipboard capture, Remove (`GLOSSARY.md`).

## Requirements

- **AC-1** The card lists every screenshot in the save folder and every Clipboard capture, newest first, in the scrolling row. Only the 20 newest Clipboard captures are kept; older copies are deleted.
- **AC-2** Select All selects every screenshot. Command-click toggles one. A plain click still opens the file.
- **AC-3** A drag from empty space on the row draws a box; every tile it touches is selected. A click on empty space clears the selection, as do closing the Notch (Escape included) and leaving the Files view.
- **AC-4** Dragging a selected tile drags every selected file; dragging any other tile drags only it. A plain drag copies, as before.
- **AC-5** Remove All (Remove N with a selection) takes the screenshots off the card, with no confirm. The user's files are untouched. A removed Clipboard capture is deleted, CatNotch's copy being the only one.
- **AC-6** A drag with Command held lets the destination move the files (Finder does). After any accepted drop the dragged screenshots are removed from the card. CatNotch itself never moves or deletes the user's files.
- **AC-7** A removed screenshot whose file is gone is forgotten, so the removed list does not grow forever.

## Design

- Core: `Screenshots.newest(in:limit:isCapture:)` has no limit by default and no 40 image cap. `Screenshots.keepNewest(in:count:)` deletes the older Clipboard captures. `Screenshots.touched(by:frames:)` is the box hit test.
- `ScreenshotModel.remove(_:)` replaces `hide(_:)`. A Clipboard capture is hidden at once and deleted 30 seconds later, as an app it was just dropped on may still be reading it.
- `FilesViews.swift`: `ScreenshotDrag`, an `NSDraggingSource` started from a SwiftUI drag gesture (`NSApp.currentEvent`), since SwiftUI's `.onDrag` carries one file and never reports the drop. Its mask is copy, or copy and move with Command. The selection lives in the card's `@State`.
- The per tile ✕, Remove from List and Move to Trash are unchanged.

## Out of scope

Auto-scroll while drawing the box, Shift-click ranges, adding to a selection with a Command box, an undo for Remove, a bulk Move to Trash. Drag, drop and the box are platform behaviour, checked by hand.
