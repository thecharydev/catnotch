# 0067. Settings search finds single settings

**Date**: 2027-01-02
**Status**: Accepted

## Summary

Searching in Settings lists the settings themselves, each with where it is, as System Settings does. It used to only filter the sections.

## Requirements

- **AC-1** While the search field has text, the sidebar lists matching settings: the section's icon, the setting's name, and its place ("General → Startup"). Sections whose name matches are listed too. An empty field shows the sections again.
- **AC-2** Every word must match the name, place or keywords, ignoring case and accents. Name matches come first.
- **AC-3** Choosing a result (or Return, for the first) opens its section, scrolls to the row and highlights it briefly. Clicking it again does so again.
- **AC-4** A setting that is not in its section right now (no external display, usage off) is not listed.

## Design

- `CatNotchCore/SettingsSearch.swift`: `SettingsSection`, `SettingsItem` and the matching.
- `SettingsView.searchItems` is the catalogue. Each row carries `.settingAnchor(group, title)` with the same group and title as its entry; a new setting needs both.
