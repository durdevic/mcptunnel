# Changelog

All notable changes to MCP Tunnel are recorded here. Releases are tagged from this
repository; the version in a build comes from the tag (`vX.Y.Z`) or from
`APP_VERSION` when building locally.

## [1.1.1] — unreleased

### Added
- **OpenCode bridge recovery.** MCP Tunnel attempts to restart the local bridge
  after repeated health-check failures. Use **Restart OpenCode Bridge** in the
  Status tab to restart it manually and see whether it came back online.
- **Automatic health ports.** Leave *Health Port* blank (or `0`) and the app asks
  tunnel-client for a free port at start instead of requiring a manual, unique
  number. Existing explicit ports keep working.
- **Choose which tunnels start.** The Status tab has a *Tunnels* card listing every
  app with a checkbox, status dot and its own Start/Stop button, plus
  **Start Selected** / **Stop Selected** / **Select All · None**. The selection
  starts from profiles with auto-start enabled.
- Per-profile start/stop toggle on every menu-bar chip, so one tunnel can be started
  without starting the rest.
- `SETUP.md`: end-to-end checklist for a second Mac or a second ChatGPT account,
  including the tunnel creation flow, profile field rules, port map, bridge
  configuration and troubleshooting.

### Fixed
- The bridge now closes idle MCP sessions (default 30 minutes) and caps open
  sessions (default 200, oldest closed first). Previously a long-running bridge
  accumulated thousands of stale sessions until it was restarted.

### Changed
- Removed the all-or-nothing **Start All** control from the Status card and the menu
  bar. **Stop All** remains as a safety net.

### Documented
- `build_app.sh` version fallback: local builds below the published release make the
  in-app updater offer to replace them, so always pass `APP_VERSION`.
- `.env` values containing spaces must be quoted (bash sources the file).
- A second bridge instance needs distinct `OPENCODE_BRIDGE_PORT` and `OPENCODE_PORT`.
