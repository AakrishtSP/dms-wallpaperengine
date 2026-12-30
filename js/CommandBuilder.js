function buildCommandArgs(o) {
    var args = [o.engineCommand || "lwpe"]

    if (o.assetsDir) {
        args.push("--assets-dir")
        args.push(o.assetsDir)
    }

    if (o.noConfig) {
        args.push("--no-config")
    }

    if (o.screenMode === "span") {
        args.push("--screen-span")
    } else {
        args.push("--screen-root")
    }
    args.push(o.screenValue)

    if (o.useScreenshot && o.screenshotPath) {
        args.push("--screenshot")
        args.push(o.screenshotPath)
        var screenshotDelay = o.settings.screenshotDelay || 5
        if (screenshotDelay !== 5) {
            args.push("--screenshot-delay")
            args.push(String(screenshotDelay))
        }
    }

    args.push("--bg")
    // Authoritative custom root: when backgroundsDir is set, plain ids resolve against it (a path
    // the engine loads directly), bypassing Steam workshop discovery. Absolute paths pass through.
    var bgArg = o.sceneId
    if (bgArg && bgArg.indexOf("/") === -1 && o.backgroundsDir) {
        bgArg = o.backgroundsDir + "/" + bgArg
    }
    args.push(bgArg)

    if (o.forceNoAudio || o.settings.silent !== false) {
        args.push("--silent")
    } else {
        var volume = o.settings.volume
        if (volume === undefined || volume === null) volume = 50
        args.push("--volume")
        args.push(String(volume))
    }

    var fps = o.settings.fps || 30
    if (fps !== 30) {
        args.push("--fps")
        args.push(String(fps))
    }

    var hwdec = o.settings.hwdec || "auto"
    // "auto" is left to the engine (lwpe-ng picks VAAPI zero-copy on AMD GPUs); explicit
    // choices are only passed when the engine supports them.
    if (["nvdec-copy", "vaapi", "vaapi-copy", "no"].indexOf(hwdec) >= 0) {
        args.push("--hwdec")
        args.push(hwdec)
    }

    var scaling = o.settings.scaling || "default"
    if (scaling !== "default") {
        args.push("--scaling")
        args.push(scaling)
    }

    // Always anchor to the wlr-layer-shell "background" layer. DMS desktop
    // widgets render on "bottom", and same-layer stacking is map-order, so a
    // (re)spawned wallpaper left on the engine-default "bottom" would cover
    // them after every screen/scene change. "background" is strictly below
    // "bottom" per the protocol, making the order deterministic. On niri it
    // additionally pairs with place-within-backdrop layer-rules so the
    // wallpaper isn't cloned into every overview workspace card.
    args.push("--layer")
    args.push("background")

    var sceneProps = o.settings.properties || {}
    for (var propName in sceneProps) {
        args.push("--set-property")
        args.push(propName + "=" + sceneProps[propName])
    }

    if (o.settings.disableParticles) args.push("--disable-particles")
    if (o.settings.disableMouse) args.push("--disable-mouse")
    if (o.settings.disableParallax) args.push("--disable-parallax")
    if (o.settings.noAutoMute) args.push("--noautomute")
    if (o.settings.noAudioProcessing) args.push("--no-audio-processing")
    var numberSetting = function (value, fallback) {
        var parsed = Number(value)
        return Number.isFinite(parsed) ? parsed : fallback
    }
    var positionX = numberSetting(o.settings.positionX, 0)
    var positionY = numberSetting(o.settings.positionY, 0)
    if (positionX !== 0) {
        args.push("--position-x")
        args.push(String(positionX / 100))
    }
    if (positionY !== 0) {
        args.push("--position-y")
        args.push(String(positionY / 100))
    }
    if (o.settings.flipX) {
        args.push("--flip-x")
    }
    if (o.settings.flipY) {
        args.push("--flip-y")
    }
    var playbackRate = numberSetting(o.settings.playbackRate, 100)
    if (playbackRate !== 100) {
        args.push("--playback-rate")
        args.push(String(playbackRate / 100))
    }
    if (o.settings.antialias) {
        args.push("--antialias")
        args.push("fxaa")
    }
    var imageFilter = String(o.settings.imageFilter || "").trim()
    if (imageFilter !== "") {
        args.push("--image-filter")
        args.push(imageFilter)
        var filterStrength = numberSetting(o.settings.filterStrength, 100)
        if (filterStrength !== 100) {
            args.push("--filter-strength")
            args.push(String(filterStrength / 100))
        }
    }
    var brightness = numberSetting(o.settings.brightness, 100)
    if (brightness !== 100) {
        args.push("--brightness")
        args.push(String(brightness / 100))
    }
    var contrast = numberSetting(o.settings.contrast, 100)
    if (contrast !== 100) {
        args.push("--contrast")
        args.push(String(contrast / 100))
    }
    var saturation = numberSetting(o.settings.saturation, 100)
    if (saturation !== 100) {
        args.push("--saturation")
        args.push(String(saturation / 100))
    }
    var hueShift = numberSetting(o.settings.hueShift, 0)
    if (hueShift !== 0) {
        args.push("--hue-shift")
        args.push(String(hueShift))
    }

    if (o.settings.noFullscreenPause) args.push("--no-fullscreen-pause")
    if (o.settings.fullscreenPauseOnlyActive) args.push("--fullscreen-pause-only-active")
    // tiling compositors (Hyprland, niri) cover the wallpaper with a maximized or workspace-filling
    // window without it ever being fullscreen; pause for any non-minimized window so the GPU idles
    if (o.settings.pauseOnAnyWindow) {
        args.push("--fullscreen-pause-any-window")
        if (o.settings.pauseOnTiledOnly) args.push("--fullscreen-pause-tiled-only")
    }

    return args
}
