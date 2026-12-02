# 0052. Codex parity

**Date**: 2026-12-02
**Status**: Accepted

## Summary

Codex gets what Claude has, within what Codex's hooks allow: Sessions on the AI sessions page with live activity, Finished alerts with the real title, its questions on the Notch, and opening a Session in Codex. Every app's sound now plays only when it finishes.

## Decisions

- **Sessions.** Read-only from `$CODEX_HOME/state_5.sqlite` (`threads`), like Antigravity's database, and only while Codex is switched on. Touched in the last hour, or running. Title: `name`, else `title`, else `first_user_message`, else the folder of `cwd`. Archived, subagent and `codex exec` threads are hidden; desktop, CLI and VS Code threads show.
- **Running vs idle** from hooks only: `UserPromptSubmit` → working, `Stop` → idle and a Finished alert, `Interrupt` / `SessionEnd` → idle with no alert (you stopped it). Sessions started before CatNotch show idle. `PreToolUse` sets the activity line (`Bash`, `apply_patch`, MCP tools), `PostToolUse` clears it.
- **Hooks.** CatNotch's entries in `hooks.json` grow to `PermissionRequest`, `PreToolUse`, `PostToolUse`, `UserPromptSubmit`, `Stop`, `Interrupt`, `SessionEnd`, all running the same `codex-hook` script. Only `PermissionRequest` waits; the rest reply at once. Codex wants each new entry trusted once: the enable alert says so, and users who already had Codex on see a one-time note in Settings.
- **Questions.** `request_user_input` (Plan mode) seen in `PreToolUse` shows on the Notch with its question and choices and an **Answer in Codex** button (opens the Session in Codex), no answer buttons (a hook cannot answer it). The hook replies at once. The card leaves on the matching `PostToolUse` (`tool_use_id`), or `Stop` / `Interrupt` / `SessionEnd` for that Session.
- **Interrupted turns.** A held Codex approval drops (replied with no output) when `Interrupt`, `Stop` or `SessionEnd` arrives for its Session. The ~64 s timeout stays as the fallback. An approval cannot be answered in Codex while it is held (Codex waits for hooks before showing its own prompt), so no other "answered elsewhere" check is needed.
- **Skipping.** A CLI Session's approval or Finished alert is skipped while a terminal is in front, like Claude. The desktop app's approvals are never skipped; its Finished alert is skipped while Codex (`com.openai.codex`) is in front. CLI vs desktop comes from the thread's `source`.
- **Open in Codex.** A row or question card opens `codex://threads/<id>`; if that fails, the Codex app.
- **Sounds, all apps.** One picker per app, "Sound when <app> finishes", played only on a Finished alert. Approvals arriving no longer sound. An existing Antigravity or Codex choice carries over as its finish sound.

## Verify before building

That `PreToolUse` fires for `request_user_input` with `tool_input.questions`; that `codex://threads/<id>` takes the hook's `session_id`; what a waiting `PermissionRequest` hook sees on `Interrupt`.

## Out of scope

Answering Codex questions from the Notch; "Always allow" for Codex (it fails closed on `updatedPermissions`); reading rollout files for running state. Antigravity requests answered in Antigravity: later.
