import QtCore
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Services.UPower
import qs.Common
import qs.Services
import qs.Modules.Plugins
import "ui"
import "js/Utils.js" as Utils
import "js/CommandBuilder.js" as CommandBuilder

PluginComponent {
    id: root

    // Persisted config. These are one-way bindings from pluginData: mutation
    // functions below NEVER assign them. Every write goes through
    // pluginService.savePluginData(), which emits pluginDataChanged
    // synchronously, so pluginData (and these bindings) refresh before the
    // save call returns. This keeps the daemon, the settings page and the
    // picker coherent no matter which side wrote.
    property var monitorScenes: pluginData.monitorScenes || {}
    property var monitorPlaylists: pluginData.monitorPlaylists || {}
    property var namedPlaylists: pluginData.namedPlaylists || ({})
    property var namedPlaylistSettings: pluginData.namedPlaylistSettings || ({})
    property var activePlaylistNames: pluginData.activePlaylistNames || ({})
    property var pickerScrollPositions: pluginData.pickerScrollPositions || ({})
    property var spanGroups: pluginData.spanGroups || []
    property var defaultSettings: pluginData.defaultSettings || {}
    property string activeType: pluginData.activeType || "scene"
    property bool generateStaticWallpaper: pluginData.generateStaticWallpaper || false
    property bool prevGenerateStaticWallpaper: false
    property bool pauseOnPowerSaver: pluginData.pauseOnPowerSaver || false
    property bool pauseOnBattery: pluginData.pauseOnBattery || false
    property string assetsDir: pluginData.assetsDir || ""
    property string backgroundsDir: pluginData.backgroundsDir || ""
    property string wallpaperDir: pluginData.wallpaperDir || ""

    // Runtime-only state (not persisted, safe to assign imperatively)
    property var processes: ({})
    property var launchSettings: ({})
    property var launchScenes: ({})
    property var launchSignatures: ({})
    property var playlistIndices: ({})
    property var pendingLaunches: ({})
    property var pendingKillers: ({})
    property var rotationTimers: ({})
    property var processStartTimes: ({})
    property var crashCounts: ({})
    property var staticSignatures: ({})
    property var installedScenes: null
    property var sceneImages: ({})
    property bool managedScanning: false
    property bool managedScanPending: false
    property int dmsSyncSuppressed: 0
    property bool ready: false
    property bool haveMagick: false
    property string engineCommand: "lwpe"
    property bool useLwpectl: true
    property bool engineSupportsControl: false
    property bool paused: false
    property bool pickerOpen: false
    property var _settingsWindow: null
    property string _settingsWorkspaceKey: ""
    property string _activeManagedDir: ""
    property bool folderMigrating: false
    property var _pendingFolderMove: null

    readonly property var steamPaths: Utils.steamWorkshopCandidates(StandardPaths.writableLocation(StandardPaths.HomeLocation).toString())
    property string steamWorkshopPath: steamPaths[0]
    property int currentPathIndex: 0

    readonly property bool shouldPauseWallpaper: {
        if (pauseOnPowerSaver && typeof PowerProfiles !== "undefined" && PowerProfiles.profile === PowerProfile.PowerSaver) return true
        if (pauseOnBattery && BatteryService.batteryAvailable && !BatteryService.isPluggedIn) return true
        return false
    }

    onShouldPauseWallpaperChanged: {
        if (!ready) return
        if (shouldPauseWallpaper) {
            console.info("dux-lwpe-ng: Pausing wallpapers (power state change)")
            pauseOutputs()
        } else {
            console.info("dux-lwpe-ng: Resuming wallpapers (power state change)")
            resumeOutputs()
        }
    }

    onPluginDataChanged: {
        if (ready) syncDebounce.restart()
    }

    Timer {
        id: syncDebounce
        interval: 50
        repeat: false
        onTriggered: syncScenesWithData()
    }

    Timer {
        id: sceneWatchTimer
        interval: 5000
        repeat: true
        running: root.ready
        onTriggered: root.scanManagedWallpapers()
    }

    Connections {
        target: typeof SessionData !== "undefined" ? SessionData : null
        function onWallpaperRevisionChanged() { root.syncFromDmsWallpaper() }
        function onMonitorWallpaperRevisionsChanged() { root.syncFromDmsWallpaper() }
        function onWallpaperScopeRevisionChanged() { root.syncFromDmsWallpaper() }
    }

    // Crash recovery: relaunch outputs whose process died unexpectedly, with a
    // backoff guard (see weProc.onExited) so a scene that keeps crashing is not
    // respawned forever.
    Timer {
        id: processRestartTimer
        interval: 2000
        repeat: false
        onTriggered: syncScenesWithData()
    }

    Connections {
        target: Quickshell
        function onScreensChanged() {
            if (!ready) return
            syncDebounce.restart()
        }
    }

    onGenerateStaticWallpaperChanged: {
        if (prevGenerateStaticWallpaper !== generateStaticWallpaper && ready) {
            prevGenerateStaticWallpaper = generateStaticWallpaper
            if (!generateStaticWallpaper) {
                staticSignatures = ({})
            }
            syncScenesWithData()
        }
    }

    // assetsDir is global, not part of per-output settings, so the per-output change detection in
    // syncScenesWithData won't catch it. Force a relaunch so running processes pick up the new path.
    onAssetsDirChanged: {
        if (!ready) return
        stopAllOutputs()
        syncScenesWithData()
    }

    // Same reasoning: backgroundsDir changes how scene ids resolve to --bg, so relaunch everything.
    onBackgroundsDirChanged: {
        if (!ready) return
        stopAllOutputs()
        syncScenesWithData()
        scanManagedWallpapers()
    }

    onWallpaperDirChanged: {
        if (!ready) return
        const newDir = root.screenshotDir()
        const oldDir = root.folderMigrating ? managedFolderMigrateProcess.toDir : (root._activeManagedDir || newDir)
        if (newDir === oldDir) return
        root.startManagedFolderMigration(oldDir, newDir, root.isPluginOwnedFolder(oldDir))
    }

    // BEGIN WallpaperFolderHelpers
    function wallpaperFolderDefault(dataHome) {
        var base = String(dataHome || "")
        if (base.indexOf("file://") === 0) base = base.substring(7)
        return base.replace(/\/+$/, "") + "/dux-lwpe-ng/wallpapers"
    }

    function wallpaperFolderLegacy(cacheHome) {
        var base = String(cacheHome || "")
        if (base.indexOf("file://") === 0) base = base.substring(7)
        return base.replace(/\/+$/, "") + "/DankMaterialShell/we_screenshots"
    }

    function rewriteManagedFolders(folders, oldDir, newDir) {
        if (!newDir) return Array.isArray(folders) ? folders : []
        var next = []
        var hasNew = false
        var list = Array.isArray(folders) ? folders : []
        for (var i = 0; i < list.length; ++i) {
            var folder = list[i]
            if (!folder || !folder.path || folder.path === oldDir) continue
            if (folder.path === newDir) {
                if (hasNew) continue
                next.push(Object.assign({}, folder, { recursive: false }))
                hasNew = true
            } else {
                next.push(folder)
            }
        }
        if (!hasNew) {
            next.push({ path: newDir, recursive: false, hidden: false, appearance: "" })
        }
        return next
    }

    function rewriteManagedSelection(selection, oldDir, newDir) {
        if (!newDir || !Array.isArray(selection)) return Array.isArray(selection) ? selection : []
        var next = []
        for (var i = 0; i < selection.length; ++i) {
            var path = selection[i] === oldDir ? newDir : selection[i]
            if (next.indexOf(path) < 0) next.push(path)
        }
        if (selection.length > 0 && next.indexOf(newDir) < 0) next.push(newDir)
        return next
    }

    function replaceManagedPath(path, oldDir, newDir) {
        if (!path || !oldDir || !newDir || oldDir === newDir) return path
        var oldPrefix = oldDir.replace(/\/+$/, "") + "/"
        var newPrefix = newDir.replace(/\/+$/, "") + "/"
        return String(path).indexOf(oldPrefix) === 0 ? newPrefix + String(path).substring(oldPrefix.length) : path
    }
    // END WallpaperFolderHelpers

    function getSceneSettings(sceneId) {
        const allSettings = pluginData.sceneSettings || {}
        return allSettings[sceneId] || {}
    }

    function getOutputSettings(owner, sceneId) {
        // Two layers only: global Default Flags, then per-wallpaper overrides.
        const merged = Object.assign({}, pluginData.defaultSettings || {})
        if (merged.pauseOnTiledOnly === undefined)
            merged.pauseOnTiledOnly = true
        const scene = getSceneSettings(sceneId) || {}
        merged.properties = scene.properties || {}
        if (scene.overrides && typeof scene.overrides === "object") {
            Object.assign(merged, scene.overrides)
        }
        return merged
    }

    // BEGIN LiveSettings
    function liveSettingsPatch(oldSettings, newSettings, ignoreProperties, ignoreScaling) {
        const old = oldSettings || {}
        const cur = newSettings || {}
        const defaults = {
            scaling: "default", hwdec: "auto", silent: true, screenshotDelay: 5,
            disableParticles: false, noFullscreenPause: false, fullscreenPauseOnlyActive: false,
            pauseOnAnyWindow: false, pauseOnTiledOnly: true, noAutoMute: false, noAudioProcessing: false,
            positionX: 0, positionY: 0, flipX: false, flipY: false, playbackRate: 100,
            antialias: false, imageFilter: "", filterStrength: 100, brightness: 100,
            contrast: 100, saturation: 100, hueShift: 0, fps: 30, volume: 50,
            disableMouse: false, disableParallax: false
        }
        function val(settings, key) {
            const value = settings[key]
            return value === undefined ? defaults[key] : value
        }
        const liveKeys = [
            "positionX", "positionY", "flipX", "flipY", "playbackRate", "antialias",
            "imageFilter", "filterStrength", "brightness", "contrast", "saturation", "hueShift",
            "fps", "volume", "disableMouse", "disableParallax"
        ]
        const ignoredKeys = ["screenshotDelay"]
        const restartKeys = [
            "scaling", "hwdec", "silent", "disableParticles",
            "noFullscreenPause", "fullscreenPauseOnlyActive", "pauseOnAnyWindow", "pauseOnTiledOnly",
            "noAutoMute", "noAudioProcessing"
        ]
        function restartSignature(settings) {
            const signature = {}
            for (const key of restartKeys) {
                if (ignoreScaling && key === "scaling") continue
                signature[key] = val(settings, key)
            }
            signature.properties = ignoreProperties ? {} : (settings.properties || {})
            for (const key of Object.keys(settings)) {
                if (restartKeys.indexOf(key) === -1 && liveKeys.indexOf(key) === -1
                        && key !== "properties" && ignoredKeys.indexOf(key) === -1)
                    signature["extra:" + key] = settings[key]
            }
            return signature
        }
        if (!Utils.deepEqual(restartSignature(old), restartSignature(cur)))
            return { restart: true, args: [] }

        const args = []
        function change(key, engineKey, convert) {
            const oldValue = val(old, key)
            const newValue = val(cur, key)
            if (oldValue === newValue) return
            args.push(engineKey, String(convert(newValue)))
        }
        const boolString = value => value ? "true" : "false"
        const scaled = value => Number(value) / 100
        change("positionX", "position_x", scaled)
        change("positionY", "position_y", scaled)
        change("flipX", "flip_x", boolString)
        change("flipY", "flip_y", boolString)
        change("playbackRate", "playback_rate", scaled)
        change("antialias", "antialias", value => value ? "fxaa" : "off")
        change("imageFilter", "image_filter", value => String(value || "").trim())
        change("filterStrength", "filter_strength", scaled)
        change("brightness", "brightness", scaled)
        change("contrast", "contrast", scaled)
        change("saturation", "saturation", scaled)
        change("hueShift", "hue_shift", value => Number(value))
        change("fps", "fps", value => Math.round(Number(value)))
        change("volume", "volume", value => Math.round(Number(value)))
        change("disableMouse", "disable_mouse", boolString)
        change("disableParallax", "disable_parallax", boolString)
        return { restart: false, args: args }
    }

    function sceneSettingsPatch(oldSettings, newSettings) {
        return liveSettingsPatch(oldSettings, newSettings, true, true)
    }
    // END LiveSettings

    // BEGIN EngineProbe
    function parseEngineProbe(output) {
        const result = { engineCommand: "linux-wallpaperengine", useLwpectl: false, supportsControl: false }
        const lines = String(output || "").split("\n")
        for (const line of lines) {
            const text = line.trim()
            if (text === "ENGINE=lwpe" || text === "ENGINE=linux-wallpaperengine")
                result.engineCommand = text.slice(7)
            else if (text === "CTL=1")
                result.useLwpectl = true
            else if (text === "CONTROL=1")
                result.supportsControl = true
        }
        return result
    }
    // END EngineProbe

    function controlArguments(pid, subcommand, args) {
        const prefix = root.useLwpectl ? ["lwpectl"] : [root.engineCommand, "ctl"]
        return prefix.concat(["--pid", String(pid), subcommand]).concat(args)
    }

    function buildCommandArgs(options) {
        const args = CommandBuilder.buildCommandArgs(Object.assign({}, options, { engineCommand: root.engineCommand }))
        if (root.engineSupportsControl && args.indexOf("--no-config") === -1) args.push("--no-config")
        const settings = options.settings || {}
        const addFlag = (flag, value) => {
            if (args.indexOf(flag) === -1) args.push(flag, value)
        }
        const numberSetting = (value, fallback) => {
            const parsed = Number(value)
            return Number.isFinite(parsed) ? parsed : fallback
        }
        if (settings.pauseOnAnyWindow && settings.pauseOnTiledOnly
                && args.indexOf("--fullscreen-pause-tiled-only") === -1)
            args.push("--fullscreen-pause-tiled-only")
        const positionX = numberSetting(settings.positionX, 0)
        const positionY = numberSetting(settings.positionY, 0)
        if (positionX !== 0) addFlag("--position-x", String(positionX / 100))
        if (positionY !== 0) addFlag("--position-y", String(positionY / 100))
        if (settings.flipX && args.indexOf("--flip-x") === -1) args.push("--flip-x")
        if (settings.flipY && args.indexOf("--flip-y") === -1) args.push("--flip-y")
        const playbackRate = numberSetting(settings.playbackRate, 100)
        if (playbackRate !== 100) addFlag("--playback-rate", String(playbackRate / 100))
        if (settings.antialias) addFlag("--antialias", "fxaa")
        const imageFilter = String(settings.imageFilter || "").trim()
        if (imageFilter !== "") {
            addFlag("--image-filter", imageFilter)
            const filterStrength = numberSetting(settings.filterStrength, 100)
            if (filterStrength !== 100) addFlag("--filter-strength", String(filterStrength / 100))
        }
        const brightness = numberSetting(settings.brightness, 100)
        if (brightness !== 100) addFlag("--brightness", String(brightness / 100))
        const contrast = numberSetting(settings.contrast, 100)
        if (contrast !== 100) addFlag("--contrast", String(contrast / 100))
        const saturation = numberSetting(settings.saturation, 100)
        if (saturation !== 100) addFlag("--saturation", String(saturation / 100))
        const hueShift = numberSetting(settings.hueShift, 0)
        if (hueShift !== 0) addFlag("--hue-shift", String(hueShift))
        return args
    }

    function connectedMonitors() {
        return Quickshell.screens.map(s => s.name)
    }

    // A span group only renders when at least one of its monitors is
    // connected; stale groups (e.g. a docked-mode config while undocked)
    // are NOT active and must not be reported as such anywhere.
    function spanGroupIsLive(group) {
        const monitors = (group && Array.isArray(group.monitors)) ? group.monitors : []
        const connected = connectedMonitors()
        for (let i = 0; i < monitors.length; ++i) {
            if (connected.indexOf(monitors[i]) >= 0) return true
        }
        return false
    }

    function spanGroupById(id) {
        const groups = spanGroups || []
        for (let i = 0; i < groups.length; ++i) {
            if (groups[i].id === id) return groups[i]
        }
        return null
    }

    function ownerPlaylist(owner) {
        if (!owner) return null
        if (owner.indexOf("span:") === 0) {
            const g = spanGroupById(owner.slice(5))
            const p = g ? (g.playlist || []) : []
            return (Array.isArray(p) && p.length > 0) ? p : null
        }
        const p = monitorPlaylists[owner]
        return (Array.isArray(p) && p.length > 0) ? p : null
    }

    function ownerStaticScene(owner) {
        if (!owner) return ""
        if (owner.indexOf("span:") === 0) {
            const g = spanGroupById(owner.slice(5))
            return g ? (g.scene || "") : ""
        }
        return monitorScenes[owner] || ""
    }

    function hasConfig(owner) {
        if (!owner) return false
        if (activeType === "span") {
            return false
        }
        if (activeType === "scene") {
            return !!ownerStaticScene(owner)
        }
        return !!ownerPlaylist(owner)
    }

    function setPlaylistIndex(owner, idx) {
        const indices = Object.assign({}, playlistIndices)
        indices[owner] = idx
        playlistIndices = indices
    }

    // Rotation interval/shuffle are resolved per owner: from the named
    // playlist the owner currently uses, falling back to the global defaults.
    function defaultIntervalMinutes() {
        const v = pluginData.playlistIntervalMinutes
        return Math.max(0, Math.round(Number(v !== undefined ? v : 5)))
    }

    function defaultShuffle() {
        return pluginData.playlistShuffle === true
    }

    function ownerIntervalMinutes(owner) {
        const name = (pluginData.activePlaylistNames || {})[owner]
        if (name !== undefined) {
            const settings = (pluginData.namedPlaylistSettings || {})[name]
            if (settings && settings.intervalMinutes !== undefined) {
                return Math.max(0, Math.round(Number(settings.intervalMinutes)))
            }
        }
        return defaultIntervalMinutes()
    }

    function ownerShuffle(owner) {
        const name = (pluginData.activePlaylistNames || {})[owner]
        if (name !== undefined) {
            const settings = (pluginData.namedPlaylistSettings || {})[name]
            if (settings && settings.shuffle !== undefined) {
                return settings.shuffle === true
            }
        }
        return defaultShuffle()
    }

    function ownerCurrentScene(owner, persist) {
        const isSpan = owner && owner.indexOf("span:") === 0
        const usePlaylist = isSpan ? !!ownerPlaylist(owner) : (activeType === "playlist")
        if (usePlaylist) {
            const playlist = ownerPlaylist(owner)
            if (playlist) {
                let idx = playlistIndices[owner]
                if (idx === undefined || idx < 0 || idx >= playlist.length) {
                    idx = ownerShuffle(owner) ? Math.floor(Math.random() * playlist.length) : 0
                    if (persist !== false) setPlaylistIndex(owner, idx)
                }
                return playlist[idx]
            }
        }
        return ownerStaticScene(owner)
    }

    function resolveOwner(monitor) {
        if (hasConfig(monitor)) return monitor
        if (hasConfig("*")) return "*"
        return ""
    }

    function computeOutputs() {
        const connected = connectedMonitors()
        const connSet = {}
        for (const m of connected) connSet[m] = true

        const outputs = []

        if (activeType === "span") {
            const groups = spanGroups || []
            for (let i = 0; i < groups.length; ++i) {
                const g = groups[i]
                const raw = (g && g.monitors) ? g.monitors : []
                const seen = {}
                const monitors = []
                for (const m of raw) {
                    if (connSet[m] && !seen[m]) { seen[m] = true; monitors.push(m) }
                }
                if (monitors.length === 0) continue

                const key = "span:" + g.id
                if (monitors.length === 1) {
                    outputs.push({ key: key, kind: "single", monitors: monitors, owner: key, groupId: g.id })
                } else {
                    outputs.push({ key: key, kind: "span", monitors: monitors.slice().sort(), owner: key, groupId: g.id })
                }
            }
            return outputs
        }

        for (const m of connected) {
            const owner = resolveOwner(m)
            if (!owner) continue
            outputs.push({ key: m, kind: "single", monitors: [m], owner: owner })
        }
        return outputs
    }

    function screenArgsForOutput(output) {
        if (output.kind === "span") {
            return { mode: "span", flag: "screen-span", value: output.monitors.slice().sort().join(",") }
        }
        return { mode: "root", flag: "screen-root", value: output.monitors[0] }
    }

    function hasActivePlaylist(owner) {
        const p = ownerPlaylist(owner)
        return !!(p && p.length > 1)
    }

    function collectActiveOwners() {
        const outputs = computeOutputs()
        const owners = []
        const seen = {}
        for (const o of outputs) {
            if (ownerPlaylist(o.owner) && !seen[o.owner]) { seen[o.owner] = true; owners.push(o.owner) }
        }
        return owners
    }

    function normalizeOwner(monitor) {
        if (!monitor) return ""
        if (monitor === "*") return "*"
        const outputs = computeOutputs()
        for (const o of outputs) {
            if (o.monitors.indexOf(monitor) >= 0) return o.owner
        }
        return monitor
    }

    // Accept "*", a monitor name, or a raw "span:<groupId>". Monitor names are
    // used AS-IS: activating a playlist on a monitor that currently belongs to
    // a span group must switch to playlist mode for that monitor — redirecting
    // through the span owner would silently overwrite the span group's
    // rotation and stay in span mode. Span targets are always explicit.
    function resolveOwnerArg(monitorArg) {
        if (!monitorArg || monitorArg === "*") return "*"
        return monitorArg
    }

    // Store adapter for the shared playlist/span mutations in Utils.js. Loads
    // read live pluginData; saves refresh pluginData synchronously.
    function store() {
        return {
            load: function (key, fallback) {
                const value = pluginData[key]
                return value === undefined ? fallback : value
            },
            save: function (key, value) {
                saveKey(key, value)
            }
        }
    }

    function saveKey(key, value) {
        if (pluginService && pluginService.savePluginData) {
            pluginService.savePluginData(pluginId, key, value)
        }
    }

    function scanManagedWallpapers() {
        if (!root.ready || root.folderMigrating) return
        if (root.managedScanning) {
            root.managedScanPending = true
            return
        }
        const source = root.backgroundsDir || root.steamWorkshopPath
        if (!source) return
        root.managedScanning = true
        managedScanProcess.source = source
        managedScanProcess.dir = root.screenshotDir()
        managedScanProcess.output = ""
        managedScanProcess.command = ["bash", "-c", Utils.syncWallpapersScript, "bash", source, managedScanProcess.dir]
        managedScanProcess.running = true
    }

    readonly property string folderMigrationScript: 'set -e\nsrc="$1"; dst="$2"; remove_old="$3"\nmkdir -p -- "$dst"\nif [ -d "$src" ] && [ "$src" != "$dst" ]; then\n  cp -a -n -- "$src"/. "$dst"/\n  if [ "$remove_old" = "1" ]; then rm -rf -- "$src"; fi\nfi'

    function isPluginOwnedFolder(dir) {
        if (!dir) return false
        return dir === root.legacyScreenshotDir() || dir === root.defaultScreenshotDir()
    }

    function startManagedFolderMigration(fromDir, toDir, removeOld) {
        if (!fromDir || !toDir) {
            root.scanManagedWallpapers()
            return
        }
        if (fromDir === toDir) {
            root._activeManagedDir = toDir
            root.folderMigrating = false
            root.scanManagedWallpapers()
            return
        }
        if (root.folderMigrating) {
            root._pendingFolderMove = { fromDir: fromDir, toDir: toDir, removeOld: removeOld }
            return
        }
        root.folderMigrating = true
        root.staticSignatures = ({})
        managedFolderMigrateProcess.fromDir = fromDir
        managedFolderMigrateProcess.toDir = toDir
        managedFolderMigrateProcess.removeOld = removeOld
        managedFolderMigrateProcess.command = [
            "bash", "-c", root.folderMigrationScript, "bash",
            fromDir, toDir, removeOld ? "1" : "0"
        ]
        managedFolderMigrateProcess.running = true
    }

    function applyManagedFolderMove(oldDir, newDir) {
        if (typeof SessionData === "undefined" || !oldDir || !newDir || oldDir === newDir) return
        root.dmsSyncSuppressed++
        try {
            SessionData.set("wallpaperFolders", rewriteManagedFolders(SessionData.wallpaperFolders, oldDir, newDir))
            SessionData.set("wallpaperFolderSelection", rewriteManagedSelection(SessionData.wallpaperFolderSelection, oldDir, newDir))
            const globalPath = replaceManagedPath(SessionData.wallpaperPath, oldDir, newDir)
            if (globalPath && globalPath !== SessionData.wallpaperPath) root.setDmsGlobalWallpaper(globalPath)
            if (SessionData.perMonitorWallpaper) {
                for (const m of root.connectedMonitors()) {
                    const oldPath = SessionData.getMonitorWallpaper(m)
                    const newPath = replaceManagedPath(oldPath, oldDir, newDir)
                    if (newPath && newPath !== oldPath) root.setDmsMonitorWallpaper(m, newPath, false)
                }
            }
        } finally {
            root.dmsSyncSuppressed--
        }
    }

    function applyManagedScan(text) {
        const lines = (text || "").split("\n")
        const scenes = []
        const images = {}
        for (const line of lines) {
            const trimmed = line.trim()
            if (!trimmed) continue
            const sep = trimmed.indexOf("|")
            const id = sep >= 0 ? trimmed.slice(0, sep) : trimmed
            if (!id) continue
            scenes.push(id)
            if (sep >= 0) {
                const file = trimmed.slice(sep + 1).trim()
                if (file) images[id] = file
            }
        }
        scenes.sort()
        const changed = !Utils.deepEqual(scenes, root.installedScenes)
        root.installedScenes = scenes
        root.sceneImages = images
        root.ensureManagedFolderRegistered()
        if (changed) {
            console.info("dux-lwpe-ng: Installed scenes:", scenes.join(",") || "(none)")
            root.cleanupMissingScenes()
        }
        root.repairManagedDmsWallpapers()
    }

    function ensureManagedFolderRegistered() {
        if (typeof SessionData === "undefined" || typeof SessionData.set !== "function") return
        const dir = root.screenshotDir()
        const folders = Array.isArray(SessionData.wallpaperFolders) ? SessionData.wallpaperFolders : []
        const existing = folders.find(f => f && f.path === dir)
        if (!existing) {
            SessionData.set("wallpaperFolders", folders.concat([{
                "path": dir,
                "recursive": false,
                "hidden": false,
                "appearance": ""
            }]))
            console.info("dux-lwpe-ng: Registered DMS wallpaper folder", dir)
        } else if (existing.recursive) {
            SessionData.set("wallpaperFolders", folders.map(f => f && f.path === dir ? Object.assign({}, f, { "recursive": false }) : f))
        }
        const selection = Array.isArray(SessionData.wallpaperFolderSelection) ? SessionData.wallpaperFolderSelection : []
        if (selection.length > 0 && selection.indexOf(dir) < 0) {
            SessionData.set("wallpaperFolderSelection", selection.concat([dir]))
        }
    }

    function cleanupMissingScenes() {
        const scenes = root.installedScenes
        if (!Array.isArray(scenes)) return
        const installed = {}
        for (const id of scenes) installed[id] = true
        const fallback = scenes.length > 0 ? scenes[0] : ""

        const named = pluginData.namedPlaylists || {}
        const nextNamed = {}
        let namedChanged = false
        for (const name of Object.keys(named)) {
            const old = Array.isArray(named[name]) ? named[name] : []
            const list = old.filter(id => !!installed[id])
            if (list.length !== old.length) namedChanged = true
            nextNamed[name] = list
        }
        if (namedChanged) root.saveKey("namedPlaylists", nextNamed)

        const playlists = pluginData.monitorPlaylists || {}
        const nextPlaylists = {}
        let playlistsChanged = false
        for (const owner of Object.keys(playlists)) {
            const old = Array.isArray(playlists[owner]) ? playlists[owner] : []
            const list = old.filter(id => !!installed[id])
            if (list.length !== old.length) playlistsChanged = true
            if (list.length > 0) nextPlaylists[owner] = list
        }
        if (playlistsChanged) root.saveKey("monitorPlaylists", nextPlaylists)

        const groups = Utils.cloneSpanGroups(Utils.spanGroupsIn(store()))
        let groupsChanged = false
        for (const g of groups) {
            const oldLen = g.playlist.length
            g.playlist = g.playlist.filter(id => !!installed[id])
            if (g.playlist.length !== oldLen) groupsChanged = true
            if (g.scene && !installed[g.scene]) {
                g.scene = g.playlist.length > 0 ? g.playlist[0] : fallback
                groupsChanged = true
            }
        }
        if (groupsChanged) root.saveKey("spanGroups", groups)

        const activeNames = Object.assign({}, pluginData.activePlaylistNames || {})
        let activeNamesChanged = false
        for (const owner of Object.keys(activeNames)) {
            if (Utils.ownerIsSpan(owner)) {
                const group = groups.find(g => "span:" + g.id === owner)
                if (!group || group.playlist.length === 0) {
                    delete activeNames[owner]
                    activeNamesChanged = true
                }
            } else if (!nextPlaylists[owner] || nextPlaylists[owner].length === 0) {
                delete activeNames[owner]
                activeNamesChanged = true
            }
        }
        if (activeNamesChanged) root.saveKey("activePlaylistNames", activeNames)

        const scenesCfg = Object.assign({}, pluginData.monitorScenes || {})
        let scenesChanged = false
        if (scenesCfg["*"] !== undefined && !installed[scenesCfg["*"]]) {
            if (fallback) scenesCfg["*"] = fallback
            else delete scenesCfg["*"]
            scenesChanged = true
        }
        for (const owner of Object.keys(scenesCfg)) {
            if (owner === "*") continue
            if (installed[scenesCfg[owner]]) continue
            if (scenesCfg["*"] !== undefined) {
                delete scenesCfg[owner]
            } else if (fallback) {
                scenesCfg[owner] = fallback
            } else {
                delete scenesCfg[owner]
            }
            scenesChanged = true
        }
        if (scenesChanged) root.saveKey("monitorScenes", scenesCfg)

        const activeTypeNow = pluginData.activeType || "scene"
        if (activeTypeNow === "playlist") {
            const anyPlaylist = Object.keys(nextPlaylists).some(owner => nextPlaylists[owner].length > 0) ||
                groups.some(g => g.playlist.length > 0)
            if (!anyPlaylist) root.saveKey("activeType", "scene")
        }
        if (namedChanged || playlistsChanged || groupsChanged || activeNamesChanged || scenesChanged) {
            console.info("dux-lwpe-ng: Cleaned up unsubscribed scenes")
        }
    }

    function expectedManagedImagePath(sceneId) {
        if (!sceneId) return ""
        const file = (root.sceneImages || {})[sceneId]
        return file ? root.screenshotDir() + "/" + file : ""
    }

    function isManagedFolderPath(path) {
        return !!path && typeof path === "string" && path.indexOf(root.screenshotDir() + "/") === 0
    }

    function sceneIdFromManagedPath(path) {
        if (!root.isManagedFolderPath(path)) return ""
        const rest = path.substring(root.screenshotDir().length + 1)
        if (!rest || rest.indexOf("/") >= 0) return ""
        const dot = rest.lastIndexOf(".")
        return dot > 0 ? rest.substring(0, dot) : rest
    }

    function sceneForMonitorDms(monitor) {
        if (root.activeType === "span") {
            const groups = root.spanGroups || []
            for (let i = 0; i < groups.length; ++i) {
                const g = groups[i]
                if (g && Array.isArray(g.monitors) && g.monitors.indexOf(monitor) >= 0) {
                    return root.ownerCurrentScene("span:" + g.id)
                }
            }
            return ""
        }
        const owner = root.resolveOwner(monitor)
        return owner ? root.ownerCurrentScene(owner) : ""
    }

    function repairManagedDmsWallpapers() {
        if (typeof SessionData === "undefined" || typeof SessionData.setWallpaper !== "function") return
        const dir = root.screenshotDir()
        if (!SessionData.perMonitorWallpaper) {
            const path = SessionData.wallpaperPath
            if (path && root.isManagedFolderPath(path) && path.substring(dir.length + 1).indexOf("/") < 0) {
                let sceneId = ""
                if (root.activeType === "span") {
                    const groups = root.spanGroups || []
                    if (groups.length > 0) sceneId = root.ownerCurrentScene("span:" + groups[0].id)
                } else {
                    sceneId = root.ownerCurrentScene("*")
                }
                const expected = root.expectedManagedImagePath(sceneId)
                if (expected !== path) root.setDmsGlobalWallpaper(expected)
            }
            return
        }
        for (const m of root.connectedMonitors()) {
            const path = SessionData.getMonitorWallpaper(m)
            if (!path || !root.isManagedFolderPath(path)) continue
            const rest = path.substring(dir.length + 1)
            if (rest.indexOf("/") >= 0) continue
            const expected = root.expectedManagedImagePath(root.sceneForMonitorDms(m))
            if (expected !== path) root.setDmsMonitorWallpaper(m, expected, false)
        }
    }

    function setDmsMonitorWallpaper(monitor, path, ensurePerMonitor) {
        root.dmsSyncSuppressed++
        try {
            if (ensurePerMonitor !== false && !SessionData.perMonitorWallpaper) {
                SessionData.setPerMonitorWallpaper(true)
            }
            SessionData.setMonitorWallpaper(monitor, path)
        } finally {
            root.dmsSyncSuppressed--
        }
    }

    function setDmsGlobalWallpaper(path) {
        root.dmsSyncSuppressed++
        try {
            SessionData.setWallpaper(path)
        } finally {
            root.dmsSyncSuppressed--
        }
    }

    function ensureDmsPerMonitorWallpaper() {
        if (SessionData.perMonitorWallpaper) return
        root.dmsSyncSuppressed++
        try {
            SessionData.setPerMonitorWallpaper(true)
        } finally {
            root.dmsSyncSuppressed--
        }
    }

    function hasPerMonitorSceneOverrides() {
        const scenes = pluginData.monitorScenes || {}
        for (const m of root.connectedMonitors()) {
            if (scenes[m] !== undefined) return true
        }
        return false
    }

    function syncFromDmsWallpaper() {
        if (!root.ready || root.dmsSyncSuppressed > 0 || root.installedScenes === null) return
        if (typeof SessionData === "undefined") return
        const installed = {}
        for (const id of root.installedScenes) installed[id] = true

        if (!SessionData.perMonitorWallpaper) {
            const sceneId = root.sceneIdFromManagedPath(SessionData.wallpaperPath)
            if (!sceneId || !installed[sceneId]) return
            const already = root.activeType === "scene" &&
                (pluginData.monitorScenes || {})["*"] === sceneId &&
                !root.hasPerMonitorSceneOverrides()
            if (already) return
            console.info("dux-lwpe-ng: DMS selected scene", sceneId, "for all monitors")
            root.setSceneForAllMonitors(sceneId)
            return
        }

        const changes = []
        for (const m of root.connectedMonitors()) {
            const sceneId = root.sceneIdFromManagedPath(SessionData.getMonitorWallpaper(m))
            if (!sceneId || !installed[sceneId]) continue
            if (root.activeType === "scene") {
                const owner = root.resolveOwner(m) || m
                if (root.ownerStaticScene(owner) === sceneId) continue
            }
            changes.push({ monitor: m, sceneId: sceneId })
        }
        if (changes.length === 0) return

        const scenes = Object.assign({}, pluginData.monitorScenes || {})
        for (const change of changes) {
            console.info("dux-lwpe-ng: DMS selected scene", change.sceneId, "for", change.monitor)
            scenes[change.monitor] = change.sceneId
        }
        root.saveKey("monitorScenes", scenes)
        if (root.activeType !== "scene") root.saveKey("activeType", "scene")
    }

    function discoverSteamPath() {
        currentPathIndex = 0
        checkNextPath()
    }

    function checkNextPath() {
        if (currentPathIndex >= steamPaths.length) {
            return
        }

        const testPath = steamPaths[currentPathIndex]
        pathCheckProcess.testPath = testPath
        pathCheckProcess.command = ["test", "-d", testPath]
        pathCheckProcess.running = true
    }

    // Apply a static scene to an owner. "*" keeps per-monitor overrides (they
    // win over "*" by design); span owners write the group's scene and switch
    // to span mode (the same global-mode switch the settings Span tab makes).
    // No manual relaunch bookkeeping here: the saves themselves trigger the
    // reactive sync chain; stopAllOutputs just kills the old processes now.
    function setSceneForOwner(sceneId, owner) {
        if (!sceneId) return "ERROR: scene id required"
        if (!pluginService || !pluginService.savePluginData) return "ERROR: plugin service unavailable"
        const target = owner || "*"

        if (Utils.ownerIsSpan(target)) {
            const groups = Utils.cloneSpanGroups(Utils.spanGroupsIn(store()))
            let found = false
            for (let i = 0; i < groups.length; ++i) {
                if (groups[i].id === Utils.spanGroupId(target)) {
                    groups[i].scene = sceneId
                    found = true
                    break
                }
            }
            if (!found) return "ERROR: span group " + Utils.spanGroupId(target) + " not found"
            saveKey("spanGroups", groups)
            saveKey("activeType", "span")
        } else {
            const scenes = Object.assign({}, pluginData.monitorScenes || {})
            scenes[target] = sceneId
            saveKey("monitorScenes", scenes)
            saveKey("activeType", "scene")
        }
        console.info("dux-lwpe-ng: Applying scene", sceneId, "to", target)
        return "OK"
    }

    // Explicit "apply to all monitors": unlike setSceneForOwner("*"), this
    // WIPES per-monitor scene overrides so every monitor actually renders the
    // picked scene (per-monitor scenes win over "*" in scene mode).
    function setSceneForAllMonitors(sceneId) {
        if (!sceneId) return "ERROR: scene id required"
        if (!pluginService || !pluginService.savePluginData) return "ERROR: plugin service unavailable"
        const scenes = Object.assign({}, pluginData.monitorScenes || {})
        scenes["*"] = sceneId
        for (const monitor of connectedMonitors()) delete scenes[monitor]
        saveKey("monitorScenes", scenes)
        saveKey("activeType", "scene")
        console.info("dux-lwpe-ng: Applying scene", sceneId, "to all monitors (cleared per-monitor overrides)")
        return "OK"
    }

    function createNamedPlaylist(name) {
        const result = Utils.createNamedPlaylist(store(), name, { intervalMinutes: defaultIntervalMinutes(), shuffle: defaultShuffle() })
        if (!result.ok) return "ERROR: " + result.error
        console.info("dux-lwpe-ng: Created playlist", String(name).trim())
        return "OK"
    }

    function deleteNamedPlaylist(name) {
        const result = Utils.deleteNamedPlaylist(store(), name)
        if (!result.ok) return "ERROR: " + result.error
        console.info("dux-lwpe-ng: Deleted playlist", name)
        return "OK"
    }

    function addSceneToNamedPlaylist(sceneId, name) {
        const result = Utils.addSceneToNamedPlaylist(store(), sceneId, name)
        if (!result.ok) return "ERROR: " + result.error
        console.info("dux-lwpe-ng: Added scene", sceneId, "to playlist", name)
        return "OK"
    }

    function removeSceneFromNamedPlaylist(sceneId, name) {
        const result = Utils.removeSceneFromNamedPlaylist(store(), sceneId, name)
        if (!result.ok) return "ERROR: " + result.error
        console.info("dux-lwpe-ng: Removed scene", sceneId, "from playlist", name)
        return "OK"
    }

    function saveNamedPlaylistSettings(name, intervalMinutes, shuffle) {
        const result = Utils.saveNamedPlaylistSettings(store(), name, intervalMinutes, shuffle)
        if (!result.ok) return "ERROR: " + result.error
        return "OK"
    }

    function useNamedPlaylist(name, monitorArg) {
        const target = resolveOwnerArg(monitorArg)
        const result = Utils.useNamedPlaylistForOwner(store(), name, target)
        if (!result.ok) return "ERROR: " + result.error
        console.info("dux-lwpe-ng: Using playlist", name, "for", target)
        return "OK"
    }

    function addSceneToSpanGroup(groupId, sceneId) {
        const result = Utils.addSceneToSpanGroup(store(), groupId, sceneId)
        if (!result.ok) return "ERROR: " + result.error
        console.info("dux-lwpe-ng: Added scene", sceneId, "to span group", groupId)
        return "OK"
    }

    function removeSceneFromSpanGroup(groupId, sceneId) {
        const result = Utils.removeSceneFromSpanGroup(store(), groupId, sceneId)
        if (!result.ok) return "ERROR: " + result.error
        console.info("dux-lwpe-ng: Removed scene", sceneId, "from span group", groupId)
        return "OK"
    }

    function currentSettingsWorkspaceKey() {
        if (typeof CompositorService === "undefined" || !CompositorService.isHyprland)
            return ""
        let special = ""
        try {
            special = CompositorService.hyprlandVisibleSpecialWorkspaceOnScreen(
                CompositorService.getFocusedScreenName()) || ""
        } catch (e) {}
        if (special !== "")
            return "special:" + special
        let normal = ""
        try {
            if (typeof Hyprland !== "undefined" && Hyprland.focusedWorkspace)
                normal = String(Hyprland.focusedWorkspace.name || Hyprland.focusedWorkspace.id || "")
        } catch (e) {}
        return "normal:" + normal
    }

    function destroySettingsWindow() {
        root.destroySettingsWindow();
        root._settingsWorkspaceKey = "";
    }

    function openSettingsWindow() {
        const workspaceKey = root.currentSettingsWorkspaceKey();
        if (root._settingsWindow && root._settingsWorkspaceKey !== "" && workspaceKey !== ""
                && root._settingsWorkspaceKey !== workspaceKey) {
            root.destroySettingsWindow();
        }
        if (!root._settingsWindow) {
            const component = Qt.createComponent("DuxLwpeNgSettingsWindow.qml?v=" + Date.now());
            if (component.status !== Component.Ready) {
                console.warn("dux-lwpe-ng: settings window failed:", component.errorString());
                Quickshell.execDetached(["dms", "ipc", "call", "settings", "openWith", "plugin:dux-lwpe-ng"]);
                return;
            }
            root._settingsWindow = component.createObject(root);
            if (!root._settingsWindow) {
                console.warn("dux-lwpe-ng: settings window could not be created");
                Quickshell.execDetached(["dms", "ipc", "call", "settings", "openWith", "plugin:dux-lwpe-ng"]);
                return;
            }
            root._settingsWorkspaceKey = workspaceKey;
        }
        root._settingsWindow.activate();
    }

    function toggleSettingsWindow() {
        if (root._settingsWindow && root._settingsWindow.visible) {
            const workspaceKey = root.currentSettingsWorkspaceKey();
            if (root._settingsWorkspaceKey !== "" && workspaceKey !== ""
                    && root._settingsWorkspaceKey !== workspaceKey) {
                // The window is on a workspace (for example a hidden Hyprland special workspace)
                // that is no longer visible; recreate it on the current workspace instead of hiding it.
                root.destroySettingsWindow();
                root.openSettingsWindow();
                return;
            }
            root._settingsWindow.visible = false;
            return;
        }
        root.openSettingsWindow();
    }

    // Open (or retarget) the picker. An empty target means auto: the picker
    // targets the monitor it opens on (span groups are picked in the sidebar,
    // so a span target is never needed here). Calling with the target it
    // already shows toggles it closed.
    function openPicker(target) {
        const explicit = target !== undefined && target !== null && target !== ""
        const t = explicit ? target : autoPickerTarget()
        if (pickerOpen && wallpaperPicker.targetOwner === t) {
            wallpaperPicker.close()
            return "OK"
        }
        pickerOpen = true
        wallpaperPicker.targetOwner = t
        wallpaperPicker.showLibrary()
        wallpaperPicker.open()
        if (!explicit)
            Qt.callLater(retargetPickerToScreen)
        return "OK"
    }

    function autoPickerTarget() {
        const screen = wallpaperPicker.effectiveScreen
        return (screen && screen.name) ? screen.name : "*"
    }

    // The modal lands on the focused screen, which is only readable after the
    // surface exists; refine the auto target once it does.
    function retargetPickerToScreen() {
        if (!pickerOpen)
            return
        const detected = autoPickerTarget()
        if (detected !== "*" && detected !== wallpaperPicker.targetOwner)
            wallpaperPicker.targetOwner = detected
    }

    // Human-readable summary of what is actually rendering right now, for the
    // picker's CURRENT section: active span groups, the active playlist, or
    // the effective scene (per-monitor, or inherited from "*"). Reads bound
    // properties so the picker's binding stays reactive.
    function targetSummary(owner) {
        if (activeType === "span") {
            const groups = spanGroups || []
            const parts = []
            for (let i = 0; i < groups.length; ++i) {
                if (!spanGroupIsLive(groups[i])) continue
                const scene = ownerCurrentScene("span:" + groups[i].id, false)
                if (scene) parts.push("Group " + (i + 1) + " \u00b7 " + scene)
            }
            if (parts.length === 0) return "Span mode \u00b7 no active groups"
            return "Span \u00b7 " + parts.join("\n")
        }
        const effective = resolveOwner(owner) || owner
        const scene = ownerCurrentScene(effective, false)
        if (activeType === "playlist") {
            const name = (activePlaylistNames || {})[effective]
            const list = ownerPlaylist(effective)
            if (name !== undefined)
                return "Playlist \u00b7 " + name + " (" + (list ? list.length : 0) + ")\nnow: " + (scene || "none")
            if (list)
                return "Playlist \u00b7 rotation (" + list.length + ")\nnow: " + (scene || "none")
            return "Playlist mode \u00b7 no rotation"
        }
        return "Scene \u00b7 " + (scene || "none")
    }

    function bumpIndex(owner, direction) {
        const playlist = ownerPlaylist(owner)
        if (!playlist) return false
        let curIdx = playlistIndices[owner]
        if (curIdx === undefined || curIdx < 0 || curIdx >= playlist.length) curIdx = 0

        let nextIdx
        if (playlist.length === 1) {
            nextIdx = 0
        } else if (direction === 0 || ownerShuffle(owner)) {
            do { nextIdx = Math.floor(Math.random() * playlist.length) } while (nextIdx === curIdx)
        } else if (direction > 0) {
            nextIdx = (curIdx + 1) % playlist.length
        } else {
            nextIdx = (curIdx - 1 + playlist.length) % playlist.length
        }
        setPlaylistIndex(owner, nextIdx)
        return true
    }

    function syncScenesWithData() {
        if (!ready) return

        const outputs = computeOutputs()
        const outputKeys = {}
        for (const o of outputs) outputKeys[o.key] = true

        for (const key in processes) {
            if (!outputKeys[key]) stopOutput(key)
        }
        for (const key in pendingLaunches) {
            if (!outputKeys[key]) delete pendingLaunches[key]
        }
        for (const key in pendingKillers) {
            if (!outputKeys[key]) delete pendingKillers[key]
        }

        const audioSeen = {}

        for (const o of outputs) {
            const sceneId = ownerCurrentScene(o.owner)
            if (!sceneId) continue

            const settings = getOutputSettings(o.owner, sceneId)
            const wantsAudio = settings.silent === false
            let forceNoAudio = false
            if (wantsAudio) {
                if (audioSeen[sceneId]) forceNoAudio = true
                else audioSeen[sceneId] = true
            }

            const oldProc = processes[o.key]
            const oldSceneId = oldProc ? (root.launchScenes[o.key] || oldProc.sceneId) : ""
            const oldSettings = (oldProc && oldSceneId !== "")
                ? (root.launchSettings[o.key] || oldProc.settings) : null
            const sceneChanged = sceneId !== oldSceneId
            const settingsChanged = !Utils.deepEqual(settings || {}, oldSettings || {})
            const propertiesChanged = !!oldSettings
                && !Utils.deepEqual((oldSettings && oldSettings.properties) || {}, settings.properties || {})
            const scalingChanged = !!oldSettings
                && ((oldSettings.scaling || "default") !== (settings.scaling || "default"))
            const forceNoAudioChanged = oldProc ? (!!oldProc.forceNoAudio !== !!forceNoAudio) : false
            // screen args changed (span monitor set changed, or span<->single degrade on hotplug): same output key, so re-launch or the wrong-mode process keeps running
            const oldSig = launchSignatures[o.key] || null
            const newSig = screenArgsForOutput(o)
            const screenArgsChanged = !Utils.deepEqual(oldSig || {}, newSig)
            const processNotRunning = !oldProc
            const isPending = pendingLaunches[o.key] || pendingKillers[o.key]
            const sceneUpdateNeeded = sceneChanged || propertiesChanged || scalingChanged
            const scenePatch = (root.engineSupportsControl && oldProc && sceneUpdateNeeded
                && !forceNoAudioChanged && !screenArgsChanged && !isPending)
                ? root.sceneSettingsPatch(oldSettings, settings) : null
            const liveSceneUpdate = sceneUpdateNeeded && !!scenePatch && !scenePatch.restart
            const livePatch = (root.engineSupportsControl && oldProc && settingsChanged && !sceneChanged
                && !propertiesChanged && !scalingChanged && !forceNoAudioChanged && !screenArgsChanged && !isPending)
                ? root.liveSettingsPatch(oldSettings, settings) : null

            // Static fallback (used while paused / behind lock screen): generate one screenshot
            // alongside the live wallpaper whenever the scene/settings/output change.
            if (root.generateStaticWallpaper) {
                const staticSig = {
                    sceneId: sceneId,
                    screenMode: newSig.mode,
                    screenValue: newSig.value,
                    monitors: o.monitors,
                    settings: settings,
                    assetsDir: root.assetsDir,
                    backgroundsDir: root.backgroundsDir
                }
                if (!Utils.deepEqual((root.staticSignatures || {})[o.key] || {}, staticSig)) {
                    const sigs = Object.assign({}, root.staticSignatures || {})
                    sigs[o.key] = staticSig
                    root.staticSignatures = sigs
                    root.startStaticScreenshot(o, sceneId, settings, newSig)
                }
            } else if ((root.staticSignatures || {})[o.key] !== undefined) {
                const sigs = Object.assign({}, root.staticSignatures || {})
                delete sigs[o.key]
                root.staticSignatures = sigs
            }

            const needsRestart = processNotRunning || forceNoAudioChanged || screenArgsChanged
                || (sceneUpdateNeeded ? !liveSceneUpdate : (settingsChanged && (!livePatch || livePatch.restart)))
            if (needsRestart && !isPending && !shouldPauseWallpaper) {
                launchOutput(o, sceneId, forceNoAudio)
            } else if (liveSceneUpdate && !isPending) {
                if (!shouldPauseWallpaper && oldProc) {
                    const pid = oldProc.processId
                    if (pid !== undefined && pid > 0) {
                        const background = Utils.resolveBgArg(sceneId, root.backgroundsDir)
                        const args = [background, JSON.stringify(settings.properties || {}),
                            String(settings.scaling || "default")].concat(scenePatch.args || [])
                        Quickshell.execDetached(root.controlArguments(pid, "scene", args))
                        root.launchSettings[o.key] = settings
                        root.launchScenes[o.key] = sceneId
                    } else {
                        launchOutput(o, sceneId, forceNoAudio)
                    }
                }
            } else if (settingsChanged && livePatch && !livePatch.restart) {
                if (livePatch.args.length === 0) {
                    root.launchSettings[o.key] = settings
                } else if (!shouldPauseWallpaper && oldProc) {
                    const pid = oldProc.processId
                    if (pid !== undefined && pid > 0) {
                        Quickshell.execDetached(root.controlArguments(pid, "set", livePatch.args))
                        root.launchSettings[o.key] = settings
                    } else {
                        launchOutput(o, sceneId, forceNoAudio)
                    }
                }
            }
        }

        restartPlaylistTimers()
    }

    function startOutput(key, output, sceneId, forceNoAudio) {
        if (!root.ready || root.shouldPauseWallpaper) {
            delete pendingLaunches[key]
            return
        }

        const newSig = screenArgsForOutput(output)
        const settings = getOutputSettings(output.owner, sceneId)

        const weProc = weProcessComponent.createObject(root, {
            outputKey: key,
            screenMode: newSig.mode,
            screenValue: newSig.value,
            wallpaperMonitors: output.monitors,
            sceneId: sceneId,
            settings: settings,
            forceNoAudio: forceNoAudio,
            assetsDir: root.assetsDir,
            backgroundsDir: root.backgroundsDir
        })

        processes[key] = weProc
        launchSettings[key] = settings
        launchScenes[key] = sceneId
        launchSignatures[key] = newSig
        weProc.running = true
        processStartTimes[key] = Date.now()
        delete pendingLaunches[key]
    }

    function sceneImageFileName(sceneId) {
        return String(sceneId).replace(/[\\/]/g, "_")
    }

    function staticScreenshotPath(output, sceneId) {
        const outDir = root.screenshotDir()
        Quickshell.execDetached(["mkdir", "-p", outDir])
        return outDir + "/" + root.sceneImageFileName(sceneId) + ".jpg"
    }

    function outputStillCurrent(output, sceneId) {
        if (!output) return false
        const outputs = root.computeOutputs()
        for (const o of outputs) {
            if (o.key === output.key && root.ownerCurrentScene(o.owner, false) === sceneId) return true
        }
        return false
    }

    function startStaticScreenshot(output, sceneId, settings, newSig) {
        if (!root.ready || !root.generateStaticWallpaper) return
        const screenshotPath = root.staticScreenshotPath(output, sceneId)
        // Fallback timer only for engines that do not exit after --screenshot; lwpe-ng applies
        // the image as soon as the one-shot process exits.
        const captureWaitMs = root.screenshotCaptureWaitMs(settings) + 3000
        const proc = staticScreenshotComponent.createObject(root, {
            screenMode: newSig.mode,
            screenValue: newSig.value,
            sceneId: sceneId,
            screenshotPath: screenshotPath,
            settings: settings,
            assetsDir: root.assetsDir,
            backgroundsDir: root.backgroundsDir,
            output: output
        })
        if (output.kind === "span") {
            proc.pendingTimer = spanCropTimer.createObject(root, {
                output: output,
                spanPath: screenshotPath,
                sceneId: sceneId,
                delayMs: captureWaitMs
            })
        } else {
            proc.pendingTimer = setWallpaperTimer.createObject(root, {
                output: output,
                screenshotPath: screenshotPath,
                sceneId: sceneId,
                delayMs: captureWaitMs
            })
        }
        proc.pendingTimer.running = true
        proc.running = true
    }

    function applyStaticScreenshot(output, screenshotPath, sceneId) {
        if (!root.outputStillCurrent(output, sceneId)) return
        if (screenshotPath.indexOf(root.screenshotDir() + "/") !== 0) return
        if (output.kind === "span") {
            root.applySpanScreenshot(screenshotPath, output.monitors.slice(), sceneId)
            return
        }
        for (const m of output.monitors) {
            console.info("dux-lwpe-ng: Set static fallback on", m, "to", screenshotPath)
            root.setDmsMonitorWallpaper(m, screenshotPath, true)
        }
    }

    function defaultScreenshotDir() {
        return wallpaperFolderDefault(StandardPaths.writableLocation(StandardPaths.GenericDataLocation).toString())
    }

    function legacyScreenshotDir() {
        return wallpaperFolderLegacy(StandardPaths.writableLocation(StandardPaths.GenericCacheLocation).toString())
    }

    function screenshotDir() {
        const custom = String(root.wallpaperDir || "").trim()
        if (custom === "") return root.defaultScreenshotDir()
        var dir = custom
        if (dir.indexOf("file://") === 0) dir = dir.substring(7)
        return dir.replace(/\/+$/, "")
    }

    function screenshotCaptureWaitMs(sceneSettings) {
        const screenshotDelay = sceneSettings.screenshotDelay || 5
        const fps = sceneSettings.fps || 30
        return 1500 + Math.round((screenshotDelay / fps) * 1000)
    }

    function cropsDir() {
        return root.screenshotDir() + "/crops"
    }

    function spanCropRects(monitors, sceneId) {
        const byName = {}
        for (const s of Quickshell.screens) byName[s.name] = s

        const sorted = monitors.slice().sort((a, b) => {
            const ax = byName[a] ? byName[a].x : 0
            const bx = byName[b] ? byName[b].x : 0
            return ax - bx
        })

        const outDir = root.cropsDir()
        let xOffset = 0
        const rects = []
        for (const m of sorted) {
            const s = byName[m]
            const dpr = s ? (s.devicePixelRatio || 1) : 1
            const w = s ? Math.round(s.width * dpr) : 0
            const h = s ? Math.round(s.height * dpr) : 0
            rects.push({ monitor: m, path: outDir + "/" + root.sceneImageFileName(sceneId) + "-" + m + ".jpg", x: xOffset, w: w, h: h })
            xOffset += w
        }
        return rects
    }

    function applySpanScreenshot(spanPath, monitors, sceneId) {
        root.ensureDmsPerMonitorWallpaper()
        if (!haveMagick) {
            console.warn("dux-lwpe-ng: magick not found; applying full span screenshot per monitor")
            for (const m of monitors) {
                root.setDmsMonitorWallpaper(m, spanPath, true)
            }
            return
        }
        const rects = root.spanCropRects(monitors, sceneId)
        for (const r of rects) {
            if (r.w <= 0 || r.h <= 0) continue
            Quickshell.execDetached(["magick", spanPath,
                "-crop", r.w + "x" + r.h + "+" + r.x + "+0", "+repage", r.path])
            const setWallpaper = setWallpaperTimer.createObject(root, {
                monitors: [r.monitor],
                screenshotPath: r.path,
                delayMs: 1500
            })
            setWallpaper.running = true
        }
    }

    function launchOutput(output, sceneId, forceNoAudio) {
        const key = output.key

        // a launch is already pending: retarget the waiting killer instead of dropping this request, so rapid changes don't lose the final state
        if (pendingLaunches[key] && pendingKillers[key]) {
            pendingKillers[key].output = output
            pendingKillers[key].sceneId = sceneId
            pendingKillers[key].forceNoAudio = forceNoAudio
            return
        }

        if (processes[key]) {
            processes[key].running = false
            processes[key].destroy()
            delete processes[key]
        }
        delete launchSettings[key]
        delete launchScenes[key]

        const oldSig = launchSignatures[key] || null
        if (!oldSig) {
            startOutput(key, output, sceneId, forceNoAudio)
            return
        }

        pendingLaunches[key] = true
        const killer = killerComponent.createObject(root, {
            key: key,
            killSig: oldSig,
            startNew: true,
            output: output,
            sceneId: sceneId,
            forceNoAudio: forceNoAudio
        })
        pendingKillers[key] = killer
        killer.running = true
    }

    function stopOutput(key) {
        // kill by PID, not pkill: a fresh process can reuse the same --screen-root signature and pkill would kill it too
        if (processes[key]) {
            const pid = processes[key].processId
            if (pid !== undefined && pid > 0) {
                Quickshell.execDetached(["kill", String(pid)])
            }
            processes[key].running = false
            processes[key].destroy()
            delete processes[key]
        }
        delete pendingLaunches[key]
        delete pendingKillers[key]
        delete launchSignatures[key]
        delete launchSettings[key]
        delete launchScenes[key]
        delete processStartTimes[key]
        delete crashCounts[key]
    }

    function pauseOutputs() {
        paused = true
        for (const key in rotationTimers) {
            rotationTimers[key].running = false
        }
        if (root.generateStaticWallpaper) {
            // Stop live engines so the generated static fallback shows while paused.
            for (const key of Object.keys(processes)) {
                root.stopOutput(key)
            }
            root.syncScenesWithData()
            return
        }
        for (const key in processes) {
            const proc = processes[key]
            if (proc) {
                const pid = proc.processId
                if (pid !== undefined && pid > 0) {
                    Quickshell.execDetached(["kill", "-STOP", String(pid)])
                }
            }
        }
    }

    function resumeOutputs() {
        paused = false
        if (root.generateStaticWallpaper) {
            // Live engines were stopped on pause; relaunch them over the static fallback.
            syncScenesWithData()
            return
        }
        const frozenKeys = []
        for (const key in processes) frozenKeys.push(key)
        syncScenesWithData()
        for (const key of frozenKeys) {
            const proc = processes[key]
            if (proc) {
                const pid = proc.processId
                if (pid !== undefined && pid > 0) {
                    Quickshell.execDetached(["kill", "-CONT", String(pid)])
                }
            }
        }
    }

    function stopAllOutputs() {
        for (const key in processes) {
            if (processes[key]) {
                processes[key].running = false
                processes[key].destroy()
            }
        }
        processes = ({})
        for (const key in launchSignatures) {
            const sig = launchSignatures[key]
            if (sig) {
                Quickshell.execDetached(["pkill", "-f", Utils.pkillPattern(sig)])
            }
        }
        launchSignatures = ({})
        launchSettings = ({})
        launchScenes = ({})
        pendingLaunches = ({})
        pendingKillers = ({})
        processStartTimes = ({})
        crashCounts = ({})
        destroyRotationTimers()
    }

    // One timer per rotating owner, so per-playlist intervals are honored
    // independently. An interval of 0 means manual: no timer, IPC-only swap.
    function restartPlaylistTimers() {
        const wanted = {}
        if (ready && !shouldPauseWallpaper) {
            const owners = collectActiveOwners()
            for (const o of owners) {
                if (hasActivePlaylist(o)) wanted[o] = true
            }
        }

        for (const key in rotationTimers) {
            if (!wanted[key]) {
                rotationTimers[key].running = false
                rotationTimers[key].destroy()
                delete rotationTimers[key]
            }
        }

        for (const o in wanted) {
            const intervalMinutes = ownerIntervalMinutes(o)
            let timer = rotationTimers[o]
            if (!timer) {
                timer = rotationTimerComponent.createObject(root, { ownerKey: o })
                rotationTimers[o] = timer
            }
            const newInterval = Math.max(1, intervalMinutes * 60 * 1000)
            if (timer.interval !== newInterval)
                timer.interval = newInterval
            const shouldRun = intervalMinutes > 0
            if (timer.running !== shouldRun)
                timer.running = shouldRun
        }
    }

    function destroyRotationTimers() {
        for (const key in rotationTimers) {
            rotationTimers[key].running = false
            rotationTimers[key].destroy()
        }
        rotationTimers = ({})
    }

    function toggle() {
        if (ready) {
            stopAllOutputs()
            ready = false
            console.info("dux-lwpe-ng: Toggled OFF")
        } else {
            prevGenerateStaticWallpaper = generateStaticWallpaper
            ready = true
            syncScenesWithData()
            console.info("dux-lwpe-ng: Toggled ON")
        }
    }

    function ipcAdvance(monitor, direction) {
        if (!ready) return "Wallpapers are toggled off"
        if (monitor) {
            const owner = normalizeOwner(monitor)
            if (!ownerPlaylist(owner)) return "No playlist for " + monitor
            bumpIndex(owner, direction)
        } else {
            const owners = collectActiveOwners()
            let n = 0
            for (const o of owners) {
                if (ownerPlaylist(o)) { bumpIndex(o, direction); n++ }
            }
            if (n === 0) return "No playlists configured"
        }
        syncScenesWithData()
        return "OK"
    }

    function ipcSet(sceneId, monitor) {
        if (!sceneId) return "ERROR: scene id required"
        if (!ready) return "Wallpapers are toggled off"
        if (!monitor) return "ERROR: monitor required"
        const owner = monitor === "*" ? "*" : monitor

        const result = setSceneForOwner(sceneId, owner)
        return result === "OK" ? ("Set " + owner + " to " + sceneId) : result
    }

    function ipcList() {
        const outputs = computeOutputs()
        if (outputs.length === 0) return "No wallpapers active"
        return outputs.map(o => {
            const proc = processes[o.key]
            const sceneId = proc ? (root.launchScenes[o.key] || proc.sceneId) : ownerCurrentScene(o.owner, false)
            const label = o.kind === "span" ? ("span[" + o.monitors.join(",") + "]") : o.monitors[0]
            const playlistName = (pluginData.activePlaylistNames || {})[o.owner]
            return label + ": " + (sceneId || "none") + (playlistName ? " (playlist: " + playlistName + ")" : "")
        }).join("\n")
    }

    function ipcSpanList() {
        const groups = Array.isArray(pluginData.spanGroups) ? pluginData.spanGroups : []
        if (groups.length === 0) return "No span groups configured"
        return groups.map((g, i) => {
            const playlist = Array.isArray(g.playlist) ? g.playlist : []
            const bound = (pluginData.activePlaylistNames || {})["span:" + g.id]
            let line = "Group " + (i + 1) + " [" + g.id + "] " + (spanGroupIsLive(g) ? "live" : "offline") + " monitors=" + ((g.monitors || []).join(",") || "-") + " scene=" + (g.scene || "none") + " playlist=" + playlist.length
            if (bound !== undefined) line += " (named: " + bound + ")"
            return line
        }).join("\n")
    }

    // Quickshell's IpcHandler matches arg count exactly (no optional args), so each
    // "all monitors" vs "one monitor" form needs its own function.
    IpcHandler {
        target: "dux-lwpe-ng"

        function next(): string { return root.ipcAdvance("", 1) }
        function prev(): string { return root.ipcAdvance("", -1) }
        function random(): string { return root.ipcAdvance("", 0) }
        function nextMonitor(monitor: string): string { return root.ipcAdvance(monitor, 1) }
        function prevMonitor(monitor: string): string { return root.ipcAdvance(monitor, -1) }
        function randomMonitor(monitor: string): string { return root.ipcAdvance(monitor, 0) }
        function set(sceneId: string, monitor: string): string { return root.ipcSet(sceneId, monitor) }
        function list(): string { return root.ipcList() }
        function picker(): string { return root.openPicker("") }
        function pickerMonitor(monitor: string): string { return root.openPicker(monitor) }
        function playlistCreate(name: string): string { return root.createNamedPlaylist(name) }
        function playlistDelete(name: string): string { return root.deleteNamedPlaylist(name) }
        function playlistAdd(name: string, sceneId: string): string { return root.addSceneToNamedPlaylist(sceneId, name) }
        function playlistRemove(name: string, sceneId: string): string { return root.removeSceneFromNamedPlaylist(sceneId, name) }
        function playlistUse(name: string, monitor: string): string { return root.useNamedPlaylist(name, monitor) }
        function spanList(): string { return root.ipcSpanList() }
        function spanSet(sceneId: string, groupId: string): string { return root.setSceneForOwner(sceneId, "span:" + groupId) }
        function spanPlaylistAdd(groupId: string, sceneId: string): string { return root.addSceneToSpanGroup(groupId, sceneId) }
        function spanPlaylistRemove(groupId: string, sceneId: string): string { return root.removeSceneFromSpanGroup(groupId, sceneId) }
        function spanPlaylistUse(name: string, groupId: string): string { return root.useNamedPlaylist(name, "span:" + groupId) }
        function settings(): string {
            root.openSettingsWindow();
            return "SETTINGS_OPENED";
        }
        function toggleSettings(): string {
            root.toggleSettingsWindow();
            return "SETTINGS_TOGGLED";
        }
    }

    Component {
        id: staticScreenshotComponent

        Process {
            property string screenMode: "root"
            property string screenValue: ""
            property string sceneId: ""
            property string screenshotPath: ""
            property var settings: ({})
            property string assetsDir: ""
            property string backgroundsDir: ""
            property var output: null
            property var pendingTimer: null

            command: root.buildCommandArgs({
                screenMode: screenMode,
                screenValue: screenValue,
                sceneId: sceneId,
                useScreenshot: true,
                screenshotPath: screenshotPath,
                settings: settings,
                forceNoAudio: true,
                assetsDir: assetsDir,
                backgroundsDir: backgroundsDir
            })

            onExited: (code) => {
                if (pendingTimer) {
                    pendingTimer.running = false
                    pendingTimer.destroy()
                    pendingTimer = null
                }
                if (code === 0 && root.ready) {
                    root.applyStaticScreenshot(output, screenshotPath, sceneId)
                }
                destroy()
            }
        }
    }

    Component {
        id: weProcessComponent

        Process {
            id: weProc

            property string outputKey: ""
            property string screenMode: "root"
            property string screenValue: ""
            property var wallpaperMonitors: []
            property string sceneId: ""
            property var settings: ({})
            property bool forceNoAudio: false
            property string assetsDir: ""
            property string backgroundsDir: ""

            command: root.buildCommandArgs({
                screenMode: screenMode,
                screenValue: screenValue,
                sceneId: sceneId,
                settings: settings,
                forceNoAudio: forceNoAudio,
                assetsDir: assetsDir,
                backgroundsDir: backgroundsDir
            })

            onExited: (code) => {
                if (code !== 0) {
                    console.warn("dux-lwpe-ng: Process exited with code:", code, "for scene", sceneId, "on", screenValue)
                }
                // Only treat this as an unexpected death while we are still the
                // registered process for this output (replacement and teardown
                // paths unregister first). Backoff: three consecutive short-lived
                // runs stop the respawn loop instead of restarting forever.
                if (root.processes[outputKey] === weProc) {
                    delete root.processes[outputKey]
                    delete root.launchSignatures[outputKey]
                    delete root.launchSettings[outputKey]
                    delete root.launchScenes[outputKey]
                    const started = root.processStartTimes[outputKey]
                    delete root.processStartTimes[outputKey]
                    const uptimeMs = started !== undefined ? Date.now() - started : 60000
                    if (uptimeMs >= 30000) {
                        root.crashCounts[outputKey] = 0
                    } else {
                        root.crashCounts[outputKey] = (root.crashCounts[outputKey] || 0) + 1
                    }
                    if (root.crashCounts[outputKey] >= 3) {
                        console.warn("dux-lwpe-ng: scene", sceneId, "on", screenValue, "crashed 3 times in a row; not restarting")
                    } else if (root.ready && !root.shouldPauseWallpaper) {
                        processRestartTimer.restart()
                    }
                    destroy()
                }
            }
        }
    }

    Component {
        id: killerComponent

        Process {
            property string key: ""
            property var killSig: null
            property bool startNew: false
            property var output: null
            property string sceneId: ""
            property bool forceNoAudio: false

            command: (killSig && killSig.flag)
                ? ["pkill", "-f", Utils.pkillPattern(killSig)]
                : ["true"]

            onExited: () => {
                if (startNew) {
                    root.startOutput(key, output, sceneId, forceNoAudio)
                }
                delete root.pendingKillers[key]
                destroy()
            }
        }
    }

    Component {
        id: rotationTimerComponent

        Timer {
            property string ownerKey: ""

            repeat: true
            interval: 5 * 60 * 1000
            onTriggered: {
                if (!ready || shouldPauseWallpaper) return
                if (hasActivePlaylist(ownerKey)) {
                    bumpIndex(ownerKey, 1)
                    syncScenesWithData()
                }
            }
        }
    }

    Component {
        id: spanCropTimer

        Timer {
            property var output: null
            property string spanPath: ""
            property string sceneId: ""
            property int delayMs: 1500

            running: false
            repeat: false
            interval: delayMs

            onTriggered: {
                if (root.ready) root.applyStaticScreenshot(output, spanPath, sceneId)
                destroy()
            }
        }
    }

    Component {
        id: setWallpaperTimer

        Timer {
            property var output: null
            property var monitors: []
            property string screenshotPath: ""
            property string sceneId: ""
            property int delayMs: 1500

            running: false
            repeat: false
            interval: delayMs

            onTriggered: {
                if (output) {
                    if (root.ready) root.applyStaticScreenshot(output, screenshotPath, sceneId)
                } else {
                    for (const m of monitors) {
                        if (!root.ready || root.sceneForMonitorDms(m) !== sceneId) continue
                        if (screenshotPath.indexOf(root.screenshotDir() + "/") !== 0) continue
                        console.info("dux-lwpe-ng: Set wp on", m, "to", screenshotPath)
                        root.setDmsMonitorWallpaper(m, screenshotPath, true)
                    }
                }
                destroy()
            }
        }
    }

    Component.onCompleted: {
        prevGenerateStaticWallpaper = generateStaticWallpaper
        Utils.migrateLegacySettings(store())
        console.info("dux-lwpe-ng: Plugin starting...")
        discoverSteamPath()
        Utils.ensureNamedPlaylists(store())
        magickProbe.command = ["sh", "-c", "command -v magick >/dev/null 2>&1"]
        magickProbe.running = true
        engineProbe.output = ""
        engineProbe.running = true
        const currentDir = root.screenshotDir()
        root._activeManagedDir = currentDir
        const legacyDir = root.legacyScreenshotDir()
        if (String(root.wallpaperDir || "").trim() === "" && legacyDir !== currentDir) {
            root.startManagedFolderMigration(legacyDir, currentDir, true)
        } else {
            root.scanManagedWallpapers()
            root.syncScenesWithData()
        }
        // the dash tab is a separate object; it reaches the daemon through this
        pluginService?.setGlobalVar(pluginId, "daemon", root)
    }

    Process {
        id: magickProbe
        onExited: (code) => { haveMagick = (code === 0) }
    }

    Process {
        id: engineProbe
        property string output: ""

        // Prefer the lwpe command; fall back to the legacy command name if it is the only one present.
        command: ["sh", "-c", 'eng=""; if command -v lwpe >/dev/null 2>&1; then eng=lwpe; elif command -v linux-wallpaperengine >/dev/null 2>&1; then eng=linux-wallpaperengine; else eng=linux-wallpaperengine; fi; printf "ENGINE=%s\\n" "$eng"; if command -v lwpectl >/dev/null 2>&1; then printf "CTL=1\\n"; else printf "CTL=0\\n"; fi; if "$eng" --help 2>&1 | grep -q -- "--control-socket"; then printf "CONTROL=1\\n"; else printf "CONTROL=0\\n"; fi']

        stdout: SplitParser {
            onRead: (data) => {
                engineProbe.output += data + "\n"
            }
        }

        onExited: (code) => {
            const info = root.parseEngineProbe(engineProbe.output)
            root.engineCommand = info.engineCommand
            root.useLwpectl = info.useLwpectl
            root.engineSupportsControl = info.supportsControl
            root.ready = true
            root.scanManagedWallpapers()
            if (!root.folderMigrating) root.syncScenesWithData()
        }
    }

    Process {
        id: managedScanProcess
        property string source: ""
        property string dir: ""
        property string output: ""

        stdout: SplitParser {
            onRead: (data) => {
                managedScanProcess.output += data + "\n"
            }
        }

        onExited: (code) => {
            const text = managedScanProcess.output
            const validSource = managedScanProcess.source === (root.backgroundsDir || root.steamWorkshopPath)
            const validDir = managedScanProcess.dir === root.screenshotDir()
            managedScanProcess.output = ""
            root.managedScanning = false
            if (code === 0 && validSource && validDir) root.applyManagedScan(text)
            if (root.managedScanPending || (!validDir && root.ready)) {
                root.managedScanPending = false
                root.scanManagedWallpapers()
            }
        }
    }

    Process {
        id: managedFolderMigrateProcess
        property string fromDir: ""
        property string toDir: ""
        property bool removeOld: false

        onExited: (code) => {
            const fromDir = managedFolderMigrateProcess.fromDir
            const toDir = managedFolderMigrateProcess.toDir
            if (code === 0) {
                root.applyManagedFolderMove(fromDir, toDir)
            } else {
                console.warn("dux-lwpe-ng: Failed to migrate wallpaper folder", fromDir, "to", toDir)
            }
            root._activeManagedDir = toDir
            const next = root._pendingFolderMove
            root._pendingFolderMove = null
            if (next) {
                Qt.callLater(() => {
                    managedFolderMigrateProcess.fromDir = next.fromDir
                    managedFolderMigrateProcess.toDir = next.toDir
                    managedFolderMigrateProcess.removeOld = next.removeOld
                    managedFolderMigrateProcess.command = [
                        "bash", "-c", root.folderMigrationScript, "bash",
                        next.fromDir, next.toDir, next.removeOld ? "1" : "0"
                    ]
                    managedFolderMigrateProcess.running = true
                })
                return
            }
            root.folderMigrating = false
            root.scanManagedWallpapers()
            root.syncScenesWithData()
        }
    }

    Process {
        id: pathCheckProcess
        property string testPath: ""

        onExited: (code) => {
            if (code === 0) {
                steamWorkshopPath = testPath
                root.scanManagedWallpapers()
            } else {
                currentPathIndex++
                checkNextPath()
            }
        }
    }

    // All persisted state flows in through bindings; signal handlers only
    // write through the shared Utils store so every consumer stays in sync.
    WallpaperPickerModal {
        id: wallpaperPicker

        targetOwner: "*"
        steamWorkshopPath: root.steamWorkshopPath
        customBackgroundsPath: root.backgroundsDir
        namedPlaylists: root.namedPlaylists
        namedPlaylistSettings: root.namedPlaylistSettings
        spanGroups: root.spanGroups
        connectedMonitors: root.connectedMonitors()
        activePlaylistNames: root.activePlaylistNames
        activeType: root.activeType
        scrollPositions: root.pickerScrollPositions
        currentSceneId: root.ownerCurrentScene(wallpaperPicker.targetOwner, false)
        describeTarget: function (owner) { return root.targetSummary(owner) }

        onDialogClosed: {
            root.pickerOpen = false
        }

        onSceneApplied: (sceneId) => {
            root.pickerOpen = false
            root.setSceneForOwner(sceneId, wallpaperPicker.targetOwner)
        }

        onSceneAppliedToAll: (sceneId) => {
            root.pickerOpen = false
            root.setSceneForAllMonitors(sceneId)
        }

        onSceneAddedToPlaylist: (sceneId, playlistName) => {
            root.addSceneToNamedPlaylist(sceneId, playlistName)
        }

        onSceneRemovedFromPlaylist: (sceneId, playlistName) => {
            root.removeSceneFromNamedPlaylist(sceneId, playlistName)
        }

        onPlaylistCreated: (name) => {
            root.createNamedPlaylist(name)
        }

        onPlaylistDeleted: (name) => {
            root.deleteNamedPlaylist(name)
        }

        onPlaylistSettingsChanged: (name, intervalMinutes, shuffle) => {
            root.saveNamedPlaylistSettings(name, intervalMinutes, shuffle)
        }

        onPlaylistActivated: (name) => {
            root.pickerOpen = false
            root.useNamedPlaylist(name, wallpaperPicker.targetOwner)
        }

        onSpanGroupActivated: (groupId) => {
            root.pickerOpen = false
            root.saveKey("activeType", "span")
        }

        onSpanSceneAdded: (groupId, sceneId) => {
            root.addSceneToSpanGroup(groupId, sceneId)
        }

        onSpanSceneRemoved: (groupId, sceneId) => {
            root.removeSceneFromSpanGroup(groupId, sceneId)
        }

        onScrollPositionsSaved: (positions) => {
            root.saveKey("pickerScrollPositions", positions)
        }
    }

    Component.onDestruction: {
        console.info("dux-lwpe-ng: Plugin stopping, cleaning up processes")
        pluginService?.setGlobalVar(pluginId, "daemon", null)
        if (root._settingsWindow) {
            root._settingsWindow.visible = false;
            root._settingsWindow.destroy();
            root._settingsWindow = null;
        }

        for (const key in processes) {
            if (processes[key]) {
                processes[key].running = false
                processes[key].destroy()
            }
        }

        for (const key in launchSignatures) {
            const sig = launchSignatures[key]
            if (sig) {
                Quickshell.execDetached(["pkill", "-f", Utils.pkillPattern(sig)])
            }
        }
    }
}
