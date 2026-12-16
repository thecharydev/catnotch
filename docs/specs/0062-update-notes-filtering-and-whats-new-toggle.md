# 0062. Release notes filtering and post-update What's new toggle

**Date**: 2026-12-14
**Status**: Accepted

## Summary

Excludes `website` and `ci` changes from GitHub-generated and in-app release notes, and collapses the post-update **What's new** notes behind the same **What's new** / **Hide** toggle used before updating. Builds on [0058](0058-update-whats-new-toggle-and-last-checked.md).

## Requirements

- **AC-1** `ReleaseNotes.titles(from:)` drops `ci` bullets (with or without a scope) and any bullet whose conventional-commit scope is `website` (case-insensitive), in addition to `chore` and `docs`. `ReleaseNotes.level(from:)` ignores those skipped bullets when inferring `.bugFix`.
- **AC-2** `.github/release.yml` excludes Dependabot authors and `website`, `ci`, and `dependencies` labels, and `.github/workflows/release-mac.yml` runs `scripts/filter-release-notes.py` over GitHub's generated release notes before creating the Release so `website`-scoped, `website/`-only, `ci`, `chore`, and `docs` PRs never appear on the GitHub Release page either.
- **AC-3** After restarting into a newer version (`justUpdated == true`), Settings displays the compact `CatNotch <version>` + **Update level** badge + **What's new** / **Hide** toggle row with the bullet list collapsed by default, matching the pre-update toggle UX.

## Design

- `CatNotchCore/Update.swift`: shared bullet-prefix parsing in `ReleaseNotes` skipping `chore`, `docs`, `ci`, and `(website)`-scoped bullets in both `titles(from:)` and `level(from:)`.
- `.github/release.yml`: exclude `dependabot` / `app/dependabot` authors and `website` / `ci` / `dependencies` labels.
- `scripts/filter-release-notes.py` + `.github/workflows/release-mac.yml`: generate release notes via `releases/generate-notes`, filter out `website`/`ci`/`chore`/`docs` bullets (including PRs whose changed files are only under `website/` or `.github/`), and pass `--notes-file` to `gh release create`.
- `CatNotch/UpdateModel.swift`: `canToggleWhatsNew` includes `page.justUpdated`; `showWhatsNewCard` requires `canToggleWhatsNew && isWhatsNewExpanded`.
- `CatNotch/SettingsWindow.swift`: omit the duplicate `"What's new in CatNotch ..."` inner header since the toggle row already shows the version and toggle.
