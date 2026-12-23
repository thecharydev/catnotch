# AGENTS.md

This file provides guidance to AI coding agents (Claude Code, Codex, Antigravity) when working with code in this repository.

# CatNotch

A notch style bar at the top of the screen (macOS only), a native Swift/SwiftUI app. Hover it and it opens into music, a focus timer, tasks, a file shelf, AI usage, a calendar, reminders and AI session prompts. Version is `MARKETING_VERSION` in the Xcode project; release details are in `README.md`.

## Run, build, test

Needs full Xcode. If `xcodebuild` complains about Command Line Tools, set `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`.

- Build and run: open `macos/CatNotch.xcodeproj` and run the `CatNotch` scheme.
- `macos/scripts/build-adapter.sh`: build the vendored MediaRemote adapter into `macos/build/mediaremote/` (needs `cmake`). The Xcode "Bundle mediaremote adapter" phase copies it into the app; without it the app still builds but now playing is off.
- Test: `xcodebuild test -project macos/CatNotch.xcodeproj -scheme CatNotch -destination 'platform=macOS'` (Swift Testing). One test: `-only-testing:'CatNotchCoreTests/name()'` (the parentheses matter).
- `macos/scripts/release-native.sh TAG`: stage a Release in `macos/build/release/` (the dry run). `macos/scripts/release-native.check.sh` self-checks it without Xcode.
- There is no lint script.
- After every completed task that builds cleanly, rebuild and relaunch CatNotch so the user sees the change:
  `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project macos/CatNotch.xcodeproj -scheme CatNotch -configuration Debug -derivedDataPath macos/build/dd build && (pkill -x CatNotch; open macos/build/dd/Build/Products/Debug/CatNotch.app)`
  This is a standing request from the user, so it overrides the "do not launch" caution below (the launch re-syncs `~/.claude/settings.json` hooks).

## Layout

- `macos/CatNotch/`: the macOS app target (AppKit window plumbing, SwiftUI views, `*Model.swift` observable models).
- `macos/CatNotchCore/`: the macOS library target. Pure logic that tests can reach: store, focus timer, tasks, layout, hover, Codex hooks and sessions, update, and so on.
- `macos/CatNotchCoreTests/`: tests for `CatNotchCore`.
- `macos/CatNotch.xcodeproj/`: Xcode project (`project.pbxproj`, `CatNotch` scheme).
- `macos/scripts/`: build and release scripts for macOS.
- `macos/packaging/homebrew/`: the cask template the release workflow fills in.
- `macos/vendor/mediaremote-adapter/`: vendored MediaRemote adapter (perl script plus framework) used for now playing.
- `linux/`: reserved for future Linux implementation (Rust + GTK4).
- `shared/`: reserved for shared assets, schemas, hook contracts, and resources.
- `website/`: landing page and interactive notch simulator.
- `docs/specs/`: numbered build specs. Read the matching one before changing a feature. `docs/adr/` holds decisions.
- `.github/workflows/`: `test-macos.yml` (tests on PRs and `main`), `release-mac.yml` (tag release), and `codeql.yml`.

## Architecture

- **One panel per display.** `NotchController` and `NotchPanel` make a transparent, always on top panel per display (`DisplaySelection` decides which). `NotchHover` decides when the pointer is over the notch so the panel is click through elsewhere.
- **Persisted state.** One JSON file, `catnotch-store.json`, in `~/Library/Application Support/CatNotch` (`CatNotchStore`). On first launch it imports the old DeskNotch store once from `~/Library/Application Support/DeskNotch`. An unreadable store is moved aside, not overwritten.
- **Models in the app, logic in Core.** A feature is a `macos/CatNotchCore/<Feature>.swift` with the testable logic, a `macos/CatNotch/<Feature>Model.swift` that wires it to the system, and views. New Swift files must be added to `macos/CatNotch.xcodeproj/project.pbxproj` by hand (explicit file refs, no synced folders).

## Easy to miss

- Claude hook server (`ClaudeHooks.swift`, `ClaudeSettingsFile.swift`): it listens on a local port and writes hook entries into the user's `~/.claude/settings.json` (plus `~/.codex/hooks.json` for Codex and Antigravity's `hooks.json`). The entries must always match the live port, so they are re-synced on every launch. A stale port fails silently and no question reaches the notch. Do not launch the built app to try it unless you accept that it rewrites the real `~/.claude/settings.json`.
- A prompt is skipped when a terminal is in front (the agent's own prompt is already visible). VS Code is never skipped.
- `macos/build/` and `build/` are output. Do not edit them.
- CI runs `xcodebuild test` on a macOS arm64 runner. The app is Apple silicon only, macOS 14 or newer.
- Release: push a tag equal to `MARKETING_VERSION` with no `v` prefix (`2.0.0`); `release-mac.yml` builds and publishes. Whenever releasing a new version, update the version string in `website/index.html` too (hero version pill and install step). The 2.0.0 Release is the Bridge release: it keeps the old `CatNotch-VERSION-universal-mac.zip` and `latest-mac.yml` names so installed 1.0.x apps can update to it. The app is ad hoc signed, not notarized. Keep the bundle ID `com.thecharydev.catnotch` unchanged or updates install as a second app.
- Changelog: do not mention website (`website/`) changes in `CHANGELOG.md`.
- Never touch the real `~/.claude` in tests. Point `CLAUDE_CONFIG_DIR` at a temp folder.
- Git flow: there is one long lived branch, `main`. There is no `master` and no `dev`.
  - Every change goes on a short branch off `main` (like `fix/something`). Never commit or push straight to `main`.
  - Review code before opening a PR (run `code-review`).
  - To ship, raise a pull request from that branch into `main`, then delete the branch. Write the PR body with the `pr` skill.
  - Prefer **rebase** (`gh pr merge --rebase`) when merging PRs into `main` to keep a clean linear history; use **squash** only when a branch has noisy WIP commits, and avoid **merge** commits unless explicitly requested.
  - Confirm each step separately (`git commit`, `git push`, `gh pr create`); approval for one step does not cover the next (`.agents/rules/no_git_push.md`). When the user explicitly asks to commit, push, or open a PR, skip `ask_question` / `AskUserQuestion` / `request_user_input` and run the command directly so the command approval is the single prompt; only use an interactive question tool when proposing a step the user hasn't asked for yet.
  - Before staging or pushing untracked audit files (`*-audit.html`, `docs/audits/`) or new standalone doc files, always ask the user whether to include them or keep them local — they are usually not needed on `origin`.

## Testing rules

- Framework is Swift Testing (plus `XCTest` for `PerformanceTests` and `CatNotchUITests`). Tests live in `macos/CatNotchCoreTests/`, `macos/CatNotchAppTests/`, and `macos/CatNotchUITests/`.
- Test the logic in `macos/CatNotchCore` and app/UI/regression/visual behavior in `macos/CatNotchAppTests`.
- Developer commands (`make test-unit`, `make test-integration`, `make test-regression`, `make test-visual`, `make test-performance`, `make test-smoke`, `make test-feature FEATURE=...`, `make test-quick`, `make test-all`, `make test-release`, `make test-report`) are documented in `docs/testing.md`.
- Permanent engineering rules:
  - New features require appropriate tests; confirmed bug fixes require a reproducible regression test; shared component changes require cross-feature regression validation.
  - Never weaken assertions, delete tests, or silently skip failing tests to obtain passing CI.
  - Never automatically accept visual baseline changes (`TEST_RUNNER_UPDATE_SNAPSHOTS=1` must be explicit and reviewed).
  - Never modify real user configurations, credentials, agent settings (`~/.claude`, `~/.codex`, `~/.gemini`), or `~/Library/Application Support/CatNotch` in tests; always use temporary directories and isolated stores.
  - Clearly distinguish passed, failed, skipped, and unverified/physical-hardware tests.

## Specs

New work gets the next numbered file in `docs/specs/`. Keep specs small and name them `NNNN-short-name.md`.

## Agent skills

### Issue tracker

Issues live in GitHub Issues on `thecharydev/catnotch` (`origin`, via `gh`). See `docs/agents/issue-tracker.md`.

### Triage labels

Default five-label vocabulary (`needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`). See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: `GLOSSARY.md` and `docs/adr/` at the repo root. See `docs/agents/domain.md`.
