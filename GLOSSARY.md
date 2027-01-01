# CatNotch

A notch-style bar at the top of the Mac screen that opens into music, a focus timer, tasks, a file shelf, AI usage, a calendar and Claude Code prompts.

## Language

**Supported platform**:
macOS 14 or newer on Apple silicon, the only platform CatNotch is built, tested and released for.
_Avoid_: cross-platform, Windows support, Intel support

**Notch**:
The bar at the top of the screen, closed by default and opened by hovering it.
_Avoid_: island, pill, bar (alone)

**Page**:
One of the top-level views of the open Notch (`Home`, `Focus & tasks`, `Calendar`, `Reminders`, `Files`, or `AI sessions`), switched from the Dock or with the arrow keys.
_Avoid_: section (for Notch views), tab, panel

**Dock**:
The pill of circular buttons hanging beneath the open Notch for switching Pages, locking the Notch open, opening Settings, or quitting.
_Avoid_: switcher, toolbar, bottom bar

**Settings section**:
One of the categories in the Settings window's sidebar (`General`, `Displays & Notch`, `Appearance`, `Companion`, `Pages & Features`, `Calendar & Reminders`, `AI & Agents`, or `Updates & About`).
_Avoid_: Settings page, Settings tab

**Home tile**:
One of the reorderable tiles shown in the Home row of the open Notch (`Companion`, `Tasks`, `Now Playing`, or `AI Usage`).
_Avoid_: Home card, widget

**Companion**:
The small creature on the Notch that looks around, sleeps at night and reacts to the timer, tasks and music.
_Avoid_: avatar, mascot, pet, bot

**Character**:
Which Companion the user picked in Settings (a bot, the Catppuccin cat, Claude Code, their own photo, and so on).
_Avoid_: avatar, skin

**Codex approval request**:
A request from Codex for the user to approve or decline a proposed command or file change.
_Avoid_: Codex permission prompt

**Antigravity approval request**:
A command or file change the Antigravity agent wants to make, held on the Notch for the user to approve once or decline. If it is not answered in time, Antigravity asks the user itself.
_Avoid_: Antigravity prompt, permission

**Usage provider**:
An AI tool whose usage limits the Notch can show on Home (Claude, Codex or Antigravity). Each one can be switched on or off on its own.
_Avoid_: app, source, service

**Reading**:
The usage limits a Usage provider last reported, with the time it was taken.
_Avoid_: snapshot, data, status

**Stale reading**:
A Reading that is shown but no longer trusted: older than about 2 minutes, or for a window whose reset time has passed. It is dimmed and shows its age.
_Avoid_: cached value, old data

**Reload**:
The user's own request, from the AI usage tile, to take a fresh Reading now, past the usual minimum gap and back-off.
_Avoid_: retry (that is the failed card's own button), sync

**Release**:
A version tag on `thecharydev/catnotch` that publishes the native Apple silicon build as a dmg and an update zip.
_Avoid_: Windows release, Store release

**Update**:
Replacing the installed CatNotch with a newer Release when the user asks for it with the Update button, in Settings or on What's new. Never happens without the user pressing the button, though CatNotch looks for a newer Release by itself and says so. The new version starts running only when the user restarts, which they choose after the install.
_Avoid_: auto-update, upgrade

**What's new**:
The short list of what changed in a Release, shown in Settings: on demand via the What's new button for the version on offer, and once automatically after the user restarts into it. Titles only; the full notes are on the Release's GitHub page.
_Avoid_: changelog, release notes (for the list in the app), update notes

**Update level**:
How urgent a Release on offer is: **Critical** (a must-have fix), **Bug fix** (stability or bug fixes), or **Info** (new features or improvements).
_Avoid_: severity, priority, log level

**Bridge release**:
The first native Release (2.0.0), published under the old Electron update file names so installed 1.0.x apps can still find and install it.
_Avoid_: migration release, v2 build

**Request**:
A question or a tool permission that an AI app (Claude Code, Codex or Antigravity) is waiting on, shown on the Notch until it is answered. For Claude Code, approving or answering it in the terminal or VS Code also ends it; denying or pressing Esc there is not noticed, and the Request then leaves on its own after about a minute. Codex approval requests and Antigravity approval requests are kinds of Request.
_Avoid_: prompt, notification, card

**Session**:
One conversation in an AI app (Claude Code, Codex or Antigravity), shown as one row on the Notch and named by its title. The title is the app's latest title for it, else the start of the user's first message, else the folder name.
_Avoid_: instance, Claude row, project (for the name), thread, conversation (for the row)

**Screenshots card**:
The card in the Files view that lists the user's screenshots, newest first: those in the folder macOS saves them to, and Clipboard captures.
_Avoid_: screenshot list, screenshot row

**Shelf**:
The dashed drop well in the Files view that holds files the user dropped onto the Notch (or kept from the Screenshots card).
_Avoid_: files card, drop zone, file list

**Remove (from the Shelf)**:
Take a file off the Shelf. The user's file on disk stays where it is, untouched.
_Avoid_: delete, trash, clear (for a single or selected set)

**Clipboard capture**:
A screenshot the user saved to the clipboard instead of a file, kept by CatNotch as its own copy so it shows on the Screenshots card like any other.
_Avoid_: clipboard screenshot, pasted image

**Remove (a screenshot)**:
Take a screenshot off the Screenshots card. The user's file stays where it is, untouched; a removed Clipboard capture is gone, as CatNotch's copy was the only one.
_Avoid_: hide, delete, trash, clear

**Finished alert**:
The short "<title> finished" banner, and the app's sound, shown when a Session ends its turn while the user is not looking at it.
_Avoid_: notification, done toast
