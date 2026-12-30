import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import qs.Common
import qs.Widgets
import qs.Modals.Common
import qs.Services
import qs.DCommon.Widgets
import "../js/Utils.js" as Utils

DModal {
    id: root

    property string sceneId: ""
    property string backgroundsDir: ""
    property string engineCommand: "lwpe"
    property var properties: []
    property var currentValues: ({})
    property var pluginSettings: null

    signal propertiesSaved(var properties)

    modalWidth: Math.min(screenWidth - 100, 700)
    modalHeight: Math.min(screenHeight - 100, 600)
    width: modalWidth
    height: modalHeight
    positioning: "center"
    allowStacking: true


    // BEGIN ColorUtils
    function normalizeColorArray(value) {
        if (!value || typeof value !== "object")
            return [0, 0, 0, 1]
        var result = [0, 0, 0, 1]
        for (var i = 0; i < 4; ++i) {
            var part = Number(value[i])
            if (!isFinite(part))
                part = i === 3 ? 1 : 0
            result[i] = Math.min(1, Math.max(0, part))
        }
        return result
    }

    function parseColorInput(text) {
        if (text === undefined || text === null)
            return null
        var input = String(text).trim()
        if (input === "")
            return null
        if (input.charAt(0) === "#") {
            var hex = input.slice(1).trim()
            if (!/^[0-9a-fA-F]+$/.test(hex))
                return null
            if (hex.length === 3 || hex.length === 4) {
                var expanded = ""
                for (var h = 0; h < hex.length; ++h)
                    expanded += hex.charAt(h) + hex.charAt(h)
                hex = expanded
            }
            if (hex.length === 6)
                hex += "ff"
            if (hex.length !== 8)
                return null
            return [
                parseInt(hex.slice(0, 2), 16) / 255,
                parseInt(hex.slice(2, 4), 16) / 255,
                parseInt(hex.slice(4, 6), 16) / 255,
                parseInt(hex.slice(6, 8), 16) / 255
            ]
        }
        var body = input
        var functional = input.match(/^rgba?\s*\((.*)\)$/i)
        if (functional)
            body = functional[1]
        var parts = body.split(/[,\s]+/).filter(function (part) { return part.length > 0 })
        if (parts.length === 3)
            parts.push("1")
        if (parts.length !== 4)
            return null
        var values = []
        for (var p = 0; p < parts.length; ++p) {
            var raw = parts[p]
            var percent = false
            if (raw.charAt(raw.length - 1) === "%") {
                raw = raw.slice(0, -1)
                percent = true
            }
            if (!/^[+-]?(?:\d+\.?\d*|\.\d+)$/.test(raw))
                return null
            var parsed = parseFloat(raw)
            if (!isFinite(parsed) || parsed < 0)
                return null
            if (percent)
                parsed /= 100
            else if (parsed > 1) {
                if (parsed > 255)
                    return null
                parsed /= 255
            }
            values.push(Math.min(1, parsed))
        }
        return values
    }

    function formatColorHex(value) {
        var color = normalizeColorArray(value)
        var parts = []
        for (var i = 0; i < 4; ++i) {
            var hex = Math.round(color[i] * 255).toString(16)
            parts.push(hex.length < 2 ? "0" + hex : hex)
        }
        return "#" + parts.join("")
    }
    // END ColorUtils

    // BEGIN PropertiesParser (kept in this QML file so plugin reload busts parser caches too)
    function decodeEntities(text) {
        return String(text).replace(/&(#x[0-9a-fA-F]+|#[0-9]+|[a-zA-Z]+);/g, function (match, entity) {
            if (entity.charAt(0) === "#") {
                var hex = entity.charAt(1).toLowerCase() === "x"
                var code = parseInt(hex ? entity.slice(2) : entity.slice(1), hex ? 16 : 10)
                if (isFinite(code) && code > 0 && code <= 0xffff)
                    return String.fromCharCode(code)
                return match
            }
            switch (entity) {
            case "nbsp": return " "
            case "amp": return "&"
            case "lt": return "<"
            case "gt": return ">"
            case "quot": return "\""
            case "apos": return "'"
            default: return match
            }
        })
    }

    function cleanHtmlText(text) {
        return String(text).replace(/\u00a0/g, " ")
            .replace(/[ \t\r\f\v]+/g, " ")
            .replace(/ *\n */g, "\n")
            .replace(/\n{2,}/g, "\n")
            .trim()
    }

    function parseSceneHtml(input) {
        if (input === undefined || input === null)
            return { plain: "", rich: "" }
        var raw = String(input)
        var plain = ""
        var rich = ""
        var href = ""
        var hrefText = false
        var i = 0

        function escapeHtml(text) {
            return text.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
        }
        function appendText(text) {
            if (!text)
                return
            var decoded = decodeEntities(text)
            plain += decoded
            var escaped = escapeHtml(decoded)
            if (href !== "") {
                if (decoded.trim() !== "")
                    hrefText = true
                rich += '<a href="' + href + '">' + escaped + '</a>'
            } else {
                rich += escaped
            }
        }
        function appendBreak() {
            if (plain.length > 0 && plain.charAt(plain.length - 1) !== "\n")
                plain += "\n"
            if (rich.length > 0 && !/<br\/>$/.test(rich))
                rich += "<br/>"
        }
        function closeLink() {
            if (href !== "" && !hrefText) {
                plain += href
                rich += '<a href="' + href + '">' + href + '</a>'
            }
            href = ""
            hrefText = false
        }
        function escapeHref(url) {
            return escapeHtml(url).replace(/"/g, "&quot;")
        }

        while (i < raw.length) {
            var lt = raw.indexOf("<", i)
            if (lt === -1) {
                appendText(raw.slice(i))
                break
            }
            if (lt > i)
                appendText(raw.slice(i, lt))
            var gt = raw.indexOf(">", lt + 1)
            if (gt === -1) {
                appendText(raw.slice(lt))
                break
            }
            var tag = raw.slice(lt + 1, gt).trim()
            var lower = tag.toLowerCase()
            if (lower.indexOf("!--") === 0) {
                var commentEnd = raw.indexOf("-->", lt + 4)
                i = commentEnd === -1 ? raw.length : commentEnd + 3
                continue
            }
            if (/^br\b/.test(lower)) {
                appendBreak()
            } else if (/^\/?(p|div|center|h[1-6]|li|tr|hr|blockquote)\b/.test(lower)) {
                appendBreak()
            } else if (lower === "a" || lower.indexOf("a ") === 0 || lower.indexOf("a\t") === 0) {
                closeLink()
                var match = tag.match(/\bhref\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'<>`]+))/i)
                if (match) {
                    var url = decodeEntities(match[1] || match[2] || match[3] || "").trim()
                    if (/^(https?:|mailto:)/i.test(url))
                        href = escapeHref(url)
                }
            } else if (lower === "/a") {
                closeLink()
            }
            i = gt + 1
        }
        closeLink()

        plain = cleanHtmlText(plain)
        var parts = rich.split(/(<[^>]*>)/g)
        for (var p = 0; p < parts.length; ++p) {
            if (parts[p].charAt(0) !== "<")
                parts[p] = parts[p].replace(/\u00a0/g, " ").replace(/[ \t\r\f\v]+/g, " ")
        }
        rich = parts.join("")
            .replace(/ *<br\/> */g, "<br/>")
            .replace(/(<br\/>){2,}/g, "<br/>")
            .replace(/^(<br\/>)+/, "")
            .replace(/(<br\/>)+$/, "")
            .trim()
        return { plain: plain, rich: rich }
    }

    function parseFiniteNumber(text) {
        var value = parseFloat(text)
        return isFinite(value) ? value : null
    }

    // Repeater hands nested arrays back as QVariantList, which DDropdown's Array.isArray checks reject.
    function toJsArray(list) {
        return Array.prototype.slice.call(list || [])
    }

    function parseProperties(output) {
        var lines = String(output || "").replace(/\r/g, "").split("\n")
        var parsedProperties = []
        var currentProperty = null

        for (var i = 0; i < lines.length; ++i) {
            var line = lines[i]
            var trimmed = line.trim()

            if (!trimmed || trimmed.indexOf("Running with:") === 0 || trimmed.indexOf("Found user setting") === 0)
                continue

            var header = line.match(/^([A-Za-z0-9_]+)\s+-\s+(slider|color|boolean|combo|textinput|text|file|scene texture)\s*$/)
            if (header) {
                if (currentProperty && !currentProperty.skip)
                    parsedProperties.push(currentProperty)

                var rawType = header[2]
                if (rawType === "text" || rawType === "file" || rawType === "scene texture") {
                    currentProperty = { skip: true }
                    continue
                }

                currentProperty = {
                    name: header[1],
                    type: rawType === "boolean" ? "bool" : rawType,
                    text: "",
                    richText: "",
                    value: null
                }
                continue
            }

            if (!currentProperty || currentProperty.skip)
                continue

            if (trimmed.indexOf("Text:") === 0) {
                var parsedText = parseSceneHtml(trimmed.slice(5).trim())
                currentProperty.text = parsedText.plain
                currentProperty.richText = parsedText.rich
                continue
            }

            if (trimmed.indexOf("Value:") === 0) {
                var raw = trimmed.slice(6).trim()
                if (currentProperty.type === "slider") {
                    var value = parseFiniteNumber(raw)
                    if (value !== null)
                        currentProperty.value = value
                } else if (currentProperty.type === "color") {
                    var colorParts = raw.split(/[,\s]+/).filter(function (part) { return part.length > 0 })
                    var values = colorParts.map(parseFloat)
                    if ((values.length === 3 || values.length === 4) && values.every(isFinite)) {
                        if (values.length === 3)
                            values.push(1)
                        currentProperty.value = values
                    }
                } else if (currentProperty.type === "bool") {
                    currentProperty.value = raw === "1" || raw.toLowerCase() === "true"
                } else {
                    currentProperty.value = raw
                }
                continue
            }

            if (currentProperty.type === "slider") {
                if (trimmed.indexOf("Min:") === 0) {
                    var minValue = parseFiniteNumber(trimmed.slice(4).trim())
                    if (minValue !== null)
                        currentProperty.min = minValue
                } else if (trimmed.indexOf("Max:") === 0) {
                    var maxValue = parseFiniteNumber(trimmed.slice(4).trim())
                    if (maxValue !== null)
                        currentProperty.max = maxValue
                } else if (trimmed.indexOf("Step:") === 0) {
                    var stepValue = parseFiniteNumber(trimmed.slice(5).trim())
                    if (stepValue !== null)
                        currentProperty.step = stepValue
                }
            } else if (currentProperty.type === "combo") {
                if (trimmed.indexOf("Values:") === 0) {
                    currentProperty.options = []
                } else if (currentProperty.options && trimmed.indexOf(" = ") !== -1) {
                    currentProperty.options.push(trimmed.split(" = ")[0].trim())
                }
            }
        }

        if (currentProperty && !currentProperty.skip)
            parsedProperties.push(currentProperty)

        return parsedProperties
    }
    // END PropertiesParser

    onOpened: {
        if (sceneId) {
            properties = []
            currentValues = {}
            loadProperties()
        }
    }

    onDialogClosed: {
        Qt.callLater(() => {
            properties = []
            currentValues = {}
        })
    }

    onSceneIdChanged: {
        if (sceneId && shouldBeVisible) {
            properties = []
            currentValues = {}
            loadProperties()
        }
    }

    content: Item {
        anchors.fill: parent

        Rectangle {
            id: header
            width: parent.width
            height: 60
            color: Theme.surfaceContainer

            Row {
                anchors.left: parent.left
                anchors.leftMargin: Theme.spacingL
                anchors.verticalCenter: parent.verticalCenter
                spacing: Theme.spacingM

                DIcon {
                    name: "tune"
                    size: Theme.iconSize
                    anchors.verticalCenter: parent.verticalCenter
                }

                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 4

                    StyledText {
                        text: "Scene Properties"
                        font.pixelSize: Theme.fontSizeLarge
                        font.weight: Font.Bold
                    }

                    StyledText {
                        text: "Scene ID: " + sceneId
                        font.pixelSize: Theme.fontSizeSmall
                        opacity: 0.7
                    }
                }
            }

            DButton {
                anchors.right: parent.right
                anchors.rightMargin: Theme.spacingL
                anchors.verticalCenter: parent.verticalCenter
                text: "Close"
                onClicked: root.close()
            }
        }

        Rectangle {
            id: contentContainer
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: header.bottom
            anchors.bottom: footer.top
            width: parent.width
            color: "transparent"

            Flickable {
                id: propertiesFlickable
                anchors.fill: parent
                anchors.margins: Theme.spacingL
                contentHeight: propertiesColumn.implicitHeight
                clip: true

                ScrollBar.vertical: ScrollBar {
                    policy: ScrollBar.AsNeeded
                }

                Column {
                    id: propertiesColumn
                    width: parent.width
                    spacing: Theme.spacingL

                    StyledText {
                        text: {
                            if (properties.length > 0) {
                                return "Configure scene properties below:"
                            } else if (propertiesLoader.running) {
                                return "Loading properties..."
                            } else {
                                return ""
                            }
                        }
                        font.pixelSize: Theme.fontSizeMedium
                        opacity: 0.7
                        visible: text !== ""
                    }

                    Repeater {
                        model: properties

                        delegate: Rectangle {
                            width: propertiesColumn.width
                            height: propertyContent.implicitHeight + Theme.spacingM * 2
                            color: Theme.surface
                            radius: Theme.cornerRadius
                            border.width: 1
                            border.color: Theme.outline

                            Column {
                                id: propertyContent
                                anchors.fill: parent
                                anchors.margins: Theme.spacingM
                                spacing: Theme.spacingS

                                Row {
                                    width: parent.width
                                    spacing: Theme.spacingS

                                    StyledText {
                                        text: modelData.richText || modelData.text || modelData.name
                                        textFormat: modelData.richText ? Text.RichText : Text.PlainText
                                        linkColor: Theme.primary
                                        onLinkActivated: (url) => Qt.openUrlExternally(url)
                                        font.pixelSize: Theme.fontSizeMedium
                                        font.weight: Font.Medium
                                        width: parent.width - propertyType.width - Theme.spacingS
                                        wrapMode: Text.Wrap
                                    }

                                    Rectangle {
                                        id: propertyType
                                        width: 60
                                        height: 24
                                        radius: 12
                                        color: Theme.primaryContainer

                                        StyledText {
                                            anchors.centerIn: parent
                                            text: modelData.type
                                            font.pixelSize: Theme.fontSizeSmall
                                            color: Theme.surfaceContainer
                                        }
                                    }
                                }

                                Loader {
                                    width: parent.width
                                    sourceComponent: {
                                        if (modelData.type === "slider") {
                                            return sliderComponent
                                        } else if (modelData.type === "color") {
                                            return colorComponent
                                        } else if (modelData.type === "bool") {
                                            return boolComponent
                                        } else if (modelData.type === "combo") {
                                            return comboComponent
                                        } else if (modelData.type === "textinput") {
                                            return textInputComponent
                                        }
                                        return null
                                    }

                                    property var propertyData: modelData
                                }
                            }
                        }
                    }

                    StyledText {
                        text: "No configurable properties found for this scene"
                        font.pixelSize: Theme.fontSizeMedium
                        opacity: 0.7
                        visible: properties.length === 0 && !propertiesLoader.running
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                    }
                }
            }
        }

        Rectangle {
            id: footer
            width: parent.width
            height: 60
            anchors.bottom: parent.bottom
            color: Theme.surfaceContainer

            Row {
                anchors.right: parent.right
                anchors.rightMargin: Theme.spacingL
                anchors.verticalCenter: parent.verticalCenter
                spacing: Theme.spacingM

                DButton {
                    text: "Reset to Defaults"
                    enabled: properties.length > 0
                    onClicked: resetToDefaults()
                }

                DButton {
                    text: "Cancel"
                    onClicked: root.close()
                }

                DButton {
                    text: "Apply"
                    enabled: properties.length > 0
                    onClicked: {
                        saveProperties()
                        propertiesSaved(currentValues)
                        root.close()
                    }
                }
            }
        }
    }

    Component {
        id: sliderComponent

        Column {
            width: parent.width
            spacing: Theme.spacingS

            Row {
                width: parent.width
                spacing: Theme.spacingM

                StyledText {
                    text: "Value:"
                    font.pixelSize: Theme.fontSizeSmall
                    anchors.verticalCenter: parent.verticalCenter
                    width: 60
                }

                SliderInput {
                    id: propertyValueInput
                    width: parent.width - 60 - Theme.spacingM
                    minimum: propertyData.min !== undefined ? propertyData.min : 0
                    maximum: propertyData.max !== undefined ? propertyData.max : 100
                    decimals: 2
                    anchors.verticalCenter: parent.verticalCenter

                    Binding {
                        target: propertyValueInput
                        property: "value"
                        value: currentValues[propertyData.name] !== undefined
                            ? currentValues[propertyData.name]
                            : (propertyData.value !== undefined ? propertyData.value : minimum)
                    }

                    onValueEdited: (newValue) => {
                        setPropertyValue(propertyData.name, newValue)
                    }
                }
            }

            StyledText {
                text: "Range: " + (propertyData.min || 0) + " - " + (propertyData.max || 100)
                font.pixelSize: Theme.fontSizeSmall
                opacity: 0.5
            }
        }
    }

    Component {
        id: colorComponent

        Column {
            property var colorValue: {
                var raw = currentValues[propertyData.name] !== undefined
                    ? currentValues[propertyData.name]
                    : propertyData.value
                return normalizeColorArray(raw)
            }
            width: parent.width
            spacing: Theme.spacingS

            Row {
                width: parent.width
                spacing: Theme.spacingM

                StyledText {
                    text: "Color:"
                    font.pixelSize: Theme.fontSizeSmall
                    anchors.verticalCenter: parent.verticalCenter
                    width: 60
                }

                DColorButton {
                    id: colorPickerButton
                    width: 34
                    height: 34
                    swatchColor: Qt.rgba(colorValue[0], colorValue[1], colorValue[2], colorValue[3])
                    tooltipText: "Choose color"
                    anchors.verticalCenter: parent.verticalCenter

                    onClicked: {
                        if (typeof PopoutService === "undefined" || !PopoutService.colorPickerModal)
                            return
                        const picker = PopoutService.colorPickerModal
                        picker.selectedColor = colorPickerButton.swatchColor
                        picker.pickerTitle = "Choose Color"
                        picker.onColorSelectedCallback = function (selected) {
                            setPropertyValue(propertyData.name, normalizeColorArray([
                                Number(selected.r), Number(selected.g), Number(selected.b), Number(selected.a)
                            ]))
                        }
                        picker.show(true)
                    }
                }

                DTextField {
                    id: colorTextInput
                    width: parent.width - 60 - colorPickerButton.width - Theme.spacingM * 2
                    placeholderText: "#rrggbbaa or r,g,b,a"
                    anchors.verticalCenter: parent.verticalCenter

                    Binding {
                        target: colorTextInput
                        property: "text"
                        value: formatColorHex(colorValue)
                        when: !colorTextInput.activeFocus
                    }

                    onEditingFinished: {
                        var parsed = parseColorInput(colorTextInput.text)
                        if (parsed === null) {
                            colorTextInput.text = formatColorHex(colorValue)
                            return
                        }
                        setPropertyValue(propertyData.name, parsed)
                        colorTextInput.text = formatColorHex(parsed)
                    }
                }
            }

            Row {
                width: parent.width
                spacing: Theme.spacingM

                StyledText {
                    text: "RGBA:"
                    font.pixelSize: Theme.fontSizeSmall
                    anchors.verticalCenter: parent.verticalCenter
                    width: 60
                }

                Row {
                    spacing: Theme.spacingS
                    anchors.verticalCenter: parent.verticalCenter

                    Repeater {
                        model: ["R", "G", "B", "A"]

                        Row {
                            spacing: 4

                            StyledText {
                                text: modelData + ":"
                                font.pixelSize: Theme.fontSizeSmall
                                width: 20
                                anchors.verticalCenter: parent.verticalCenter
                            }

                            DSlider {
                                id: colorSlider
                                width: 80
                                minimum: 0
                                maximum: 255
                                showValue: false
                                value: Math.round(colorValue[index] * 255)

                                onSliderValueChanged: {
                                    var colorArray = colorValue.slice()
                                    colorArray[index] = value / 255
                                    setPropertyValue(propertyData.name, colorArray)
                                }
                            }

                            StyledText {
                                text: Math.round(colorSlider.value)
                                font.pixelSize: Theme.fontSizeSmall
                                width: 30
                                anchors.verticalCenter: parent.verticalCenter
                            }
                        }
                    }
                }
            }
        }
    }

    Component {
        id: boolComponent

        Row {
            width: parent.width
            spacing: Theme.spacingM

            StyledText {
                text: "Enabled:"
                font.pixelSize: Theme.fontSizeSmall
                anchors.verticalCenter: parent.verticalCenter
            }

            DToggle {
                checked: currentValues[propertyData.name] !== undefined ?
                        currentValues[propertyData.name] :
                        (propertyData.value !== undefined ? propertyData.value : false)

                onToggled: checked => {
                    setPropertyValue(propertyData.name, checked)
                }
            }
        }
    }

    Component {
        id: comboComponent

        Column {
            width: parent.width
            spacing: Theme.spacingS

            Row {
                width: parent.width
                spacing: Theme.spacingM

                StyledText {
                    text: "Option:"
                    font.pixelSize: Theme.fontSizeSmall
                    anchors.verticalCenter: parent.verticalCenter
                    width: 60
                }

                DDropdown {
                    width: parent.width - 60 - Theme.spacingM
                    options: root.toJsArray(propertyData.options)
                    currentValue: currentValues[propertyData.name] !== undefined ?
                                 currentValues[propertyData.name] :
                                 (propertyData.value || (propertyData.options && propertyData.options[0]) || "")
                    compactMode: true

                    onValueChanged: (value) => {
                        setPropertyValue(propertyData.name, value)
                    }
                }
            }
        }
    }

    Component {
        id: textInputComponent

        Row {
            width: parent.width
            spacing: Theme.spacingM

            StyledText {
                text: "Value:"
                font.pixelSize: Theme.fontSizeSmall
                anchors.verticalCenter: parent.verticalCenter
                width: 60
            }

            DTextField {
                id: propertyTextInput
                width: parent.width - 60 - Theme.spacingM
                anchors.verticalCenter: parent.verticalCenter

                Binding {
                    target: propertyTextInput
                    property: "text"
                    value: currentValues[propertyData.name] !== undefined
                        ? String(currentValues[propertyData.name])
                        : (propertyData.value !== undefined ? String(propertyData.value) : "")
                    when: !propertyTextInput.activeFocus
                }

                onEditingFinished: {
                    setPropertyValue(propertyData.name, text)
                }
            }
        }
    }

    Component.onCompleted: {
        if (sceneId) {
            loadProperties()
        }
    }

    // reassign (not mutate) so the change signal fires and bindings refresh
    function setPropertyValue(name, value) {
        var updated = Object.assign({}, currentValues)
        updated[name] = value
        currentValues = updated
    }

    function loadProperties() {
        propertiesLoader.command = [engineCommand || "lwpe", Utils.resolveBgArg(sceneId, backgroundsDir), "--list-properties"]
        propertiesLoader.running = true
    }

    Process {
        id: propertiesLoader
        property string propertiesOutput: ""

        stdout: SplitParser {
            onRead: (data) => {
                propertiesLoader.propertiesOutput += data + "\n"
            }
        }

        onExited: (code) => {
            if (code === 0 && propertiesOutput) {
                properties = parseProperties(propertiesOutput)
                loadSavedValues()
            } else {
                properties = []
            }
            propertiesOutput = ""
        }
    }

    function loadSavedValues() {
        if (pluginSettings) {
            currentValues = pluginSettings.getSceneProperties(sceneId) || {}
        }
    }

    function saveProperties() {
        if (pluginSettings) {
            pluginSettings.saveSceneProperties(sceneId, currentValues)
        }
    }

    function resetToDefaults() {
        var defaults = {}
        for (const prop of properties) {
            if (prop.value !== undefined) {
                defaults[prop.name] = prop.value
            }
        }
        currentValues = defaults
    }
}
