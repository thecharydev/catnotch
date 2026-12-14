# 0061. Tasks Home tile and polished task list

**Date**: 2026-12-13
**Status**: Accepted

## Summary

Surfaces tasks on the Home row as a **Home tile** (`Tasks`) alongside `Companion`, `Now Playing`, and `AI Usage`, adds due-date labels (`Today`, `Tomorrow`, or month/day), and refines the Focus & tasks list UI. Issue #104.

## Requirements

- **AC-1** When Focus & tasks is enabled and the user has any open or completed tasks, the `Tasks` **Home tile** appears in the Home row (`HomeTile.tasks`).
- **AC-2** The `Tasks` **Home tile** shows the open task count, up to three open tasks with one-click completion, an `"All clear"` state once all open tasks are checked off, and opens Focus & tasks on tap.
- **AC-3** `TasksList` and `TaskRow` polish the quick-add input bar, circular checkboxes (`TaskCheckbox`), due-date badges (`StoreTask.dueLabel`), and inline completed tasks with a **Clear** button.

## Design

- `CatNotchCore/HomeTiles.swift`: `HomeTile.tasks`, updated `defaultOrder`, and `HomeTileOrder.visibleSet(showAvatar:deskEnabled:hasTasks:showMusic:hasTrack:usageAvailable:)`.
- `CatNotchCore/Tasks.swift`: `StoreTask.dueLabel(now:calendar:)` formatting `"Today"`, `"Tomorrow"`, or `"MMM d"`.
- `CatNotch/NotchBody.swift`: `TaskCheckbox`, updated `TaskRow` and `TasksList`, and `TasksTile` / `TasksTileRow`.
- `GLOSSARY.md`: updated **Home tile** definition to include `Tasks`.
