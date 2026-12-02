# 0048. Antigravity approvals in the Notch

**Date**: 2026-12-02
**Status**: Accepted (build after 0047)

## Summary

Antigravity approval requests on the Notch, through Antigravity's documented hooks (https://antigravity.google/docs/hooks.md). A `PreToolUse` hook holds a command or file change until the user answers on the Notch.

## Decisions

- Its own Settings switch, off by default. Only turning it on writes `~/.gemini/config/hooks.json`; turning it off removes CatNotch's entry. Other entries are kept.
- Antigravity hooks are `command` only, so the entry is a `curl` to the existing hook server under `/antigravity/`, with the same bearer token. It is re-synced to the live port on every launch, like `settings.json` (`ClaudeSettingsFile`).
- The hook matches every tool; the server holds commands and file changes (`run_command`, `write_file`, `edit_file` and the older names) and answers the rest at once, so a renamed tool still arrives. Each arrival logs its tool name. Commands Antigravity would have allowed on its own may still show; accepted for v1.
- 30 s from arrival, queue time included. On expiry the hook returns `allow`, which in Antigravity's hook protocol means no opinion: its own policy decides, as if CatNotch were not there (it never approves on its own). The same goes for CatNotch not running (the `curl` falls back to it). The hook `timeout` is 35 s.
- Never skipped while Antigravity is frontmost: you are in it while its agent works. Unlike a terminal, the Notch is where you want the prompt.
- Its own sound picker, "Sound when Antigravity asks", played when an approval arrives.
- Settings' AI page is grouped by app: Claude, Antigravity, Codex, each with its usage switch and its prompts.
- Buttons: **Approve once** (`auto_approve`: a deny rule set in Antigravity still wins) and **Decline** (`deny`). No "Open in Antigravity" (no known deep link).
- Reuses the Notch request strip, oldest first, "1 of 3".

## Verify before building

In an isolated config: that the hook fires in the desktop app (not only the CLI), what the file-writing tool names are, and that `deny` and `allow` work on `run_command`.

## Out of scope

Answering Antigravity's own dialog after it shows, artifact or plan review, session listing.
