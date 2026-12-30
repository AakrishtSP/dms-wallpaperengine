import QtQuick
import QtQuick.Controls
import qs.Common
import qs.Widgets
import qs.Modals.Common
import qs.DCommon.Widgets

DModal {
    id: root

    property string sceneId: ""
    property var pluginSettings: null
    property string cardRevision: String(Date.now())

    readonly property int overrideCount: {
        if (!pluginSettings) return 0
        pluginSettings.settingsVersion
        return pluginSettings.sceneOverrideCount(sceneId)
    }

    modalWidth: Math.min(screenWidth - 100, 760)
    modalHeight: Math.min(screenHeight - 100, 760)
    width: modalWidth
    height: modalHeight
    positioning: "center"
    allowStacking: true

    content: Item {
        anchors.fill: parent

        Rectangle {
            id: header
            width: parent.width
            height: 64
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
                        text: "Wallpaper Overrides"
                        font.pixelSize: Theme.fontSizeLarge
                        font.weight: Font.Bold
                    }

                    StyledText {
                        text: "Scene " + sceneId + (root.overrideCount > 0 ? (" · " + root.overrideCount + " active override" + (root.overrideCount === 1 ? "" : "s")) : " · inheriting defaults")
                        font.pixelSize: Theme.fontSizeSmall
                        opacity: 0.7
                        elide: Text.ElideRight
                        width: Math.min(implicitWidth, root.modalWidth - 180)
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
                id: contentFlickable
                anchors.fill: parent
                anchors.margins: Theme.spacingL
                contentHeight: settingsColumn.implicitHeight
                clip: true

                ScrollBar.vertical: ScrollBar {
                    policy: ScrollBar.AsNeeded
                }

                Column {
                    id: settingsColumn
                    width: contentFlickable.width - (contentFlickable.contentHeight > contentFlickable.height ? 16 : 0)
                    spacing: Theme.spacingM

                    StyledText {
                        text: "Changes here apply only to this wallpaper and override Default Flags. Values matching the inherited Default Flags are not stored as overrides."
                        font.pixelSize: Theme.fontSizeSmall
                        opacity: 0.65
                        width: parent.width
                        wrapMode: Text.Wrap
                    }

                    Loader {
                        id: renderSettingsCardLoader
                        width: parent.width
                        height: item ? item.implicitHeight : 0
                        source: Qt.resolvedUrl("RenderSettingsCard.qml") + "?v=" + root.cardRevision

                        onLoaded: {
                            if (!item) return
                            item.width = Qt.binding(function () { return renderSettingsCardLoader.width })
                            item.heading = "Flags for this wallpaper"
                            item.subheading = "Unchanged values inherit from Default Flags."
                            item.getOutputSetting = function (key, defaultValue) {
                                if (!root.pluginSettings) return defaultValue
                                return root.pluginSettings.getSceneOverrideValue(root.sceneId, key, defaultValue)
                            }
                            item.saveOutputSetting = function (key, value) {
                                if (root.pluginSettings) {
                                    root.pluginSettings.saveSceneOverride(root.sceneId, key, value)
                                }
                            }
                            item.settingsSceneId = Qt.binding(function () { return root.sceneId })
                        }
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
                    text: "Clear All Overrides"
                    enabled: root.overrideCount > 0
                    onClicked: {
                        if (root.pluginSettings) {
                            root.pluginSettings.clearSceneOverrides(root.sceneId)
                        }
                    }
                }

                DButton {
                    text: "Close"
                    onClicked: root.close()
                }
            }
        }
    }
}
