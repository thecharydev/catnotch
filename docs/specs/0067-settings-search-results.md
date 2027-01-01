# 0067. Settings search finds single settings

**Date**: 2027-01-02
**Status**: Accepted

## Summary

Searching in Settings lists the settings themselves, each with where it is, as System Settings does. It used to only filter the pages.

## Requirements

- **AC-1** While the search field has text, the sidebar lists matching settings: the page's icon, the setting's name, and its place ("General → Startup"). Pages whose name matches are listed too. An empty field shows the pages again.
- **AC-2** Every word must match the name, place or keywords, ignoring case and accents. Name matches come first.
- **AC-3** Choosing a result (or Return, for the first) opens its page, scrolls to the row and highlights it briefly.
- **AC-4** A setting that is not on its page right now (no external display, usage off) is not listed.

## Design

- `CatNotchCore/SettingsSearch.swift`: `SettingsItem` and the matching.
- `SettingsView.searchItems` is the catalogue. Each row carries `.settingAnchor(group, title)` with the same group and title as its entry; a new setting needs both.
