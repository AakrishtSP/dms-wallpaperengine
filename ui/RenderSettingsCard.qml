import QtQuick
import qs.Common
import qs.Widgets
import qs.DCommon.Widgets

Column {
    id: root

    property var getOutputSetting
    property var saveOutputSetting
    property string settingsSceneId: ""
    property string heading: "Wallpaper Settings"
    property string subheading: ""
    readonly property var hwdecOptions: [
        "Automatic",
        "AMD VAAPI (zero-copy)",
        "AMD VAAPI (copy-back)",
        "NVIDIA NVDEC (copy-back)",
        "Software decoding"
    ]

    signal configurePropertiesRequested()

    function hwdecDisplay(value) {
        switch (value) {
        case "vaapi": return "AMD VAAPI (zero-copy)"
        case "vaapi-copy": return "AMD VAAPI (copy-back)"
        case "nvdec-copy": return "NVIDIA NVDEC (copy-back)"
        case "no": return "Software decoding"
        default: return "Automatic"
        }
    }

    function hwdecValue(label) {
        switch (label) {
        case "AMD VAAPI (zero-copy)": return "vaapi"
        case "AMD VAAPI (copy-back)": return "vaapi-copy"
        case "NVIDIA NVDEC (copy-back)": return "nvdec-copy"
        case "Software decoding": return "no"
        default: return "auto"
        }
    }

    width: parent.width
    spacing: Theme.spacingM

    StyledText {
        text: root.heading
        font.pixelSize: Theme.fontSizeMedium
        font.weight: Font.Medium
    }

    StyledText {
        visible: root.subheading !== ""
        text: root.subheading
        font.pixelSize: Theme.fontSizeSmall * 0.9
        opacity: 0.6
        width: parent.width
        wrapMode: Text.Wrap
    }

    Column {
        width: parent.width
        spacing: 2

        Row {
            id: scalingRow
            width: parent.width
            spacing: Theme.spacingM

            StyledText {
                text: "Scaling"
                font.pixelSize: Theme.fontSizeSmall
                width: 180
                anchors.verticalCenter: parent.verticalCenter
            }

            DDropdown {
                id: scalingDropdown
                width: parent.width - 180 - Theme.spacingM
                options: ["default", "stretch", "fit", "fill"]
                compactMode: true

                Binding {
                    target: scalingDropdown
                    property: "currentValue"
                    value: getOutputSetting("scaling", "default")
                }

                onValueChanged: (value) => {
                    saveOutputSetting("scaling", value)
                }
            }
        }
        StyledText {
            text: "How the wallpaper is scaled to fit the screen"
            font.pixelSize: Theme.fontSizeSmall * 0.9
            opacity: 0.5
            width: parent.width
            wrapMode: Text.Wrap
        }
    }

    Timer {
        id: fpsDebounceTimer
        interval: 500
        repeat: false
        onTriggered: {
            saveOutputSetting("fps", Math.round(fpsInput.currentValue))
        }
    }

    Column {
        width: parent.width
        spacing: 2

        Row {
            id: fpsRow
            width: parent.width
            spacing: Theme.spacingM

            StyledText {
                text: "FPS"
                font.pixelSize: Theme.fontSizeSmall
                width: 180
                anchors.verticalCenter: parent.verticalCenter
            }

            SliderInput {
                id: fpsInput
                width: parent.width - 180 - Theme.spacingM
                minimum: 10
                maximum: 240
                unit: "fps"
                anchors.verticalCenter: parent.verticalCenter

                Binding {
                    target: fpsInput
                    property: "value"
                    value: getOutputSetting("fps", 30)
                }

                onValueEdited: (newValue) => {
                    fpsDebounceTimer.restart()
                }
            }
        }
        StyledText {
            text: "Frame rate for the animated wallpaper (effective maximum is the display refresh rate)"
            font.pixelSize: Theme.fontSizeSmall * 0.9
            opacity: 0.5
            width: parent.width
            wrapMode: Text.Wrap
        }
    }

    Column {
        width: parent.width
        spacing: 2

        Row {
            id: hwdecRow
            width: parent.width
            spacing: Theme.spacingM

            StyledText {
                text: "Hardware Decoder"
                font.pixelSize: Theme.fontSizeSmall
                width: 180
                anchors.verticalCenter: parent.verticalCenter
            }

            DankDropdown {
                id: hwdecDropdown
                width: parent.width - 180 - Theme.spacingM
                options: root.hwdecOptions
                compactMode: true

                Binding {
                    target: hwdecDropdown
                    property: "currentValue"
                    value: root.hwdecDisplay(getOutputSetting("hwdec", "auto"))
                }

                onValueChanged: (value) => {
                    saveOutputSetting("hwdec", root.hwdecValue(value))
                }
            }
        }
        StyledText {
            text: "Automatic uses zero-copy VAAPI on AMD GPUs with lwpe-ng; explicit AMD/NVIDIA options override it"
            font.pixelSize: Theme.fontSizeSmall * 0.9
            opacity: 0.5
            width: parent.width
            wrapMode: Text.Wrap
        }
    }

    Column {
        width: parent.width
        spacing: 2

        Row {
            id: silentRow
            width: parent.width
            spacing: Theme.spacingM

            StyledText {
                text: "Silent Mode"
                font.pixelSize: Theme.fontSizeSmall
                width: 180
                anchors.verticalCenter: parent.verticalCenter
            }

            DToggle {
                id: silentToggle
                anchors.verticalCenter: parent.verticalCenter

                Binding {
                    target: silentToggle
                    property: "checked"
                    value: getOutputSetting("silent", true)
                }

                onToggled: {
                    saveOutputSetting("silent", checked)
                }
            }
        }
        StyledText {
            text: "Mute all wallpaper audio"
            font.pixelSize: Theme.fontSizeSmall * 0.9
            opacity: 0.5
            width: parent.width
            wrapMode: Text.Wrap
        }
    }

    Timer {
        id: volumeDebounceTimer
        interval: 500
        repeat: false
        onTriggered: {
            saveOutputSetting("volume", Math.round(volumeInput.currentValue))
        }
    }

    Column {
        width: parent.width
        spacing: 2
        visible: !getOutputSetting("silent", true)

        Row {
            id: volumeRow
            width: parent.width
            spacing: Theme.spacingM

            StyledText {
                text: "Volume"
                font.pixelSize: Theme.fontSizeSmall
                width: 180
                anchors.verticalCenter: parent.verticalCenter
            }

            SliderInput {
                id: volumeInput
                width: parent.width - 180 - Theme.spacingM
                minimum: 0
                maximum: 100
                unit: "%"
                anchors.verticalCenter: parent.verticalCenter

                Binding {
                    target: volumeInput
                    property: "value"
                    value: getOutputSetting("volume", 50)
                }

                onValueEdited: (newValue) => {
                    volumeDebounceTimer.restart()
                }
            }
        }
        StyledText {
            text: "Audio volume when silent mode is off"
            font.pixelSize: Theme.fontSizeSmall * 0.9
            opacity: 0.5
            width: parent.width
            wrapMode: Text.Wrap
        }
    }

    Rectangle {
        width: parent.width
        height: 1
        color: Theme.outlineStrong
    }

    StyledText {
        text: "Advanced Settings"
        font.pixelSize: Theme.fontSizeMedium
        font.weight: Font.Medium
    }

    Column {
        width: parent.width
        spacing: Theme.spacingM

        Component {
            id: settingGroupComponent
            Column {
                property string title: ""
                width: parent.width
                spacing: Theme.spacingS

                StyledText {
                    text: title
                    font.pixelSize: Theme.fontSizeSmall
                    font.weight: Font.Bold
                    opacity: 0.8
                }
            }
        }

        Component {
            id: toggleItemComponent
            Column {
                property string label: ""
                property string description: ""
                property string settingKey: ""
                property bool defaultVal: false
                width: parent.width
                spacing: 2

                Row {
                    width: parent.width
                    spacing: Theme.spacingM
                    StyledText {
                        text: label
                        font.pixelSize: Theme.fontSizeSmall
                        width: 180
                        anchors.verticalCenter: parent.verticalCenter
                    }
                    DToggle {
                        anchors.verticalCenter: parent.verticalCenter
                        checked: getOutputSetting(settingKey, defaultVal)
                        onToggled: (checked) => {
                            saveOutputSetting(settingKey, checked)
                        }
                    }
                }
                StyledText {
                    text: description
                    font.pixelSize: Theme.fontSizeSmall * 0.9
                    opacity: 0.5
                    width: parent.width
                    wrapMode: Text.Wrap
                }
            }
        }

        function createGroup(title, items) {
            var group = settingGroupComponent.createObject(this, { title: title })
            for (var i = 0; i < items.length; i++) {
                toggleItemComponent.createObject(group, items[i])
            }
        }

        Component.onCompleted: {
            createGroup("Performance & Rendering", [
                {
                    label: "Disable Particles",
                    description: "Disables particles for the backgrounds",
                    settingKey: "disableParticles"
                },
                {
                    label: "Disable Parallax",
                    description: "Disables parallax effect for the backgrounds",
                    settingKey: "disableParallax"
                },
                {
                    label: "No Fullscreen Pause",
                    description: "Prevents the background pausing when an app is fullscreen",
                    settingKey: "noFullscreenPause"
                },
                {
                    label: "Pause Only Active",
                    description: "Wayland only: pause only when a fullscreen window is active (activated)",
                    settingKey: "fullscreenPauseOnlyActive"
                },
                {
                    label: "Pause On Any Window",
                    description: "Pause while any non-minimized window is focused (for tiling compositors like Hyprland and niri)",
                    settingKey: "pauseOnAnyWindow"
                },
                {
                    label: "Pause Only Tiled Windows",
                    description: "With Pause On Any Window enabled, ignore floating windows that are not fullscreen or maximized",
                    settingKey: "pauseOnTiledOnly",
                    defaultVal: true
                }
            ])

            createGroup("Audio", [
                {
                    label: "No Auto Mute",
                    description: "Disables the automute when an app is playing sound",
                    settingKey: "noAutoMute"
                },
                {
                    label: "No Audio Processing",
                    description: "Disables audio processing for backgrounds",
                    settingKey: "noAudioProcessing"
                }
            ])

            createGroup("Interaction", [
                {
                    label: "Disable Mouse",
                    description: "Disables mouse interaction with the backgrounds",
                    settingKey: "disableMouse"
                }
            ])
        }
    }
}
