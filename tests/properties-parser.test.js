const assert = require('node:assert/strict')
const fs = require('node:fs')
const os = require('node:os')
const path = require('node:path')
const { execFileSync } = require('node:child_process')
const test = require('node:test')
const vm = require('node:vm')

function loadScript(relativePath) {
    const context = {}
    vm.createContext(context)
    vm.runInContext(fs.readFileSync(path.join(__dirname, '..', relativePath), 'utf8'), context)
    return context
}

function loadParser() {
    const qml = fs.readFileSync(path.join(__dirname, '..', 'ui/ScenePropertiesModal.qml'), 'utf8')
    const start = qml.indexOf('// BEGIN PropertiesParser')
    const end = qml.indexOf('// END PropertiesParser')
    assert.ok(start !== -1 && end > start, 'parser markers missing from ScenePropertiesModal.qml')
    const context = {}
    vm.createContext(context)
    vm.runInContext(qml.slice(start, end), context)
    return context
}

function parse(output) {
    const parser = loadParser()
    return JSON.parse(JSON.stringify(parser.parseProperties(output)))
}

test('slider before a textinput keeps its own value instead of NaN and strips HTML labels', () => {
    const output = [
        'Running with: linux-wallpaperengine',
        '_01 - slider',
        '\tText: <big><b>🔘组件随音频感应变化大小（拉至0取消）Component changes size',
        '\tMin: 0',
        '\tMax: 15',
        '\tStep: 0.1',
        '\tValue: 0.000000',
        '',
        '_2 - textinput',
        '\tText: <b>自定义文字2',
        '\tValue: （可自定义文字）',
        '',
        'b - text',
        '\tText: <center><big><b>📺 我的主页<br/><a href="https://example.com">▸ B站</a>',
        '\tValue: <center>Should not desync',
        '',
        'x - slider',
        '\tText: &nbsp;&nbsp;星期位置X  Week position X',
        '\tMin: -1',
        '\tMax: 1',
        '\tStep: 0.001',
        '\tValue: -0.5',
        ''
    ].join('\n')

    const parsed = parse(output)
    assert.equal(parsed.length, 3)
    assert.equal(parsed[0].name, '_01')
    assert.equal(parsed[0].type, 'slider')
    assert.equal(parsed[0].value, 0)
    assert.equal(parsed[0].text, '🔘组件随音频感应变化大小（拉至0取消）Component changes size')

    assert.deepEqual(parsed[1], {
        name: '_2',
        type: 'textinput',
        text: '自定义文字2',
        richText: '自定义文字2',
        value: '（可自定义文字）'
    })

    assert.equal(parsed[2].name, 'x')
    assert.equal(parsed[2].value, -0.5)
    assert.equal(parsed[2].text, '星期位置X Week position X')
})

test('HTML is reduced to safe rich text with clickable links', () => {
    const output = [
        'link - boolean',
        '\tText: <center><big><b>📺 我的主页<br/><a href=\'https://space.bilibili.com/279406515?x=1&y=2\'>▸ B站个人主页</a><br/><img src="https://x">',
        '\tValue: 1',
        ''
    ].join('\n')

    const parsed = parse(output)
    assert.equal(parsed.length, 1)
    assert.equal(parsed[0].text, '📺 我的主页\n▸ B站个人主页')
    assert.match(parsed[0].richText, /^📺 我的主页<br\/><a href="https:\/\/space\.bilibili\.com\/279406515\?x=1&amp;y=2">▸ B站个人主页<\/a>$/)
    assert.ok(!parsed[0].richText.includes('<img'))
    assert.ok(!parsed[0].richText.includes('<center'))
})

test('color, bool, combo and text properties parse without HTML or NaN', () => {
    const output = [
        'newproperty5 - color',
        '\tText: 颜色/Color',
        '\tValue: 1.000000, 0.000000, 0.500000, 1.000000',
        '',
        'newproperty - boolean',
        '\tText: 开场动画<br>Opening animation',
        '\tValue: 1',
        '',
        'particles - boolean',
        '\tText: 粒子/Particles',
        '\tValue: 0',
        '',
        'newproperty9 - combo',
        '\tText: 日期格式<br>Date format',
        '\tValue: 2',
        'Values: ',
        '\t\t0 = MM/DD/YYYY',
        '\t\t1 = DD/MM/YYYY',
        '\t\t2 = YYYY/MM/DD',
        '',
        'note - text',
        '\tText: <br/><img src="x">Hello &amp; bye',
        '\tValue: ',
        ''
    ].join('\n')

    const parsed = parse(output)
    assert.equal(parsed.length, 4)
    assert.deepEqual(parsed[0].value, [1, 0, 0.5, 1])
    assert.equal(parsed[1].type, 'bool')
    assert.equal(parsed[1].value, true)
    assert.equal(parsed[1].text, '开场动画\nOpening animation')
    assert.equal(parsed[2].value, false)
    assert.equal(parsed[3].options.join(','), '0,1,2')
    assert.equal(parsed[3].value, '2')
    assert.equal(parsed[3].text, '日期格式\nDate format')
})

test('scene properties are passed to the engine as typed --set-property arguments', () => {
    const { buildCommandArgs } = loadScript('js/CommandBuilder.js')
    const args = buildCommandArgs({
        screenMode: 'root',
        screenValue: 'eDP-1',
        sceneId: '3470764447',
        settings: {
            properties: {
                _2: 'hello world',
                newproperty: false,
                newproperty5: [1, 0, 0, 1],
                newproperty7: 0.25,
                newproperty9: '2'
            }
        }
    })

    const pairs = []
    for (let i = 0; i < args.length; i++) {
        if (args[i] === '--set-property') pairs.push(args[i + 1])
    }
    assert.deepEqual(pairs, [
        '_2=hello world',
        'newproperty=false',
        'newproperty5=1,0,0,1',
        'newproperty7=0.25',
        'newproperty9=2'
    ])
})

test('tiled-only pause flag is forwarded with pauseOnAnyWindow', () => {
    const { buildCommandArgs } = loadScript('js/CommandBuilder.js')
    const base = {
        screenMode: 'root',
        screenValue: 'eDP-1',
        sceneId: '3470764447',
        settings: { silent: true, fps: 144, pauseOnAnyWindow: true, pauseOnTiledOnly: true }
    }
    const args = buildCommandArgs(base)
    assert.ok(args.includes('--fullscreen-pause-any-window'))
    assert.ok(args.includes('--fullscreen-pause-tiled-only'))

    const legacy = buildCommandArgs({
        screenMode: 'root',
        screenValue: 'eDP-1',
        sceneId: '3470764447',
        settings: { silent: true, fps: 144, pauseOnAnyWindow: true, pauseOnTiledOnly: false }
    })
    assert.ok(legacy.includes('--fullscreen-pause-any-window'))
    assert.ok(!legacy.includes('--fullscreen-pause-tiled-only'))

    const off = buildCommandArgs({
        screenMode: 'root',
        screenValue: 'eDP-1',
        sceneId: '3470764447',
        settings: { silent: true, fps: 144, pauseOnAnyWindow: false, pauseOnTiledOnly: true }
    })
    assert.ok(!off.includes('--fullscreen-pause-any-window'))
    assert.ok(!off.includes('--fullscreen-pause-tiled-only'))
})

test('steam workshop URLs are built only for numeric scene ids', () => {
    for (const file of ['DuxLwpeNgSettings.qml', 'ui/WallpaperPickerModal.qml']) {
        const qml = fs.readFileSync(path.join(__dirname, '..', file), 'utf8')
        const start = qml.indexOf('// BEGIN SceneLink')
        const end = qml.indexOf('// END SceneLink')
        assert.ok(start !== -1 && end > start, `SceneLink markers missing from ${file}`)
        const context = {}
        vm.createContext(context)
        vm.runInContext(qml.slice(start, end), context)
        assert.equal(context.steamWorkshopUrl('3470764447'), 'https://steamcommunity.com/sharedfiles/filedetails/?id=3470764447')
        assert.equal(context.steamWorkshopUrl(' 3470764447 '), 'https://steamcommunity.com/sharedfiles/filedetails/?id=3470764447')
        assert.equal(context.steamWorkshopUrl('/home/asp/backgrounds/3470764447'), '')
        assert.equal(context.steamWorkshopUrl(''), '')
        assert.equal(context.steamWorkshopUrl(null), '')
    }
})

test('combo options are converted to a real JS array for DDropdown', () => {
    const { toJsArray } = loadParser()
    const converted = toJsArray({ 0: '1', 1: '2', length: 2 })
    assert.ok(Array.isArray(converted))
    assert.deepEqual(Array.from(converted), ['1', '2'])
    assert.deepEqual(Array.from(toJsArray(null)), [])
})

function loadFolderHelpers() {
    const qml = fs.readFileSync(path.join(__dirname, '..', 'DuxLwpeNgPlugin.qml'), 'utf8')
    const start = qml.indexOf('// BEGIN WallpaperFolderHelpers')
    const end = qml.indexOf('// END WallpaperFolderHelpers')
    assert.ok(start !== -1 && end > start, 'WallpaperFolderHelpers markers missing')
    const context = {}
    vm.createContext(context)
    vm.runInContext(qml.slice(start, end), context)
    const literal = qml.match(/readonly property string folderMigrationScript: ('(?:[^'\\]|\\.)*')/)
    assert.ok(literal, 'folderMigrationScript missing')
    context.migrationScript = vm.runInNewContext(literal[1])
    return context
}

test('wallpaper folder defaults to .local/share and rewrites DMS references', () => {
    const h = loadFolderHelpers()
    const oldDir = '/home/asp/.cache/DankMaterialShell/we_screenshots'
    const newDir = h.wallpaperFolderDefault('file:///home/asp/.local/share')
    assert.equal(newDir, '/home/asp/.local/share/dux-lwpe-ng/wallpapers')
    assert.equal(h.wallpaperFolderLegacy('/home/asp/.cache'), oldDir)

    const folders = h.rewriteManagedFolders([
        { path: oldDir, recursive: true, hidden: false, appearance: '' },
        { path: '/pics', recursive: true, hidden: false, appearance: 'dark' }
    ], oldDir, newDir)
    assert.deepEqual(JSON.parse(JSON.stringify(folders)), [
        { path: '/pics', recursive: true, hidden: false, appearance: 'dark' },
        { path: newDir, recursive: false, hidden: false, appearance: '' }
    ])
    assert.deepEqual(JSON.parse(JSON.stringify(h.rewriteManagedSelection([oldDir, '/pics'], oldDir, newDir))), [newDir, '/pics'])
    assert.deepEqual(JSON.parse(JSON.stringify(h.rewriteManagedSelection([], oldDir, newDir))), [])
    assert.equal(h.replaceManagedPath(oldDir + '/3533908186.jpg', oldDir, newDir), newDir + '/3533908186.jpg')
    assert.equal(h.replaceManagedPath('/pics/other.jpg', oldDir, newDir), '/pics/other.jpg')
})

test('folder migration script copies files and removes only the legacy folder', () => {
    const h = loadFolderHelpers()
    const root = fs.mkdtempSync(path.join(os.tmpdir(), 'dux-lwpe-folder-'))
    try {
        const src = path.join(root, 'old')
        const dst = path.join(root, 'new')
        fs.mkdirSync(path.join(src, 'crops'), { recursive: true })
        fs.writeFileSync(path.join(src, '1234.jpg'), 'wallpaper')
        fs.writeFileSync(path.join(src, 'crops', 'crop.jpg'), 'crop')
        execFileSync('bash', ['-c', h.migrationScript, 'bash', src, dst, '1'])
        assert.equal(fs.readFileSync(path.join(dst, '1234.jpg'), 'utf8'), 'wallpaper')
        assert.equal(fs.readFileSync(path.join(dst, 'crops', 'crop.jpg'), 'utf8'), 'crop')
        assert.equal(fs.existsSync(src), false)
    } finally {
        fs.rmSync(root, { recursive: true, force: true })
    }
})

test('visual effect settings are forwarded to the engine', () => {
    const { buildCommandArgs } = loadScript('js/CommandBuilder.js')
    const args = buildCommandArgs({
        screenMode: 'root',
        screenValue: 'eDP-1',
        sceneId: '3470764447',
        settings: {
            silent: true,
            fps: 144,
            positionX: 10,
            positionY: -5,
            flipX: true,
            flipY: true,
            playbackRate: 150,
            antialias: true,
            imageFilter: 'lutx32_amber',
            filterStrength: 75,
            brightness: 110,
            contrast: 90,
            saturation: 120,
            hueShift: 15
        }
    })
    const valueOf = flag => args[args.indexOf(flag) + 1]
    assert.equal(valueOf('--position-x'), '0.1')
    assert.equal(valueOf('--position-y'), '-0.05')
    assert.ok(args.includes('--flip-x'))
    assert.ok(args.includes('--flip-y'))
    assert.equal(valueOf('--playback-rate'), '1.5')
    assert.equal(valueOf('--antialias'), 'fxaa')
    assert.equal(valueOf('--image-filter'), 'lutx32_amber')
    assert.equal(valueOf('--filter-strength'), '0.75')
    assert.equal(valueOf('--brightness'), '1.1')
    assert.equal(valueOf('--contrast'), '0.9')
    assert.equal(valueOf('--saturation'), '1.2')
    assert.equal(valueOf('--hue-shift'), '15')
})

test('default visual effect settings emit no extra engine flags', () => {
    const { buildCommandArgs } = loadScript('js/CommandBuilder.js')
    const args = buildCommandArgs({
        screenMode: 'root',
        screenValue: 'eDP-1',
        sceneId: '3470764447',
        settings: { silent: true, fps: 144, positionX: 0, positionY: 0, flipX: false, flipY: false, playbackRate: 100, antialias: false, imageFilter: '', filterStrength: 100, brightness: 100, contrast: 100, saturation: 100, hueShift: 0 }
    })
    for (const flag of ['--position-x', '--position-y', '--flip-x', '--flip-y', '--playback-rate', '--antialias', '--image-filter', '--filter-strength', '--brightness', '--contrast', '--saturation', '--hue-shift']) {
        assert.ok(!args.includes(flag), flag + ' should not be passed for defaults')
    }
})

function loadColorUtils() {
    const qml = fs.readFileSync(path.join(__dirname, '..', 'ui/ScenePropertiesModal.qml'), 'utf8')
    const start = qml.indexOf('// BEGIN ColorUtils')
    const end = qml.indexOf('// END ColorUtils')
    assert.ok(start !== -1 && end > start, 'color marker missing from ScenePropertiesModal.qml')
    const context = {}
    vm.createContext(context)
    vm.runInContext(qml.slice(start, end), context)
    return context
}

test('color property accepts hex, rgba and comma or space separated input', () => {
    const colors = loadColorUtils()
    const parse = text => Array.from(colors.parseColorInput(text))
    assert.deepEqual(parse('#f00'), [1, 0, 0, 1])
    assert.deepEqual(parse('#f00a'), [1, 0, 0, 0xaa / 255])
    assert.deepEqual(parse('#ff8000'), [1, 128 / 255, 0, 1])
    assert.deepEqual(parse('#ff800080'), [1, 128 / 255, 0, 128 / 255])
    assert.deepEqual(parse('255, 128, 0, 255'), [1, 128 / 255, 0, 1])
    assert.deepEqual(parse('0.5 0.25 0 1'), [0.5, 0.25, 0, 1])
    assert.deepEqual(parse('rgba(255, 128, 0, 0.5)'), [1, 128 / 255, 0, 0.5])
    assert.deepEqual(parse('100%, 50%, 0%, 50%'), [1, 0.5, 0, 0.5])
    assert.equal(colors.formatColorHex([1, 128 / 255, 0, 0.5]), '#ff800080')
    assert.equal(colors.parseColorInput('#12345'), null)
    assert.equal(colors.parseColorInput('300, 0, 0, 1'), null)
    assert.equal(colors.parseColorInput('1, 2'), null)
    assert.equal(colors.parseColorInput(''), null)
})

function loadLiveSettings() {
    const qml = fs.readFileSync(path.join(__dirname, '..', 'DuxLwpeNgPlugin.qml'), 'utf8')
    const start = qml.indexOf('// BEGIN LiveSettings')
    const end = qml.indexOf('// END LiveSettings')
    assert.ok(start !== -1 && end > start, 'LiveSettings markers missing from DuxLwpeNgPlugin.qml')
    const context = { Utils: loadScript('js/Utils.js') }
    vm.createContext(context)
    vm.runInContext(qml.slice(start, end), context)
    return context
}

test('live settings patch only sends runtime-updatable engine keys', () => {
    const { liveSettingsPatch } = loadLiveSettings()
    const oldSettings = {
        positionX: 0, brightness: 100, fps: 30, flipX: false, imageFilter: "", antialias: false, volume: 50
    }
    const newSettings = {
        positionX: 25, brightness: 125, fps: 144, flipX: true, imageFilter: "lutx32_amber", antialias: true, volume: 80
    }
    const patch = liveSettingsPatch(oldSettings, newSettings)
    assert.equal(patch.restart, false)
    const map = {}
    for (let i = 0; i < patch.args.length; i += 2) map[patch.args[i]] = patch.args[i + 1]
    assert.deepEqual(map, {
        position_x: '0.25',
        brightness: '1.25',
        fps: '144',
        flip_x: 'true',
        image_filter: 'lutx32_amber',
        antialias: 'fxaa',
        volume: '80'
    })
})

test('live settings patch requests a restart for structural or scene-property changes', () => {
    const { liveSettingsPatch } = loadLiveSettings()
    for (const change of [
        { scaling: 'fill' },
        { silent: false },
        { pauseOnTiledOnly: false },
        { properties: { newproperty: true } },
        { disableParticles: true }
    ]) {
        const patch = liveSettingsPatch({ scaling: 'default' }, Object.assign({ scaling: 'default' }, change))
        assert.equal(patch.restart, true)
    }
})

test('scene settings patch ignores property changes but still reports restart/live differences', () => {
    const { sceneSettingsPatch } = loadLiveSettings()
    const live = sceneSettingsPatch(
        { properties: { newproperty: true }, brightness: 100 },
        { properties: { newproperty: false }, brightness: 120, positionX: 10 }
    )
    assert.equal(live.restart, false)
    const map = {}
    for (let i = 0; i < live.args.length; i += 2) map[live.args[i]] = live.args[i + 1]
    assert.deepEqual(map, { brightness: '1.2', position_x: '0.1' })
    const scalingOnly = sceneSettingsPatch({ scaling: 'fill' }, { scaling: 'fit' })
    assert.equal(scalingOnly.restart, false)
    assert.deepEqual(Array.from(scalingOnly.args), [])
    const restart = sceneSettingsPatch(
        { properties: { newproperty: true }, silent: true },
        { properties: { newproperty: false }, silent: false }
    )
    assert.equal(restart.restart, true)
})

test('live settings patch ignores explicit defaults that match built-ins', () => {
    const { liveSettingsPatch } = loadLiveSettings()
    const patch = liveSettingsPatch({}, {
        positionX: 0, flipX: false, brightness: 100, silent: true, pauseOnTiledOnly: true,
        imageFilter: "", antialias: false, fps: 30, volume: 50, properties: {}
    })
    assert.equal(patch.restart, false)
    assert.deepEqual(Array.from(patch.args), [])
})

test('plugin prefers lwpe and falls back to the old command name when unavailable', () => {
    const { buildCommandArgs } = loadScript('js/CommandBuilder.js')
    const base = {
        screenMode: 'root', screenValue: 'eDP-1', sceneId: '3470764447',
        settings: { silent: true, fps: 144 }
    }
    const args = buildCommandArgs(base)
    assert.equal(args[0], 'lwpe')
    assert.ok(!args.includes('--no-config'))
    assert.ok(buildCommandArgs(Object.assign({}, base, { noConfig: true })).includes('--no-config'))
    const fallback = buildCommandArgs(Object.assign({}, base, { engineCommand: 'linux-wallpaperengine' }))
    assert.equal(fallback[0], 'linux-wallpaperengine')
})

function loadEngineProbe() {
    const qml = fs.readFileSync(path.join(__dirname, '..', 'DuxLwpeNgPlugin.qml'), 'utf8')
    const start = qml.indexOf('// BEGIN EngineProbe')
    const end = qml.indexOf('// END EngineProbe')
    assert.ok(start !== -1 && end > start, 'EngineProbe markers missing from DuxLwpeNgPlugin.qml')
    const context = {}
    vm.createContext(context)
    vm.runInContext(qml.slice(start, end), context)
    return context
}

test('engine probe prefers lwpe/lwpectl and accepts the legacy command fallback', () => {
    const { parseEngineProbe } = loadEngineProbe()
    const modern = parseEngineProbe('ENGINE=lwpe\nCTL=1\nCONTROL=1\n')
    assert.deepEqual(JSON.parse(JSON.stringify(modern)), {
        engineCommand: 'lwpe', useLwpectl: true, supportsControl: true
    })
    const legacy = parseEngineProbe('ENGINE=linux-wallpaperengine\nCTL=0\nCONTROL=0\n')
    assert.deepEqual(JSON.parse(JSON.stringify(legacy)), {
        engineCommand: 'linux-wallpaperengine', useLwpectl: false, supportsControl: false
    })
})
