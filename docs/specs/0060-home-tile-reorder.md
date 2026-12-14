# 0060. Reorder Home tiles via Command-drag

**Date**: 2026-12-13
**Status**: Accepted

## Summary

Allows reordering **Home tiles** on the Home view by holding Command (`⌘`), clicking, and dragging a tile left or right, and persists the custom order in `CatNotchStore`. Issue #105.

## Requirements

- **AC-1** Holding `⌘` over the Home row highlights reorderable tiles and switches to open/closed grab cursors when more than one **Home tile** is visible.
- **AC-2** Dragging a tile horizontally while holding `⌘` swaps adjacent visible tiles smoothly across midpoints and clamps to the row bounds.
- **AC-3** Releasing persists the updated `homeOrder` in `CatNotchStore`, preserving slots of any currently hidden tiles.
- **AC-4** Pressing `Esc` (including `⌘+Esc` while hover-open) or closing the Notch mid-drag cancels the drag and restores the pre-drag order.

## Design

- `CatNotchCore/HomeTiles.swift`: `HomeTile`, `HomeTileOrder` (`normalize`, `visible`, `move`, `visibleSet`), `HomeTileDrag`, and `StoreData.homeOrder`.
- `CatNotch/NotchBody.swift`: `HomeTilesRow` drag state (`HomeTileDragState`), Command/Escape monitors using `kVK_Escape`, and `onDisappear` cleanup.
- `CatNotch/NotchController.swift` & `CatNotch/NotchPanel.swift`: `Cmd+Escape` hover hot key and `isDraggingHomeTile` routing so Esc cancels drag before closing the Notch.
