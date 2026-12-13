# 0059. Single Notch close animation

**Date**: 2026-12-13
**Status**: Accepted

## Summary

Makes every **Notch** close animate identically using the smooth, critically damped `notchCloseSpring` collapse (matching how a **Finished alert** closes), fixes the snap/bounce caused when answering a **Request** or closing from a key panel, and avoids overshooting when shrinking an already-open **Notch** after a **Request** or **Finished alert** leaves.

## Requirements

- **AC-1** Every full **Notch** close (hover-leave, Esc, shortcut, answering/dismissing/timing-out a peeking **Request**, and a **Finished alert** timing out) uses the single `notchCloseSpring` collapse with no bounce and no window `orderOut` snap.
- **AC-2** Answering or dismissing a **Request** while the **Notch** was already open (hovered, pinned, or locked) keeps the **Notch** open on the current page and shrinks back using `notchCloseSpring` (no overshoot). When multiple **Requests** are queued while peeking, answering one transitions to the next and closes only when the queue empties.
- **AC-3** Closing a key panel clears first responder immediately, makes the panel click-through immediately (`ignoresMouseEvents = true`), stays `suppressed` until the pointer leaves the closed **Notch**, and hands key focus back via an invisible 1×1 handoff panel without calling `orderOut` on the **Notch** panel itself (avoiding both close-animation interruption and post-close blinking).
- **AC-4** When closing from a peeking **Request**, the **Request** content fades out in place without revealing the underlying page.

## Design

- `CatNotchCore/NotchLayout.swift`: `NotchLayout.ResizeCurve` and `NotchLayout.resizeCurve(isOpen:page:previousPage:stripHeight:previousStripHeight:)` choose `.close` when shrinking a strip on the same open page, `.open` for expanding/page switches, and `nil` when closed.
- `CatNotch/NotchBody.swift`: `NotchView` uses `resizeCurve` for `wanted` animations while open.
- `CatNotch/NotchPanel.swift`: `NotchPanel.releaseKeyboard()` transfers key status through an invisible 1×1 `keyHandoffPanel` (`orderFrontRegardless` → `makeKey` → `orderOut`) so the **Notch** panel never orders out or blinks.
