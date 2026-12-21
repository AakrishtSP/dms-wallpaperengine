import QtQuick
import Quickshell.Io
import qs.Common
import qs.Widgets
import qs.DCommon.Widgets
import qs.Modules.Plugins
import qs.Modules.DDash
import "../ui"
import "../js/Utils.js" as Utils

// Dash tab: pick a scene for the screen the dash is open on. Playlists, span
// groups and per-scene settings stay in the full picker and the settings page.
DashTabComponent {
    id: root

    property var targetScreen: null
    readonly property string screenName: targetScreen ? targetScreen.name : "*"
    // published by LinuxWallpaperEnginePlugin.qml; null while the daemon is not running
    readonly property var daemon: pluginService ? pluginService.getGlobalVar(pluginId, "daemon", null) : null
    readonly property string sceneSource: daemon ? (daemon.backgroundsDir || daemon.steamWorkshopPath) : ""
    readonly property string currentSceneId: daemon ? daemon.ownerCurrentScene(daemon.resolveOwner(screenName) || screenName, false) : ""

    implicitHeight: DashMetrics.tabMinHeight
    focusTarget: sceneGrid

    onSceneSourceChanged: scan()
    Component.onCompleted: scan()

    function scan() {
        if (!sceneSource || scanProcess.running)
            return;
        scanProcess.output = "";
        scanProcess.command = ["bash", "-c", Utils.sceneScanScript, "bash", sceneSource];
        scanProcess.running = true;
    }

    function apply(sceneId) {
        if (daemon && sceneId)
            daemon.setSceneForOwner(sceneId, screenName);
    }

    ListModel {
        id: scenes
    }

    Process {
        id: scanProcess

        property string output: ""

        stdout: SplitParser {
            onRead: data => scanProcess.output += data + "\n"
        }

        onExited: code => {
            scenes.clear();
            const lines = code === 0 ? output.trim().split("\n") : [];
            for (const line of lines) {
                const split = line.indexOf("|");
                if (split > 0)
                    scenes.append({
                        "sceneId": line.slice(0, split),
                        "name": line.slice(split + 1)
                    });
            }
            output = "";
        }
    }

    Column {
        anchors.fill: parent
        spacing: Theme.spacingM

        Item {
            id: header

            width: parent.width
            height: pickerButton.height

            StyledText {
                anchors.left: parent.left
                anchors.right: pickerButton.left
                anchors.rightMargin: Theme.spacingM
                anchors.verticalCenter: parent.verticalCenter
                text: root.daemon ? root.daemon.targetSummary(root.screenName) : "Linux Wallpaper Engine is not running"
                font.pixelSize: Theme.fontSizeMedium
                elide: Text.ElideRight
                maximumLineCount: 2
                wrapMode: Text.Wrap
            }

            DButton {
                id: pickerButton

                anchors.right: parent.right
                text: "Playlists & more"
                enabled: root.daemon !== null
                onClicked: root.daemon.openPicker(root.screenName)
            }
        }

        StyledText {
            visible: root.daemon !== null && scenes.count === 0 && !scanProcess.running
            text: "No scenes found in " + (root.sceneSource || "the Steam workshop folder")
            opacity: 0.6
        }

        GridView {
            id: sceneGrid

            width: parent.width
            height: parent.height - header.height - parent.spacing
            clip: true
            model: scenes
            boundsBehavior: Flickable.StopAtBounds
            keyNavigationEnabled: true
            cellWidth: Math.floor(width / Math.max(3, Math.floor(width / 150)))
            cellHeight: cellWidth + 30

            delegate: Item {
                id: cell

                required property string sceneId
                required property string name
                readonly property bool current: sceneId === root.currentSceneId

                width: sceneGrid.cellWidth
                height: sceneGrid.cellHeight

                Rectangle {
                    anchors.fill: parent
                    anchors.margins: Theme.spacingXS
                    radius: Theme.cornerRadius
                    color: mouse.containsMouse ? Theme.surfaceContainerHighest : Theme.surfaceContainer
                    border.width: cell.current || cell.GridView.isCurrentItem && sceneGrid.activeFocus ? 2 : 0
                    border.color: Theme.primary

                    Column {
                        anchors.fill: parent
                        anchors.margins: Theme.spacingXS
                        spacing: Theme.spacingXS

                        ScenePreview {
                            width: parent.width
                            height: width
                            roundedMask: true
                            animate: root.live && mouse.containsMouse && !sceneGrid.moving
                            sceneId: cell.sceneId
                            steamWorkshopPath: root.daemon ? root.daemon.steamWorkshopPath : ""
                            backgroundsDir: root.daemon ? root.daemon.backgroundsDir : ""
                        }

                        StyledText {
                            width: parent.width
                            text: cell.name
                            font.pixelSize: Theme.fontSizeSmall
                            elide: Text.ElideRight
                        }
                    }

                    MouseArea {
                        id: mouse

                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.apply(cell.sceneId)
                    }
                }
            }

            Keys.onReturnPressed: root.apply(scenes.get(currentIndex)?.sceneId)
        }
    }
}
