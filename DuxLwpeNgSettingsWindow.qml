import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Hyprland
import qs.Common
import qs.Services
import qs.Widgets
import qs.DCommon.Widgets

// Standalone plugin settings window. It hosts the same DuxLwpeNgSettings
// page that DMS Settings > Plugins loads, so both read and write the same pluginData.
DFloatingWindow {
    id: win

    readonly property string loadToken: String(Date.now())
    readonly property bool pinSupported: typeof CompositorService !== "undefined" && CompositorService.isHyprland
        && typeof Hyprland !== "undefined"

    property bool pinned: false

    title: "dux-lwpe-ng Settings"
    implicitWidth: 860
    implicitHeight: 860
    minimumSize: Qt.size(560, 480)
    surfaceColor: Theme.surfaceContainer
    visible: false

    function pinDispatch(action) {
        return 'hl.dsp.window.pin({ action = "' + action + '", window = "title:^dux-lwpe-ng Settings$" })'
    }

    function applyPin(pinned) {
        if (!pinSupported) return false
        try {
            Hyprland.dispatch(pinDispatch(pinned ? "on" : "off"))
        } catch (e) {
            console.warn("dux-lwpe-ng: pin window failed:", e)
            return false
        }
        return true
    }

    function togglePin() {
        const next = !win.pinned
        win.pinned = next
        if (typeof PluginService !== "undefined" && PluginService.savePluginData)
            PluginService.savePluginData("dux-lwpe-ng", "settingsWindowPinned", next)
        pinApplyTimer.stop()
        applyPin(next)
    }

    Timer {
        id: pinApplyTimer
        interval: 120
        repeat: false
        onTriggered: if (win.pinned) win.applyPin(true)
    }

    Component.onCompleted: {
        if (pinSupported && typeof PluginService !== "undefined" && PluginService.loadPluginData)
            win.pinned = PluginService.loadPluginData("dux-lwpe-ng", "settingsWindowPinned", false) === true
    }

    function activate() {
        visible = true;
        if (typeof win.requestActivate === "function") {
            win.requestActivate();
        }
        if (win.pinned)
            pinApplyTimer.restart();
    }

    function toggle() {
        if (visible) {
            visible = false;
            return;
        }
        activate();
    }

    Shortcut {
        sequence: "Escape"
        enabled: win.visible
        onActivated: win.visible = false
    }

    Rectangle {
        id: header
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: 68
        color: Theme.surfaceContainer
        z: 2

        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton
            onPressed: if (typeof win.startSystemMove === "function") win.startSystemMove()
            onDoubleClicked: if (win.maximized !== undefined) win.maximized = !win.maximized
        }

        Row {
            anchors.left: parent.left
            anchors.leftMargin: Theme.spacingL
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.spacingM

            DIcon {
                name: "animated_images"
                size: Theme.iconSize
                color: Theme.primary
                anchors.verticalCenter: parent.verticalCenter
            }

            Column {
                anchors.verticalCenter: parent.verticalCenter
                spacing: 2

                StyledText {
                    text: "dux-lwpe-ng"
                    font.pixelSize: Theme.fontSizeLarge
                    font.weight: Font.Bold
                }

                StyledText {
                    text: "Wallpapers, Default Flags and per-wallpaper overrides"
                    font.pixelSize: Theme.fontSizeSmall
                    opacity: 0.65
                }
            }
        }

        DButton {
            id: closeButton
            anchors.right: parent.right
            anchors.rightMargin: Theme.spacingL
            anchors.verticalCenter: parent.verticalCenter
            text: "Close"
            onClicked: win.visible = false
        }

        DButton {
            anchors.right: closeButton.left
            anchors.rightMargin: Theme.spacingM
            anchors.verticalCenter: parent.verticalCenter
            visible: win.pinSupported
            text: win.pinned ? "Unpin" : "Pin"
            onClicked: win.togglePin()
        }

        Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: 1
            color: Theme.outlineStrong
        }
    }

    Flickable {
        id: settingsFlick
        anchors.top: header.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: Theme.spacingL
        anchors.topMargin: Theme.spacingM
        contentWidth: width
        contentHeight: settingsLoader.item ? settingsLoader.item.implicitHeight : 0
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        ScrollBar.vertical: ScrollBar {
            id: settingsScroll
            policy: ScrollBar.AsNeeded
            visible: settingsFlick.contentHeight > settingsFlick.height
            width: 10
            padding: 2
            contentItem: Rectangle {
                implicitWidth: 6
                radius: width / 2
                color: Theme.withAlpha(Theme.surfaceText, settingsScroll.pressed ? 0.5 : (settingsScroll.hovered ? 0.34 : 0.2))
            }
        }

        Loader {
            id: settingsLoader
            width: settingsFlick.width - (settingsFlick.contentHeight > settingsFlick.height ? settingsScroll.width : 0)
            source: Qt.resolvedUrl("DuxLwpeNgSettings.qml") + "?v=" + win.loadToken

            onLoaded: {
                if (!item) return;
                item.pluginService = PluginService;
                item.showHeader = false;
            }
        }
    }

    // Declared after the content so resize edges stay above it.
    FloatingWindowControls {
        targetWindow: win
    }
}
