# 0051. Codex finished alerts

**Date**: 2026-12-02

When Codex hooks are enabled, CatNotch installs a `Stop` hook alongside the approval hook. Codex requires trust for each new hook. A valid `Stop` event replies immediately and shows **Codex finished** using the existing banner. The sound setting applies to approvals.

Disabling Codex hooks removes both CatNotch entries and preserves other hooks.

Superseded in part by 0052: the alert shows the Session title, and sounds play on finish.
