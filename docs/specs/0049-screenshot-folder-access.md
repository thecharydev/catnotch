# 0049. Screenshot folder access

**Date**: 2026-12-02
**Status**: Accepted

## Summary

Screenshots stopped showing in the Files view. The running app could not read `~/Desktop`: the app is ad hoc signed, so macOS privacy grants can drop on each update, and the model read and watched the folder only once, at launch, giving up silently. Follows 0024.

## Requirements

- **AC-1** The first read of a protected save folder (Desktop, Documents, Downloads, a removable or network volume) makes macOS ask, with a reason.
- **AC-2** When macOS (or the folder's permissions) says no, the Screenshots card says CatNotch can't open the folder and offers Allow Access…. It does not say "No screenshots yet". Allow Access… brings up the macOS prompt again; only when there is still no access does it open Privacy & Security, Files & Folders.
- **AC-3** Opening the Files view reads the save location again (Screenshot app, Options, Save to). A changed folder, or one that is now allowed, is read and watched without a relaunch.

## Design

- `Screenshots.isBlocked(_:)` (Core): the folder is there but listing it fails with no permission. A missing folder is not blocked.
- `ScreenshotModel.refresh()`: syncs `com.apple.screencapture`, resolves the folder, and re-opens the watch when the folder moved or the last open failed. Called at launch and from `FilesPage.onAppear`.
- `ScreenshotModel.askForAccess()`: macOS has no "ask again" call and stays silent after a "Don't Allow", so it runs `tccutil reset <service> <bundle id>` for the services `Screenshots.privacyServices(for:home:)` names (Desktop, Documents, Downloads, both volume kinds), then reads the folder off the main thread, which shows the prompt. Still blocked: open Files & Folders.
- `NS*FolderUsageDescription` and `NS*VolumesUsageDescription` in the generated Info.plist.

## Out of scope

Save to Clipboard, Mail, Messages or Preview (no file is written). The prompt and Settings round trip are platform behaviour, checked by hand.
