## What and why

<!-- One or two sentences. Link the issue: Closes #123 -->

## Checklist

- [ ] One focused change, on a branch off `main` (`fix/…`, `feat/…`, `docs/…`)
- [ ] `xcodebuild test -project macos/CatNotch.xcodeproj -scheme CatNotch -destination 'platform=macOS'` passes
- [ ] New logic in `macos/CatNotchCore` has a test in `macos/CatNotchCoreTests`
- [ ] Any new Swift file is added to `macos/CatNotch.xcodeproj/project.pbxproj`
- [ ] A new feature has a numbered spec in `docs/specs/`
- [ ] My tests and manual runs did not touch the real `~/.claude`
- [ ] UI change: screenshots or a recording are attached

## Notes for the reviewer

<!-- Anything risky, undecided or worth a close look. -->
