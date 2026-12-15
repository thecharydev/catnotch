# 0063. Page switch transition

**Date**: 2026-12-14
**Status**: Accepted

## Summary

Replaces the non-directional **Page** swap with a crisp directional horizontal slide while the **Notch** is open, keeps **Request** and **Finished alert** banners steady across **Page** changes, preserves top-anchored unfolding when opening from closed, honors `accessibilityReduceMotion`, and animates the **Dock** Lock toggle.

## Requirements

- **AC-1** Switching between **Pages** (`Home`, `Focus & tasks`, `Calendar`, `Reminders`, `Files`, `AI sessions`) while the **Notch** is already open uses a directional horizontal slide matching **Dock** order: advancing forward slides left (incoming from `+32pt`, outgoing toward `-26pt`), and moving backward reverses it.
- **AC-2** The incoming **Page** glides in (`notchPageSpring` / `.smooth` with subtle `0.96` scale and opacity) while the outgoing **Page** nudges away and fades out quickly (~`0.15s`) so differently sized **Pages** do not collide mid-transition. The **Notch** frame resizes simultaneously using `notchPageSpring`.
- **AC-3** Opening the **Notch** from closed keeps the top-anchored unfold (`0.8×` scale from `.top` + opacity); closing keeps spec `0059` unchanged.
- **AC-4** A visible **Request** (`ClaudeStrip`) or **Finished alert** (`ClaudeFinishedBanner`) stays pinned at the top of the **Notch** across **Page** changes instead of tearing down and re-animating.
- **AC-5** All **Page** triggers use the animated transition consistently: **Dock** clicks, Left/Right arrow keys, tapping the Tasks **Home tile**, file drag/drop, and Settings fallback when disabling the active **Page**.
- **AC-6** When `accessibilityReduceMotion` is enabled, **Page** switches and opening fall back to a subtle opacity crossfade with no slide or scale.
- **AC-7** The **Dock** Lock toggle (`locked`) animates its active circle with a snappy spring.

## Design

- `CatNotchCore/NotchLayout.swift`: `NotchLayout.PageTransition` (`unfold`, `slide(PageDirection)`, `crossfade`) and `NotchLayout.pageTransition(isOpen:wasOpen:from:to:reduceMotion:)`, tested in `CatNotchCoreTests/NotchLayoutTests.swift`.
- `CatNotch/NotchBody.swift`: separates `ClaudeStrip`/`ClaudeFinishedBanner` from the `.id(model.page)` container in `NotchView`, records `pageDirection` in `NotchModel.page.willSet` via `NotchLayout.pageTransition`, uses `notchOpenTransition(reduceMotion:)` and `notchSwitchTransition(reduceMotion:direction:)` (`PageSlideTransition`), and animates `locked` in `ViewSwitcher`.
- `CatNotch/NotchPanel.swift`: wraps the Settings fallback `model.page = .home` in `withAnimation(notchPageSpring)`.
- `GLOSSARY.md`: defines **Page**, **Dock**, and **Settings section**.
