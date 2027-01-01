# 0055. Screenshots: Show All and icon buttons

**Date**: 2026-12-04
**Status**: Accepted

## Summary

Issue #85 follow-up. The Screenshots card is 216pt wide, about 2.5 tiles, so picking among many was slow. The header buttons were also text. Follows 0054.

## Requirements

- **AC-1** The card header has round icon buttons, no text: Select All, Remove (the trash; Remove N while some are selected, with the count beside the icons) and Show All. Each says what it does as a tooltip and to VoiceOver.
- **AC-2** Show All hides the shelf and gives the card the whole page as a grid of tiles scrolling up and down; the Notch grows taller to fit (`NotchLayout.screenshotsContent`). A back arrow in the header returns to the shelf and the small card.
- **AC-3** Selecting, the selection box (now two dimensional), drag out, Command-drag and Remove work as in 0054, and the selection survives Show All and back.
- **AC-4** Closing the Notch or leaving the Files page returns it to the shelf.

## Design

- `NotchModel.screenshotsShowAll` (per display, see 0065). `NotchBody.pageContent` sizes the Files page from it; `FilesPage` drops the shelf and keeps the one `ScreenshotsCard` in place, so its selection is not lost.
- `ScreenshotsCard` lays tiles out as a `LazyHStack` row, or a `LazyVGrid` of 74pt tiles when expanded; both share the selection box.

## Out of scope

Escape for back (it closes the Notch), a box that scrolls the grid. The grid, the Notch growing and the icons are platform behaviour, checked by hand.
