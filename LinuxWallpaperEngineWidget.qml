import QtQuick
import Quickshell
import Quickshell.Io
import qs.Common
import qs.Services
import qs.Widgets
import qs.DCommon.Widgets
import qs.Modules.Plugins

PluginComponent {
    id: root

    property string currentSceneId: ""
    property string sceneTitle: ""
    readonly property string shortTitle: {
        const label = root.sceneTitle !== "" ? root.sceneTitle : (root.currentSceneId !== "" ? root.currentSceneId : "No wallpaper")
        return label.length > 26 ? label.substring(0, 25) + "…" : label
    }

    function currentDaemon() {
        return pluginService ? pluginService.getGlobalVar(pluginId, "daemon", null) : null
    }

    function refreshState() {
        const d = currentDaemon()
        if (!d) {
            currentSceneId = ""
            sceneTitle = ""
            return
        }
        const screen = root.parentScreen && root.parentScreen.name ? root.parentScreen.name : "*"
        const owner = d.resolveOwner(screen) || screen
        const sid = d.ownerCurrentScene(owner, false) || ""
        if (sid !== currentSceneId) {
            currentSceneId = sid
            sceneTitle = ""
            loadSceneTitle(sid, d)
        }
    }

    function loadSceneTitle(sid, d) {
        if (!sid) return
        let folder = sid
        if (sid.indexOf("/") === -1) {
            const base = d && (d.backgroundsDir || d.steamWorkshopPath) ? (d.backgroundsDir || d.steamWorkshopPath) : ""
            if (base !== "") folder = base + "/" + sid.replace(/^\/+/, "")
        }
        titleLoader.targetSceneId = sid
        titleLoader.command = ["sh", "-c", "jq -r '.title // empty' \"$1/project.json\" 2>/dev/null || true", "sh", folder]
        titleLoader.running = true
    }

    function runAction(action) {
        Quickshell.execDetached(["dms", "ipc", "call", "linuxWallpaperEngine", action])
        refreshTimer.restart()
    }

    Connections {
        target: pluginService
        enabled: pluginService !== null
        function onPluginDataChanged(changedPluginId) {
            if (changedPluginId === pluginId) root.refreshState()
        }
        function onGlobalVarChanged(changedPluginId, varName) {
            if (changedPluginId === pluginId && varName === "daemon") root.refreshState()
        }
    }

    Timer {
        id: refreshTimer
        interval: 1500
        repeat: true
        running: true
        onTriggered: root.refreshState()
    }

    onParentScreenChanged: refreshState()
    Component.onCompleted: refreshState()

    Process {
        id: titleLoader
        property string targetSceneId: ""
        property string output: ""
        stdout: SplitParser {
            onRead: data => titleLoader.output += data
        }
        onExited: (code) => {
            if (code === 0 && titleLoader.targetSceneId === root.currentSceneId) {
                root.sceneTitle = titleLoader.output.trim()
            }
            titleLoader.output = ""
        }
    }

    horizontalBarPill: Component {
        Row {
            spacing: Theme.spacingXS

            DIcon {
                name: "animated_images"
                size: root.iconSize || Theme.iconSize
                color: Theme.widgetIconColor || Theme.surfaceText
                anchors.verticalCenter: parent.verticalCenter
            }

            StyledText {
                text: root.shortTitle
                font.pixelSize: Theme.barTextSize(root.barThickness, root.barConfig?.fontScale, root.barConfig?.maximizeWidgetText)
                color: Theme.widgetTextColor || Theme.surfaceText
                elide: Text.ElideRight
                width: Math.min(implicitWidth, 180)
                anchors.verticalCenter: parent.verticalCenter
            }
        }
    }

    verticalBarPill: Component {
        Column {
            spacing: Theme.spacingXS

            DIcon {
                name: "animated_images"
                size: root.iconSize || Theme.iconSize
                color: Theme.widgetIconColor || Theme.surfaceText
                anchors.horizontalCenter: parent.horizontalCenter
            }

            StyledText {
                text: root.currentSceneId !== "" ? root.currentSceneId.substring(0, 4) : "--"
                font.pixelSize: Theme.fontSizeSmall * 0.75
                color: Theme.widgetTextColor || Theme.surfaceText
                anchors.horizontalCenter: parent.horizontalCenter
            }
        }
    }

    popoutWidth: 360
    popoutHeight: 310

    popoutContent: Component {
        PopoutComponent {
            id: popout
            headerText: "Wallpaper Engine"
            detailsText: root.sceneTitle !== "" ? root.sceneTitle : (root.currentSceneId !== "" ? root.currentSceneId : "No wallpaper configured")
            showCloseButton: true

            Column {
                width: parent.width
                spacing: Theme.spacingM

                Row {
                    width: parent.width
                    spacing: Theme.spacingS

                    DButton {
                        width: (parent.width - Theme.spacingS * 2) / 3
                        text: "Previous"
                        onClicked: root.runAction("prev")
                    }

                    DButton {
                        width: (parent.width - Theme.spacingS * 2) / 3
                        text: "Next"
                        onClicked: root.runAction("next")
                    }

                    DButton {
                        width: (parent.width - Theme.spacingS * 2) / 3
                        text: "Random"
                        onClicked: root.runAction("random")
                    }
                }

                Row {
                    width: parent.width
                    spacing: Theme.spacingS

                    DButton {
                        width: (parent.width - Theme.spacingS) / 2
                        text: "Browse Wallpapers"
                        onClicked: {
                            if (popout.closePopout) popout.closePopout()
                            root.runAction("picker")
                        }
                    }

                    DButton {
                        width: (parent.width - Theme.spacingS) / 2
                        text: "Open Settings"
                        onClicked: {
                            if (popout.closePopout) popout.closePopout()
                            PopoutService.openSettingsWithTab("plugins")
                        }
                    }
                }

                StyledText {
                    width: parent.width
                    text: "Previous / Next / Random advance the active playlist; Browse Wallpapers opens the scene picker."
                    font.pixelSize: Theme.fontSizeSmall
                    opacity: 0.6
                    wrapMode: Text.Wrap
                }
            }
        }
    }
}
