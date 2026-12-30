const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const test = require('node:test')
const vm = require('node:vm')

function loadScript(relativePath) {
    const context = {}
    vm.createContext(context)
    vm.runInContext(fs.readFileSync(path.join(__dirname, '..', relativePath), 'utf8'), context)
    return context
}

test('slider before a textinput keeps its own value instead of NaN and strips HTML labels', () => {
    const { parseProperties } = loadScript('js/PropertiesParser.js')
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

    const parsed = JSON.parse(JSON.stringify(parseProperties(output)))
    assert.equal(parsed.length, 3)
    assert.equal(parsed[0].name, '_01')
    assert.equal(parsed[0].type, 'slider')
    assert.equal(parsed[0].value, 0)
    assert.equal(parsed[0].text, '🔘组件随音频感应变化大小（拉至0取消）Component changes size')

    assert.deepEqual(parsed[1], {
        name: '_2',
        type: 'textinput',
        text: '自定义文字2',
        value: '（可自定义文字）'
    })

    assert.equal(parsed[2].name, 'x')
    assert.equal(parsed[2].value, -0.5)
    assert.equal(parsed[2].text, '星期位置X Week position X')
})

test('color, bool, combo and text properties parse without HTML or NaN', () => {
    const { parseProperties } = loadScript('js/PropertiesParser.js')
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

    const parsed = JSON.parse(JSON.stringify(parseProperties(output)))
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
