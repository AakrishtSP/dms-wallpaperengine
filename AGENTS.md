# AGENTS.md

This repository is the DMS wallpaper plugin now named `dux-lwpe-ng` (previously `linuxWallpaperEngine` / `dms-wallpaperengine`).

## Identity and migration

- The plugin id, display name and IPC target are all `dux-lwpe-ng`.
- The live install lives at `~/.config/dms/plugins/dux-lwpe-ng`; copy changed files there after editing (keep it in sync with the repo).
- Persistent DMS data is under the `dux-lwpe-ng` key in `~/.config/dms/plugin_settings.json`; existing installs migrating from `linuxWallpaperEngine` must move that key.
- User bindings and helper scripts call `dms ipc call dux-lwpe-ng ...`, not the old target.

## Checks

- Run `qmllint -I /run/user/1000/dms-shell/<hash> <file>` on changed QML files.
- Reload the plugin with `dms ipc call plugin-scan reload dux-lwpe-ng`; restart DMS when changing persisted/imported JS/config shapes that the plugin has already loaded.
- Verify `dms ipc call dux-lwpe-ng list` and check the journal for QML errors.

## Bug and regression rule

Every bug or regression fix must include a regression test:

- Add a deterministic test for the bug (for pure logic in `js/Utils.js` or shell scripts this can be a `node --test`/assert check; for DMS integration it must be a documented, repeatable check run against the live shell).
- The test must fail before the fix and pass after it.
- Do not leave temporary debug IPC handlers, test scenes, or backup files in the repo.
