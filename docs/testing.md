# CatNotch Testing Guide

CatNotch uses a modular, multi-layer testing architecture built on **Swift Testing** and **XCTest / XCUITest**:

| Target | Purpose | Categories |
| --- | --- | --- |
| `CatNotchCoreTests` | Pure logic, state machines, persistence, HTTP hook server, SQLite session readers | Unit, Integration, Regression, Smoke |
| `CatNotchAppTests` | Hosted inside `CatNotch.app` (`@testable import CatNotch`) for models, views, visual snapshots, and performance metrics | Integration, Regression, Visual, Performance, Smoke |
| `CatNotchUITests` | End-to-end XCUITest (`--uitesting` + isolated `CATNOTCH_STORE_DIR`) | UI / E2E |

## Developer Commands

All commands are run from the repository root and fail clearly if a requested suite selects zero tests:

```bash
make test-unit          # All CatNotchCoreTests unit suites
make test-integration   # Core + App integration suites
make test-regression    # Cross-feature historical regression suites
make test-ui            # XCUITest UI / E2E suite (requires macOS Automation Mode)
make test-visual        # Deterministic SwiftUI/AppKit visual snapshot tests
make test-performance   # XCTMetric clock, CPU, and memory benchmarks
make test-smoke         # Fast Core + App smoke tests
make test-feature FEATURE=files   # Filter by feature (notch, keyboard, displays, ai, subagents, files, media, focus, calendar, companion, settings, onboarding, updates, system, animations)
make test-quick         # Smoke + Regression suites
make test-all           # Full CatNotchCoreTests + CatNotchAppTests
make test-release       # Release script check + Core + App Smoke/Integration/Regression/Visual
make test-report        # Generate macos/build/reports/test-dashboard.html + summary.md
```

## Visual Regression Baselines

- Baselines live in `macos/CatNotchAppTests/Visual/Baselines/*.png`.
- Visual tests render with frozen dates, `en_US_POSIX` locale, GMT timezone, sRGB color space, and animations disabled.
- On failure, `reference.png`, `actual.png`, and `diff.png` are written to `CATNOTCH_SNAPSHOT_ARTIFACTS_DIR` (or `tmp/catnotch-snapshot-artifacts/`).
- **Never** auto-approve changed baselines. Only update intentionally with:
  `TEST_RUNNER_UPDATE_SNAPSHOTS=1 make test-visual`

## Permanent Engineering Rules

1. New features require appropriate unit, integration, and (when UI-facing) visual tests.
2. Every confirmed bug fix requires a reproducible regression test that fails before the fix and passes afterward.
3. Shared component changes (`NotchPanel`, `NotchController`, `CatNotchStore`, `MultiDisplayCoordinator`, `ClaudeHooks`) require cross-feature regression validation.
4. Never weaken assertions, delete failing tests, or silently skip tests to obtain passing CI.
5. Never touch real `~/.claude`, `~/.codex`, `~/.gemini`, or `~/Library/Application Support/CatNotch` in tests.
6. Physical-hardware tests (live MacBook notch cutout, physical external monitor hot-plug, live MediaRemote playback, signed TCC prompts) are documented below and never faked as CI-verified.

## Physical-Device Verification Checklist

- [ ] Built-in MacBook hardware notch cutout alignment across Spaces and fullscreen apps (e.g., Ghostty, Safari, YouTube)
- [ ] External monitor hot-plug, unplug, and clamshell/lid-close recovery
- [ ] Balanced Glance vs. Compact Pill width on physical external displays
- [ ] Live MediaRemote playback with Apple Music / Spotify and AirPods Bluetooth arrival
- [ ] macOS TCC permission prompts (Calendar, Reminders, Screenshots) on signed/updated builds
- [ ] `Move to Applications` DMG drag-install and relaunch flow
