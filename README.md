# dux-lwpe-ng

A [DankMaterialShell](https://github.com/AvengeMedia/DankMaterialShell) plugin for [lwpe-ng](https://github.com/AakrishtSP/lwpe-ng), the Wayland-first fork of linux-wallpaperengine.

![dux-lwpe-ng Screenshot](screenshot.png)

## Installation

### Pre-requisites
1. Install lwpe-ng (for example the `lwpe-ng-git` package from the AUR). The plugin prefers the `lwpe` command and `lwpectl` control client; if `lwpe` is not in `PATH` it falls back to the legacy `linux-wallpaperengine` command name (and `lwpectl` falls back to `<engine> ctl`).

### From Plugin Registry (Recommended)
1. Open DMS Settings
2. Go to Plugins tab
3. Click Browse
4. Click "Show 3rd Party Plugins" and confirm.
5. Search for dux-lwpe-ng

### Manual Installation
```bash
# Copy plugin to DMS plugins directory (create it if it doesn't exist)
cp -r . ~/.config/dms/plugins/dux-lwpe-ng

# Enable in DMS settings under Plugins tab.
```

When upgrading from the old plugin id `linuxWallpaperEngine`, copy its `plugin_settings.json` entry to the new `dux-lwpe-ng` key (and update binds/widget references to the `dux-lwpe-ng` IPC target) to keep existing configuration.

## Features

### The active tab is the global config type
The settings page has four tabs. **Scene**, **Playlist**, and **Span** select the **one global config type that renders** — the others are fully ignored (but stay saved):
- **Scene** — only per-monitor static scenes render (one per monitor; `*` is the default for unconfigured monitors).
- **Playlist** — only per-monitor playlists render (rotating scenes, with shuffle/interval).
- **Span** — only span groups render (one wallpaper stretched across multiple monitors, with its own scene or rotation + shuffle/interval).
- **Defaults** — global engine flags, power management (pause on power saver/battery), static wallpaper generation, custom paths and About; this tab never changes what is rendering.

So if you have a scene configured and switch to the Span tab, the scene stops rendering and only span groups render — switch back to Scene and it returns. Nothing is erased; the tab just selects which type is active. The active rendering tab is remembered, so reopening settings highlights the same tab. (To run a single scene under the Span tab, make a 1-monitor span group.)

The plugin also ships a standalone **dux-lwpe-ng Settings** window (`DuxLwpeNgSettingsWindow.qml`) that hosts the same page in its own floating window — open it with `dms ipc call dux-lwpe-ng toggleSettings` (or from the DankBar widget popout). It exposes the same wallpaper picker, **Defaults** tab, and per-wallpaper **Overrides**.

The **Scene** tab shows a large preview of the current scene plus Browse Scenes, Clear, Properties, Overrides, and **Open in Browser** (opens the scene's Steam Workshop page) actions. The **Playlist** and **Span** tabs show a table of the rotation's scenes (thumbnail + scene id + Properties + Overrides + Remove), with Browse and an add-by-ID field below.

### DankBar widget
The plugin registers a **dux-lwpe-ng** DankBar widget (`dankbar-widget`) — add it from DankBar's widget picker. The bar pill shows the current scene title, and clicking it opens a popout with Previous / Next / Random rotation controls, Browse Wallpapers, and Open Settings.

### Default flags and per-wallpaper overrides
Render settings have exactly two layers:

1. **Default Flags** — set once on the **Defaults** tab; applies to every wallpaper.
2. **Per-wallpaper overrides** — use the **Overrides** button next to any scene to change FPS, volume, scaling, decoder, pause behavior, particles, etc. for that wallpaper only. Unchanged values inherit Default Flags; values equal to the inherited setting are not stored, and **Clear All Overrides** resets the scene.

Older installations are migrated automatically: the old `*` and per-monitor settings are folded into Default Flags so current behavior is preserved.

All sliders (FPS, volume, playlist interval, screenshot delay, scene property values) have a numeric input box next to the slider so exact values can be typed.

### Wallpaper picker and named playlists
The unified picker provides a searchable scene grid, named playlists, span groups, per-playlist interval and shuffle settings, and persistent scroll positions. It serves both hosts: the settings page's **Browse** buttons open it in a minimal scene-only form (playlist/span sections hidden), and the daemon exposes the full picker through the `picker` IPC commands. Double-click a scene to apply it to the picker's target, or a non-empty playlist / span group to activate it.

**Targets.** The picker always applies to one owner: a single monitor, `*` (all monitors without their own config), or — when browsing from the settings Span tab — a span group. The header chip shows the current target. The `picker` IPC command auto-targets the monitor the picker opens on; use `pickerMonitor "*"` to target all monitors instead. Picking a single scene switches to scene mode, activating a playlist switches to playlist mode, and activating a span group switches to span mode. **Apply to All** sets the scene on `*` *and clears per-monitor scene overrides*, so every monitor renders it — the only picker action that wipes per-monitor config.

**Named playlists** are shared lists of scenes. Using one on a target *copies* its scenes into that target's rotation (the monitor's playlist, or a span group's inline playlist) and remembers the source name — so the picker can badge the active playlist, and the target's interval/shuffle resolve from it. Editing a named playlist that is active somewhere syncs the copies. `Default` is created on first run (seeded from the legacy `*` rotation) and cannot be deleted; the last playlist is also protected. Deleting a playlist that is in use stops those rotations.

**Interval & shuffle are per owner.** Each rotating target runs on its own timer: a monitor or span group using a named playlist takes that playlist's interval (0 = manual, IPC-only swapping) and shuffle; targets without a named playlist fall back to the global interval/shuffle from the settings page. The settings interval slider (0–120) edits the global default *and* the selected owner's active playlist.

**Span groups in the picker.** The sidebar lists span groups with their rotation counts. Click one to view/edit its rotation, double-click or **Use Span Group** to switch to span mode. The add-target dropdown accepts span groups too, and `spanPlaylistUse` assigns a named playlist to a group. Groups whose monitors are all disconnected (e.g. a docked-mode config while undocked) are shown dimmed as *offline* and never render or count as active; a monitor can only belong to one group at a time.

**Playlists never touch span config.** Activating a playlist on a monitor (or `*`) switches the global mode to playlist mode and sets that owner's rotation — it does **not** overwrite any span group, even if the monitor currently belongs to one. Span group rotations are only written through span-group views, `spanPlaylistUse`, or the settings Span tab.

Crash recovery: if a wallpaper process dies unexpectedly it is restarted after 2s, but after three consecutive crashes (each under 30s uptime) the plugin gives up on that output and logs an error instead of respawning forever.

### Settings layers
Default Flags provide the base flags; per-wallpaper overrides handle scene-specific tuning. **Scene Properties** (`--set-property`) remain per-scene since those values are intrinsic to the wallpaper's content.

**Playlist interval can be set to 0** for manual/IPC-only scene swapping (the rotation only advances when you call `dms ipc call dux-lwpe-ng next|prev|random`).

### All Monitors default (`*`)
The Monitor dropdown includes an **All Monitors (`*`)** option for choosing a default scene for monitors without their own scene config. Render settings are global on the **Defaults** tab and per-wallpaper via **Overrides**.

When `*` is in playlist mode, all monitors inheriting it show the **same** wallpaper and rotate in sync (no independent shuffle), and audio plays from only one instance to avoid echo.

### Span groups (`--screen-span`)
The **Span** tab lets you stretch a single wallpaper across multiple monitors (e.g. a 5120x1440 wallpaper across two 2560x1440 panels). Use the Groups dropdown to add/select a group, toggle its monitors, and pick a scene or rotation.

The plugin launches one lwpe-ng process with `--screen-span m1,m2,... --bg <id>`; the engine uses `xdg-output` for correct per-monitor positioning. Render settings come from Default Flags plus the active scene's per-wallpaper overrides.

Requires lwpe-ng with `--screen-span` support (included in lwpe-ng; the upstream feature was PR #557).

### Background layer (`--layer background`)
The engine always runs on the wlr-layer-shell **background** layer. DMS desktop widgets render on the `bottom` layer, and same-layer stacking is decided by surface map order — a wallpaper (re)spawned on the engine-default `bottom` layer would land *on top of* the widgets after every screen or scene change (workaround: toggling widgets off/on to remap them). `background` stacks strictly below `bottom` per the layer-shell protocol, so desktop widgets always stay on top no matter how often processes respawn. Normal windows are unaffected (both layers sit below them).

On niri this has a second purpose: niri clones layer-shell surfaces into every workspace card in the overview unless they sit on the `background` layer and match a `place-within-backdrop` layer-rule, so add the rule to your niri config:

```kdl
layer-rule {
    match namespace="^linux-wallpaperengine$"
    place-within-backdrop true
}
```

Requires lwpe-ng (the Wayland layer-shell namespace remains `linux-wallpaperengine`); the `--layer` flag works on every supported compositor, not just niri.

### lwpe-ng integration
The plugin targets lwpe-ng and lwpectl; these options map directly to its flags and runtime control:

- **Hardware decoder:** `Automatic` is recommended and lwpe-ng picks zero-copy VAAPI on AMD GPUs/iGPUs automatically. You can also explicitly choose `AMD VAAPI (zero-copy)` (`--hwdec vaapi`), `AMD VAAPI (copy-back)` (`--hwdec vaapi-copy`), `NVIDIA NVDEC (copy-back)` (`--hwdec nvdec-copy`), or `Software decoding` (`--hwdec no`).
- **Pause On Any Window:** sends `--fullscreen-pause-any-window` so the wallpaper pauses while any non-minimized window is focused (Hyprland/niri tile windows without making them fullscreen) and resumes on an empty workspace. **Pause Only Tiled Windows** (on by default) also sends `--fullscreen-pause-tiled-only`, so floating windows that are not fullscreen/maximized do not pause the wallpaper. This is separate from **No Fullscreen Pause** and **Pause Only Active**.
- **Wallpaper Folder:** choose where generated screenshots/DMS wallpapers are stored in **Defaults → Custom Paths**; empty uses `~/.local/share/dux-lwpe-ng/wallpapers`.
- **Settings Window:** `Win+Shift+W` toggles the standalone settings window; pressing it again closes/destroys the window wherever it is, including on another workspace. On Hyprland, the **Pin** button pins the window like a pinned overlay (visible across workspaces/on top) and remembers the choice for the next open.
- **Visual Effects (lwpe-ng):** Default Flags and per-wallpaper Overrides include **Position X/Y**, **Flip X/Y**, **Playback Rate**, **Anti-aliasing (FXAA)**, **Image Filter** with **Filter Strength** (the 25 Wallpaper Engine LUT image filters such as Amber, Sunset, Color Boost), and color correction sliders for **Brightness**, **Contrast**, **Saturation**, and **Hue Shift**. Each maps to the corresponding `lwpe-ng` CLI flag; unchanged defaults emit no extra flags. With lwpe-ng these settings (plus FPS, volume, mouse/parallax) are sent live through the engine's runtime control socket (`lwpectl`), so changing them does not restart the wallpaper process. Switching scenes, changing scene properties, and changing scaling also happen live through `lwpectl scene` without a restart or black gap; only structural overrides such as audio mode, pause modes, decoder, particles, and audio processing still relaunch that output. Playback rate applies to scene animations/particles/scripts and videos; web wallpapers are not time-scaled.
- **Config file:** when lwpe-ng runtime control is available, the plugin launches each engine with `--no-config` and applies the effective Default Flags + per-wallpaper overrides explicitly, so a standalone `~/.config/lwpe-ng/lwpe.conf` never leaks into plugin-managed wallpapers. Scene properties (`--list-properties`) use the resolved `lwpe` command as well.
- **FPS:** the slider goes up to 240, so 165 Hz and higher monitors can use their full refresh rate. With lwpe-ng the compositor frame callbacks still cap the real rate at the display refresh.
- **Background layer:** the plugin always passes `--layer background`, and with lwpe-ng scenes render on the iGPU without waking a discrete NVIDIA GPU for video decode.

### Custom assets path (`--assets-dir`)
By default lwpe-ng auto-discovers the WallpaperEngine `assets` folder (shared textures/shaders). If your install lives elsewhere (non-standard Steam path, manual build), set **Assets Folder** under Custom Paths to point at it; the plugin passes it through as `--assets-dir`. Leave it empty for auto-discovery.

### Custom backgrounds folder
lwpe-ng resolves a scene by workshop id only from the standard Steam workshop dirs. To use scenes stored elsewhere, set **Backgrounds Folder** under Custom Paths to a directory of scene folders (e.g. `~/backgrounds`). When set, it becomes the authoritative source: Browse lists scenes from it, and every scene id is resolved against it and passed to `--bg` as a path (`<folder>/<id>`), so Steam Workshop discovery is bypassed entirely. Clear the folder to go back to Steam Workshop ids. An invalid folder (or one missing a configured scene) makes that scene fail to load, as expected. Manually-entered ids follow the same resolution; absolute paths are always used as-is.

### DMS wallpaper integration
The plugin owns and automatically registers a DMS wallpaper folder at `~/.local/share/dux-lwpe-ng/wallpapers` by default (recursive folders disabled). The folder can be changed under **Defaults → Custom Paths → Wallpaper Folder**; existing files and DMS registrations/wallpaper paths are moved to the new folder automatically. Installations upgrading from the old `~/.cache/DankMaterialShell/we_screenshots` location are migrated once on startup (old cache folder removed). The folder holds one image per installed scene, renamed to the scene id (`<sceneId>.jpg`), seeded from the scene's `preview.*` (and migrated from older `<output>-<sceneId>.jpg` captures). With **Generate Static Fallback** enabled, the live screenshot overwrites that scene's image and becomes the DMS background; span crops live in the `crops/` subfolder.

Choosing a scene in DMS's wallpaper picker (per monitor, or the shared wallpaper) switches lwpe-ng to that scene. The folder is reconciled against installed scenes every few seconds: newly subscribed scenes get an image, while deleted/unsubscribed scenes are removed from the folder, playlists and scene config, with active monitors falling back to a remaining scene. Don't put unrelated files in this folder — the plugin removes anything that does not match an installed scene.

### Power management and static fallback
**Pause on Power Saver** / **Pause on Battery** pause wallpapers when the system is on power-saver or unplugged. By default running processes are suspended in place (`SIGSTOP`), keeping the last rendered frame on screen with no CPU use, and resumed with `SIGCONT`.

When **Generate Static Fallback** is enabled (Defaults tab), the plugin keeps the live wallpaper running normally and additionally captures one screenshot per output into the managed DMS wallpaper folder; that screenshot is applied to the DMS background for lock screen/theme use. While paused, the live engine processes are stopped and the generated static image is shown instead; resuming relaunches the live wallpaper. Changes to scene, output or visual settings automatically refresh the fallback screenshot.

### IPC commands & keyboard shortcuts
Plugin on/off is built into DMS for every plugin:
```bash
dms ipc call plugins toggle dux-lwpe-ng
```

Scene rotation is exposed by this plugin under the `dux-lwpe-ng` IPC target:
```bash
dms ipc call dux-lwpe-ng next                      # advance (all monitors)
dms ipc call dux-lwpe-ng prev                      # previous (all monitors)
dms ipc call dux-lwpe-ng random                    # random scene (all monitors)
dms ipc call dux-lwpe-ng nextMonitor <monitor>     # same as above but targeted monitor
dms ipc call dux-lwpe-ng prevMonitor <monitor>     # same as above but targeted monitor
dms ipc call dux-lwpe-ng randomMonitor <monitor>   # same as above but targeted monitor
dms ipc call dux-lwpe-ng set <sceneId> <monitor>   # set a scene on a monitor ("*" = all monitors without their own)
dms ipc call dux-lwpe-ng list                      # show active wallpaper per monitor/group
dms ipc call dux-lwpe-ng picker                    # toggle the picker (targets the monitor it opens on)
dms ipc call dux-lwpe-ng pickerMonitor <monitor>   # toggle the picker for one monitor ("*" = all monitors)
dms ipc call dux-lwpe-ng playlistCreate <name>     # create an empty named playlist
dms ipc call dux-lwpe-ng playlistDelete <name>     # delete a named playlist (Default is protected)
dms ipc call dux-lwpe-ng playlistAdd <name> <id>   # add a scene to a named playlist
dms ipc call dux-lwpe-ng playlistRemove <name> <id> # remove a scene from a named playlist
dms ipc call dux-lwpe-ng playlistUse <name> <monitor> # activate a named playlist on a monitor ("*") or span group ("span:<id>")
dms ipc call dux-lwpe-ng spanList                  # list span groups (id, monitors, scene, playlist size)
dms ipc call dux-lwpe-ng spanSet <sceneId> <groupId> # set a span group's static scene (switches to span mode)
dms ipc call dux-lwpe-ng spanPlaylistAdd <groupId> <id>    # add a scene to a span group's rotation
dms ipc call dux-lwpe-ng spanPlaylistRemove <groupId> <id> # remove a scene from a span group's rotation
dms ipc call dux-lwpe-ng spanPlaylistUse <name> <groupId>  # activate a named playlist on a span group
dms ipc call dux-lwpe-ng settings                  # open the standalone plugin settings window
dms ipc call dux-lwpe-ng toggleSettings            # toggle the standalone plugin settings window
```

Quickshell's IPC matches argument counts exactly, so there is no optional-argument syntax — the "all monitors" and "one monitor" variants are separate commands. If a `<monitor>` belongs to a span group or inherits `*`, the right owner is resolved automatically.

DMS does not define shortcuts itself. Bind these in your window manager config:

**Hyprland** (`~/.config/hypr/hyprland.conf`):
```ini
bind = SUPER, W, exec, dms ipc call plugins toggle dux-lwpe-ng
bind = SUPER, N, exec, dms ipc call dux-lwpe-ng next
bind = SUPER SHIFT, N, exec, dms ipc call dux-lwpe-ng prev
```

**Niri** (`~/.config/niri/config.kdl`):
```kdl
Mod+W { spawn "sh" "-c" "dms ipc call plugins toggle dux-lwpe-ng"; }
Mod+N { spawn "sh" "-c" "dms ipc call dux-lwpe-ng next"; }
```

## Troubleshooting
- Span groups need lwpe-ng with `--screen-span` support; check `lwpe --help` (or `linux-wallpaperengine --help` if using the fallback command name).
- `--screen-span` requires Wayland `xdg-output-unstable-v1` support in the compositor for correct positioning.
- Static fallback generation writes one screenshot per output in the background while the live wallpaper keeps running. For span groups a single wide image is captured and cropped per monitor (`crops/<sceneId>-<monitor>.jpg`, ordered by screen position, sized to each monitor's native resolution) using ImageMagick (`magick`). Requires `magick`/ImageMagick for span crops; without it the whole wide image is applied to each monitor instead.
- The DMS wallpaper folder is reconciled every 5 seconds while the plugin is running; initial sync and scene-deletion cleanup happen on plugin startup. If the Steam workshop folder cannot be found the scene list is left untouched rather than cleared.
