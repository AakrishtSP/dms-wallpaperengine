import QtQuick
import qs.Common
import qs.Widgets
import qs.DCommon.Widgets

Row {
    id: root

    property real value: minimum
    property real minimum: 0
    property real maximum: 100
    property int decimals: 0
    property string unit: ""
    // Local value tracks drag/typing immediately; `value` is the externally bound value.
    property real currentValue: value

    signal valueEdited(real newValue)

    spacing: Theme.spacingS

    onValueChanged: {
        if (root.value !== root.currentValue) {
            root.currentValue = root.value
        }
    }

    function clampValue(v) {
        if (typeof v !== "number" || !isFinite(v)) {
            return root.currentValue
        }
        var lo = Number(root.minimum)
        var hi = Number(root.maximum)
        var clamped = Math.min(hi, Math.max(lo, v))
        if (root.decimals > 0) {
            return Number(clamped.toFixed(root.decimals))
        }
        return Math.round(clamped)
    }

    function formatValue(v) {
        if (root.decimals > 0) {
            return Number(v).toFixed(root.decimals)
        }
        return String(Math.round(v))
    }

    function commitValue(v) {
        var next = root.clampValue(v)
        if (next !== root.currentValue) {
            root.currentValue = next
            root.valueEdited(next)
        } else if (!input.activeFocus) {
            input.text = root.formatValue(root.currentValue)
        }
    }

    DSlider {
        id: slider
        width: root.width - input.width - (unitLabel.visible ? unitLabel.implicitWidth + root.spacing : 0) - root.spacing
        minimum: root.minimum
        maximum: root.maximum
        showValue: false
        anchors.verticalCenter: parent.verticalCenter

        Binding {
            target: slider
            property: "value"
            value: root.currentValue
        }

        onSliderValueChanged: {
            if (Math.abs(value - root.currentValue) > 1e-9) {
                root.commitValue(value)
            }
        }
    }

    DTextField {
        id: input
        width: 64
        anchors.verticalCenter: parent.verticalCenter

        Binding {
            target: input
            property: "text"
            value: root.formatValue(root.currentValue)
            when: !input.activeFocus
        }

        onEditingFinished: {
            var cleaned = String(input.text).replace(",", ".").replace(/[^0-9.\-]/g, "")
            var parsed = parseFloat(cleaned)
            if (isFinite(parsed)) {
                root.commitValue(parsed)
            }
            input.text = root.formatValue(root.currentValue)
        }
    }

    StyledText {
        id: unitLabel
        visible: root.unit !== ""
        text: root.unit
        font.pixelSize: Theme.fontSizeSmall
        anchors.verticalCenter: parent.verticalCenter
    }
}
