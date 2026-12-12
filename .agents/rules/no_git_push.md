# Git Commit & Push Confirmation

- Do NOT run `git commit`, `git push`, `gh pr create`, or any automated GitHub push/commit actions without explicit user confirmation for each step.
- When the user explicitly asks you to commit, push, or open a PR, do NOT also call `ask_question` / `AskUserQuestion` / `request_user_input` first—run the command directly so the harness's command approval (`run_command` -> `Approve once`) serves as the single confirmation.
- When you are proposing a commit, push, or PR on your own (without the user having asked for it), do NOT just stop in plain text chat. Prompt the user using an interactive question/approval tool (`ask_question` in Antigravity, `AskUserQuestion` in Claude Code, `request_user_input` in Codex) with clear options (e.g. `Yes` / `No`, including the proposed commit message for commits) so the prompt appears in CatNotch and can be answered directly from the notch.
- Confirm each step separately (`git commit`, then `git push`, then `gh pr create`); approval for one step does not cover the next.
