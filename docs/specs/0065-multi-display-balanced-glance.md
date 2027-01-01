# 0065 — External Monitor Balanced Glance & Independent Multi-Display Interaction

**Status**: In Progress  
**Date**: 2026-12-22  
**Branch**: `feat/multi-display-balanced-glance`

---

## 1. Problem Statement & Root Causes

### 1.1 Empty External Monitor Notch
On MacBooks with a physical camera cutout (`screen.safeAreaInsets.top > 0`), `NotchSize.closedWithWings` wraps the hardware notch with dynamic `30–64pt` wings. On external monitors without a physical notch (`cutout == 0`), `NotchSize` falls back to a fixed `240×30pt` pill with `20pt` horizontal insets (`200pt` usable interior) and only left/right edge slots. Headphones or Focus evict the companion, Music evicts the clock, and AI working/pending, Calendar, and Files have no collapsed representation.

### 1.2 Synchronized Multi-Display Expansion & Focus Bugs
1. **Shared `ClaudeModel` broadcast**: `NotchController` broadcasts `claude.onWaitingChange` to every `NotchPanel.update()`. Every panel reads `!claude.requests.isEmpty || claude.finished != nil` and sets `peeking = true`, `model.peek = true`, and `model.isOpen = true` simultaneously on all displays.
2. **Shared UI-local state on singletons**:
   - `ClaudeModel.open`, `ClaudeModel.shut`, and `ClaudeModel.finishedHeld` are global, so hovering or collapsing a request card on one display mutates all displays.
   - `ShelfModel.showAll`, `ShelfModel.selection`, `ScreenshotModel.showAll`, `ScreenshotModel.selection`, and `ScreenshotModel.statusMessage` are global, so toggling "Show all" or closing one panel mutates other displays' `Files` page.
   - `NotchPanel` observes `NSMenu.didBeginTrackingNotification` with `object: nil` and sets `isTrackingMenu = true` on all open panels.
   - `FileDrag.shared.isDragging` is global, pinning all open panels during an outgoing drag from one display.
3. **Keyboard focus & `previousFrontApp` races**:
   - `previousFrontApp` is stored per `NotchPanel` instead of globally in `NotchController`. Moving the cursor from Display A to Display B causes Panel B to see `CatNotch` as frontmost (`previousFrontApp = nil`), while Panel A's release activates the old app and steals focus from Panel B.
   - `acquireKeyboard()` calls `NSApp.activate()` on mere hover, stealing focus from `SettingsWindow` or surfacing other CatNotch windows.
   - `TrackedHostingView` and `FilesViews` call `makeKey()` directly, bypassing `NotchFocusState`.
4. **Lost drafts & lifecycle leaks**:
   - `ClaudeStrip` stores `step`, `picked`, and `typed` in SwiftUI `@State` per panel, losing partially typed responses when switching displays.
   - `NotchPanel` leaks `NotificationCenter` block observers on display disconnect and does not cancel `shrink` / `leaveTimer` / `settleTimer` on teardown.
   - `NotchController` lacks a `.leftMouseUp` monitor to clear stale `model.fileDrag` and lacks sleep/wake handling for `ClaudeHooks`.

---

## 2. Proposed Architecture

**Principle:** *Synchronized information, independent presentation, exclusive interaction.*

### 2.1 State Ownership Matrix

| State | Owner | Scope | Notes |
|---|---|---|---|
| Agent sessions, requests, finished queue, sound playback, hook server | `ClaudeModel` / `ClaudeHooks` | Shared (Global) | Single source of truth; sound plays once per event |
| Agent request response drafts (`step`, `picked`, `typed`) | `ClaudeModel.drafts[requestID]` | Shared (Global) | Preserved when moving cursor across displays |
| Media playback (`NowPlayingModel`), Focus (`FocusModel`), Tasks (`TaskModel`), Calendar/Reminders (`AgendaModel`), AI Usage (`UsageModel`), Shelf entries (`ShelfModel.entries`), Screenshots (`ScreenshotModel.items`), `CatNotchStore` | App-level models | Shared (Global) | Synchronized data across all displays |
| Hover state, `isOpen`, `peek`, `locked`, `page`, `pageDirection`, scroll position, `wing`, `cutout`, `fileDrag`, `taskDraft`, `activeFilesSection`, `filesGridColumns`, `calendarMonth`/`Day`/`dayOpen`, `shrink`/`leave`/`settle` timers | `NotchModel` & `NotchPanel` | Per-Display | Strictly isolated per display |
| `claudeOpen`, `claudeShut`, `shelfShowAll`, `screenshotsShowAll`, `shelfSelection`, `screenshotsSelection`, `filesStatusMessage` | `NotchModel` | Per-Display | Migrated from `ClaudeModel`, `ShelfModel`, `ScreenshotModel` |
| `finishedHeld` | `ClaudeModel` (keyed by `displayID`) | Per-Display ref-counted | Only releases timer when no display is holding |
| Active interactive display (`activeDisplayID`), peeking display (`peekingDisplayID`), `previousFrontApp`, keyboard ownership transfer, `keyHandoffPanel` | `MultiDisplayCoordinator` (Core) + `NotchController` (App) | Globally Exclusive | Single owner at a time; deterministic transfer & restoration |
| `FileDrag.sourceDisplayID` | `FileDrag.shared` | Per-Drag | Only pins the originating display |

### 2.2 Display Interaction State Machine (`MultiDisplayCoordinator`)

`MultiDisplayCoordinator` (in `CatNotchCore`) is a pure, testable state machine managing:
- `activeDisplayID: CGDirectDisplayID?` — the single display holding keyboard/interactive focus.
- `peekingDisplayID: CGDirectDisplayID?` — the single display eligible to auto-expand for `claude.requests` or `claude.finished` when `agentNotificationDisplay == .activeDisplay`.
  - Resolution order for `peekingDisplayID`:
    1. Existing `peekingDisplayID` if still connected and valid
    2. `activeDisplayID` (if any)
    3. Display currently containing the cursor
    4. Primary display (`NSScreen.screens.first`)
    5. First target display
  - Other enabled displays remain collapsed and show the Balanced Glance / compact **pending request indicator** instead of expanding.
- **Cursor Transfer & Focus Restoration**:
  - `NotchController.pointerMoved` evaluates all panels' hover/drag states first, then reconciles keyboard ownership in one pass:
    1. If a panel newly wants focus (`wantsFocus == true`), transfer `activeDisplayID` to that panel **without** restoring `previousFrontApp` (preserving the original external app across CatNotch display hops).
    2. Only capture `previousFrontApp` when transitioning from `activeDisplayID == nil` to `activeDisplayID != nil` and `frontmostApplication != CatNotch`.
    3. Only restore `previousFrontApp` when transitioning from `activeDisplayID != nil` to `activeDisplayID == nil` (and no CatNotch auxiliary window like `SettingsWindow` is key).
    4. Never call `NSApp.activate()` if `SettingsWindow` or another non-panel CatNotch window is already key unless the user explicitly clicks/hovers the Notch to interact; never capture unrelated keyboard input while `activeDisplayID == nil`.

---

## 3. Balanced Glance Design (External Displays, `cutout == 0`)

### 3.1 Dimensions & Scaling
- **MacBook (`cutout > 0`)**: Unchanged. Preserves hardware cutout bleed, dynamic wings (`30–64pt`), and `8pt` closed inset.
- **External Display (`cutout == 0`)**:
  - **Balanced Glance (default)**:
    - Configured width: `350–420pt` (default `380pt`).
    - Available-space clamp: `min(configuredWidth, max(240, floor(screenWidth * 0.34)))`.
    - Menu-bar clearance height: `menuBarHeight = max(24, screen.frame.maxY - screen.visibleFrame.maxY)`; bar height = `min(32, max(26, menuBarHeight + 4))`.
    - Horizontal inset: `14pt` (`NotchLayout.closedInsetBalanced`).
  - **Compact Pill (legacy option)**: `240×30pt` with `20pt` inset.

### 3.2 Three-Zone Layout (`BalancedGlanceBar`)

```text
╭──────────────────────────────────────────────────────────────────╮
│  [LEFT: Companion]     [CENTER: Contextual Activity]    [RIGHT]  │
╰──────────────────────────────────────────────────────────────────╯
```

- **Left Zone (Persistent Companion)**:
  - `CompanionStill` or `ClosedPhoto` (`20×20`) when `closedCompanion == true`. Never evicted by Headphones or Focus.
  - Shows a `5pt` accent/amber status dot on the bottom-right corner when an AI request is pending or AI is working.
- **Center Zone (Priority-Ordered Contextual Activity, Enabled-Only)**:
  1. **AI Approval / Question** (`!claude.requests.isEmpty`): Provider icon + concise label (e.g. `"Claude · Allow Bash?"` or `"Codex · Question"`) + count badge if `> 1`. Highlighted with accent/amber tint.
  2. **Headphones Connected** (`system.headphones != nil`): `headphones` SF Symbol + device name.
  3. **AI Working** (`claude.sessions` with `.working`): Subtle animated progress dot/arc + `"<Provider> · <Title>"` or `"<N> agents working"`.
  4. **Focus Timer** (`focus.phase == .running || .paused`): `FocusRing` (`12×12`) + `MM:SS` (+ `"Paused"` if paused).
  5. **Music Playing** (`model.showMusic && nowPlaying.isPlaying`): `PulsingArt` (`16×16`) + `"Title — Artist"`.
  6. **Upcoming Calendar Event** (`agenda.showCalendar && eventsAccess == .granted`, within 60 min): `calendar` icon + `"<Title> in <N>m"`.
  7. **Files / Shelf** (`!pagesOff.contains(.files)`): `"<N> on shelf"` when `!shelf.entries.isEmpty` and idle. There is no drag hint: a file drag that comes near opens the Notch on Files, so the closed bar is never showing during one.
  8. **Idle**: Clean breathing space (shows `ClosedClock` if `closedCompanion == false` and `closedClock == true`).
- **Right Zone (Secondary Indicators & Clock)**:
  - Up to 1 secondary active indicator not already shown in Center (e.g., `PulsingArt` when Center shows AI/Focus, or compact `FocusRing` + `MM:SS` when Center shows AI).
  - Persistent `ClosedClock` when `model.closedClock == true` (never evicted by Music or Headphones).

### 3.3 Visual States (ASCII)

```text
Idle:
╭──────────────────────────────────────────────────────────────────╮
│  🐱                                                    10:42 AM  │
╰──────────────────────────────────────────────────────────────────╯

AI Working (Center) + Music (Right) + Clock (Right):
╭──────────────────────────────────────────────────────────────────╮
│  🐱        ◔ Claude · swift test                  [🎵]  10:42 AM │
╰──────────────────────────────────────────────────────────────────╯

AI Pending Indicator (Collapsed on non-peeking display):
╭──────────────────────────────────────────────────────────────────╮
│  🐱●     ⚠ Claude · Allow Bash? (1)               [🎵]  10:42 AM │
╰──────────────────────────────────────────────────────────────────╯

Music Playing:
╭──────────────────────────────────────────────────────────────────╮
│  🐱      [🎵] Midnight City — M83                       10:42 AM │
╰──────────────────────────────────────────────────────────────────╯

Focus Running + Music:
╭──────────────────────────────────────────────────────────────────╮
│  🐱        ◐ 18:45 Focus                          [🎵]  10:42 AM │
╰──────────────────────────────────────────────────────────────────╯

Calendar Upcoming:
╭──────────────────────────────────────────────────────────────────╮
│  🐱        📅 Design Sync in 8m                         10:42 AM │
╰──────────────────────────────────────────────────────────────────╯

Shelf:
╭──────────────────────────────────────────────────────────────────╮
│  🐱        📁 3 on shelf                                10:42 AM │
╰──────────────────────────────────────────────────────────────────╯
```

---

## 4. Settings & Persistence Migration

Add backward-compatible fields to `StoreData` (`CatNotchStore.swift`) with safe defaults on decode:
- `externalBarLayout: ExternalBarLayout` (`.balancedGlance` [default], `.compactPill`)
- `externalBarWidth: Double` (`380.0`, clamped `350...420`)
- `agentNotificationDisplay: AgentNotificationDisplay` (`.activeDisplay` [default], `.primaryDisplay`, `.allDisplays`)
- `independentDisplayInteraction: Bool` (`true` [default])

Expose these cleanly in `SettingsWindow.swift`:
- Under `General` -> `General`: brief caption under `Show the Notch on` explaining MacBook cutout vs external Balanced Glance.
- Under `General` -> `Closed Notch`: External display layout picker, External display width slider (`350–420pt`), `Show the time`.
- Under `AI & Agents`: `Show agent prompts on` (`Active display` / `Primary display` / `All displays`) + `Independent display interaction` toggle.

---

## 5. Edge Cases & Testing Plan

### Edge Cases
- Rapid cursor movement between displays: single-pass `NotchController` reconciliation prevents `previousFrontApp` clobbering.
- Delayed hover/shrink/settle timers: cancelled on close and teardown; `NotchHover.settle` clears `shrunkFrom`.
- Multiple pending requests: `ClaudeModel.drafts` keyed by `request.id` preserves partial text/step across displays.
- Display connect/disconnect, clamshell, primary switch: `NotchPanel.deinit` removes `NotificationCenter` observers; `MultiDisplayCoordinator` re-assigns `peekingDisplayID` and `activeDisplayID` if the active display disconnects.
- Sleep/wake: `NotchController` observes `willSleepNotification`/`didWakeNotification` to re-verify `ClaudeHooks` listener.
- Reduce Motion: `BalancedGlanceBar` uses `NotchMotion.micro` / `.easeOut` without continuous bounce/pulse when `accessibilityReduceMotion` is enabled.

### Testing Plan (`CatNotchCoreTests`)
- `MultiDisplayCoordinatorTests`: active display transfer, `previousFrontApp` capture/restore rules, peeking display selection (active, cursor, primary, fallback), disconnect fallback, independent vs synchronized mode.
- `BalancedGlanceTests`: priority ordering (urgent AI > headphones > AI working > focus > music > calendar > files > idle), enabled-feature filtering, secondary indicator deduplication, width clamping for narrow/scaled displays, menu-bar clearance height calculation.
- `NotchSizeTests` & `CatNotchStoreTests`: external bar sizing, backward-compatible decoding of missing new keys, clamping of out-of-range widths.
- `ClaudeHooksTests` / `ClaudeModelTests`: draft preservation, duplicate submission guard, sound deduplication.
