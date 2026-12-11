# 0057. Preserve Claude settings when syncing hooks

**Date**: 2026-12-11
**Status**: Draft

## Summary

Issue #66. Adding or removing CatNotch hooks must preserve the user's settings file and any symlink used to manage it.

## Requirements

- Treat only a missing file as empty. Any other metadata or read error stops the edit before a backup or output is written.
- Follow absolute and relative settings symlinks, including chains and dangling links. Resolve relative destinations from the real parent directory and leave every link intact.
- Atomically write the target, with the existing one-time backup beside that target. Removing hooks from a missing target creates nothing.
- Reject symlink loops without replacing the link.
- Preserve unrelated settings and hooks, and leave invalid JSON untouched.

## Validation

Use temporary files only. Cover adding and removing hooks from an unreadable file, absolute and relative links, a missing target, a link chain, a symlinked config directory, and a loop. Existing hook-preservation and backup tests must still pass.
