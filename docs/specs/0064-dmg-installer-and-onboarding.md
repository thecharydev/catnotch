# 0064. DMG installer and onboarding

**Date**: 2026-12-18
**Status**: Accepted

## Summary

Packages release builds into a styled macOS DMG (`CatNotch.dmg`), adds a notch-native **Move to Applications** prompt when launched outside `/Applications` or Homebrew Caskroom, and plays a one-time first-launch welcome animation that glides the companion cat into the **Home** tile.

## Requirements

- **AC-1 (Styled DMG)**: `macos/scripts/build-dmg.sh` creates a compressed `UDZO` DMG with a custom volume icon, background artwork (`background.tiff`), hidden toolbar/statusbar/sidebar, and deterministic `.DS_Store` icon positions (`macos/scripts/write_ds_store.py`).
- **AC-2 (Move to Applications detection)**: `AppInstall.shouldPromptMove` triggers on release builds launched outside `/Applications`, `~/Applications`, or Homebrew Caskroom, unless `--catnotch-relaunched-from-install` or `--skip-move-to-applications` is passed.
- **AC-3 (Atomic install & relaunch)**: Dropping the app icon onto the Applications folder (or pressing Return) atomically installs into `/Applications` (falling back to an administrator AppleScript prompt when `/Applications` is not writable), strips `com.apple.quarantine`, relaunches the installed bundle with `--catnotch-relaunched-from-install`, and terminates the old process.
- **AC-4 (First-launch Welcome)**: `LaunchExperience.resolve` plays the welcome sequence once for fresh installs (`hasCompletedWelcome == false`), skips it for existing users upgrading with prior state, and prioritizes `moveToApplications` over `welcome`.
- **AC-5 (Welcome-to-Home glide & Reduce Motion)**: `WelcomeAnimationView` evaluates `WelcomeCatPose` and glides the companion cat into `CompanionTile` on **Home**, supports tap/Escape to skip, and falls back to a short static pose when `accessibilityReduceMotion` is enabled.
- **AC-6 (Notch-native Onboarding)**: `LaunchMode.onboarding` renders `OnboardingView` inside the expanded notch for feature toggles (`OnboardingFeature`), AI usage & explicit hook integration selection (`OnboardingDraft.hookApps` derived from `AIApp.allCases` without silently mutating existing hooks), and live-previewed appearance/companion customization. Skip and "Use Recommended" preserve existing hook configurations.

## Design

- `CatNotchCore/AppInstall.swift`: path detection (`isInApplications`, `shouldPromptMove`), atomic `install`, `adminInstallAppleScript`, `installOrPromptAdmin`, and `relaunchCommand` / `launchRelaunch`, tested in `CatNotchCoreTests/AppInstallTests.swift`.
- `CatNotchCore/LaunchExperience.swift`, `CatNotchCore/WelcomeCatPose.swift`, & `CatNotchCore/Onboarding.swift`: launch mode resolution, welcome timeline evaluation, `AIProviderDetection`, and `OnboardingDraft`, tested in `CatNotchCoreTests/LaunchExperienceTests.swift` and `CatNotchCoreTests/OnboardingTests.swift`.
- `CatNotch/MoveToApplicationsView.swift`, `CatNotch/WelcomeAnimationView.swift`, & `CatNotch/OnboardingView.swift`: thin SwiftUI views wired via `NotchModel` / `NotchPanel` / `NotchController`.
- `macos/scripts/build-dmg.sh` & `macos/scripts/write_ds_store.py`: DMG packaging and `.DS_Store` generator, invoked by `macos/scripts/release-native.sh`.
