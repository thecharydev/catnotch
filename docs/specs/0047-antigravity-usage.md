# 0047. Antigravity usage

**Date**: 2026-12-02
**Status**: Accepted

## Summary

Antigravity becomes a third Usage provider on Home, beside Claude and Codex (0025, 0045). Google has no usage API, so CatNotch asks the language server that Antigravity runs on the Mac: undocumented, read-only, loopback only. Antigravity's quota is per model group, so its card draws loading circles instead of orbs.

## Decisions

- Provider name "Antigravity". Its own toggle under "Show usage on Home", default on (0045 rules: off means not read at all).
- The one consent answer covers it too; the consent text no longer names the tools one by one.
- Source: a running Antigravity server (`--app_data_dir antigravity*`): the app's `language_server`, or the IDE's `~/.gemini/bin/agy --hub`. Both answer `RetrieveUserQuotaSummary` with the same groups for the one account; the first port whose answer reads is used. Its CSRF token (`--csrf_token`, or from 2.37 the `ANTIGRAVITY_SERVER_CSRF_TOKEN` env var, read with `ps -E`) and listening ports come from `ps` and `lsof`; the first port answering `RetrieveUserQuotaSummary` on `127.0.0.1` is used. Not running keeps the last good reading (saved across relaunches), with "as of 2h ago" beside its reload button; every check looks again, so it reads fresh as soon as Antigravity opens. Never read means no card. The `agy` CLI and Google's `cloudcode-pa` API are not used (the latter risks the user's account under Antigravity's terms).
- TLS: the server's self-signed certificate is accepted for `127.0.0.1` only. Nothing else relaxes TLS.
- Readings: two groups ("Gemini", "Claude·GPT") × two windows (5h, week), percent used = 100 − remaining fraction.
- Look: Apple Fitness activity rings per model group: colours from the companion accent (0030, amended here: the Claude and Codex orbs take it too): 5h the outer ring in the accent, week the inner in a soft pastel of it (grey for a white accent), thin bands, each a gradient arc over a dim track in its own colour. Rings sweep in one after another on appear and to any new value; they never spin (Reduce Motion: no sweep). A one-line legend per window (small caps name, rounded percent in the ring's colour). Pointing at a ring or its legend line lifts it, dims the rest, and the middle of the rings shows its percent and when it refills. 80% or more turns that ring peach into the warning orange. One group sits beside its legend, two side by side. Claude and Codex keep their orbs.

## Done when

- With Antigravity open, Home shows its grid; closed, its card is gone.
- Switching Antigravity off reads nothing from it.
- Parsing is tested in `CatNotchCoreTests/AiLimitsTests.swift` on a captured response.

## Out of scope

Stale dimming (0046 was rolled back in 9936301), the `agy` CLI, approvals (0048).
