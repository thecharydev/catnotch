# 0053. Clipboard screenshots

**Date**: 2026-12-03
**Status**: Accepted

## Summary

A screenshot saved to the clipboard (Control with the capture shortcut, or Save to Clipboard) writes no file, so the Screenshots card never showed it. Follows 0024 and 0049, which left it out of scope.

## Requirements

- **AC-1** Opening the Files view after a screenshot was copied to the clipboard shows it on the Screenshots card, newest first among the folder's screenshots. It drags out, opens and trashes like the others.
- **AC-2** Only a bare image counts: an image copied with a file URL, link, text or HTML (from Finder, a browser, a document) does not.
- **AC-3** What is on the clipboard at launch is not added. The same clipboard is not added twice.

## Design

- `Screenshots.isClipboardCapture(types:)` (Core): PNG or TIFF and none of file URL, URL, HTML, plain text, RTF.
- `ScreenshotModel.refresh()` checks `NSPasteboard.changeCount` (macOS sends no change event) and writes a new capture as `Clipboard <date>.png` in `~/Library/Application Support/CatNotch/Clipboard Screenshots`. `scan()` merges that folder with the save folder by creation date; copies past the 20 newest, or removed from the list, are deleted (0054).

## Out of scope

Picking up a clipboard capture while the Files view is already open, or more than the last one copied before it opens. A bare image copied from an image editor also counts (macOS marks no clipboard capture).
