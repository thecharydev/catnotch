# 0050. AI apps in Settings, and Codex approvals

**Date**: 2026-12-02
**Status**: Accepted

## Summary

Settings' AI page ("AI apps") is grouped by app: Claude, Antigravity, Codex. Each has the same three things: its usage card on Home, its prompts on the Notch, and a sound. Codex approvals come to the Notch through Codex's own hooks.

## Decisions

- No single "Show usage on Home" switch in Settings: each app's usage switch is the switch. Turning one on clears an earlier "Not now", so the consent card asks again (0025 consent unchanged; nothing is read before a yes).
- CatNotch never changes another app's config file without a yes: turning prompts on or off shows an alert naming the file (`~/.claude/settings.json`, `~/.gemini/config/hooks.json`, `~/.codex/hooks.json`). Only CatNotch's entry changes. Launch re-syncs the port without asking, since the user already said yes.
- Codex: a `PermissionRequest` command hook in `$CODEX_HOME/hooks.json` (default `~/.codex/hooks.json`). The entry names a script at a fixed path (`~/Library/Application Support/CatNotch/codex-hook`, mode 700) because Codex trusts a hook by its hash; the port and token live in the script, rewritten on every launch. The script `curl`s `/desknotch/codex`; any failure is no output and exit 0, so Codex shows its own prompt.
- Codex requests use Claude Code's shapes (`hookSpecificOutput.decision.behavior`), without `interrupt` or `updatedPermissions` (Codex fails closed on them), so no "Always allow". Its tools show as `Bash` or `apply_patch` with the command or patch.
- The user trusts the hook once in Codex (`/hooks`, or Settings › Hooks in the app); Settings says so.
- Sounds: Claude's plays when a turn finishes; Antigravity's and Codex's when an approval arrives.

## Out of scope

Codex sessions on the AI sessions page, a Codex "finished" banner (both in 0052).
