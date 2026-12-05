// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
import QtQuick
import QtQuick.Controls
import FileManager

/*
 * Windows 11 Explorer's tab row: one rounded tab per location, the current
 * one lifted onto the window surface, "+" for a new tab. Middle-click closes,
 * like every browser and Dolphin.
 */
Rectangle {
    id: strip

    property int count: 0
    property int current: 0
    // Callbacks rather than a model: titles live on the panes, which change
    // folder all the time and are owned by the window.
    property var titleAt: index => ""
    property var iconAt: index => "folder"

    signal selected(int index)
    signal closeRequested(int index)
    signal newRequested()

    implicitHeight: 38
    color: Theme.surfaceContainer

    Row {
        id: row
        anchors.left: parent.left
        anchors.leftMargin: 8
        anchors.bottom: parent.bottom
        spacing: 2

        Repeater {
            model: strip.count

            delegate: Item {
                id: tab
                required property int index
                readonly property bool isCurrent: tab.index === strip.current
                // Shrink evenly once the row is full instead of overflowing.
                width: Math.max(110, Math.min(230, (strip.width - 60) / Math.max(1, strip.count)))
                height: 32

                Rectangle {
                    anchors.fill: parent
                    anchors.bottomMargin: -6 // squares off the bottom into the surface
                    radius: 9
                    color: tab.isCurrent ? Theme.surface
                         : Theme.alpha(Theme.onSurface, tabHover.hovered ? 0.10 : 0)
                    Behavior on color { ColorAnimation { duration: 110 } }
                }

                Sym {
                    id: tabIcon
                    anchors.left: parent.left
                    anchors.leftMargin: 11
                    anchors.verticalCenter: parent.verticalCenter
                    text: strip.iconAt(tab.index)
                    size: 16
                    color: tab.isCurrent ? Theme.primary : Theme.onSurfaceVariant
                }

                Text {
                    anchors.left: tabIcon.right
                    anchors.leftMargin: 8
                    anchors.right: closeButton.left
                    anchors.rightMargin: 4
                    anchors.verticalCenter: parent.verticalCenter
                    text: strip.titleAt(tab.index)
                    elide: Text.ElideRight
                    font.family: "Google Sans Flex"
                    font.pixelSize: 12
                    font.weight: tab.isCurrent ? Font.DemiBold : Font.Normal
                    color: tab.isCurrent ? Theme.onSurface : Theme.onSurfaceVariant
                }

                HoverHandler { id: tabHover }

                MouseArea {
                    anchors.fill: parent
                    acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                    onClicked: mouse => {
                        if (mouse.button === Qt.MiddleButton) strip.closeRequested(tab.index);
                        else strip.selected(tab.index);
                    }
                }

                ToolButton {
                    id: closeButton
                    z: 2
                    anchors.right: parent.right
                    anchors.rightMargin: 4
                    anchors.verticalCenter: parent.verticalCenter
                    visible: tab.isCurrent || tabHover.hovered
                    symbol: "close"
                    symbolSize: 14
                    implicitWidth: 24
                    implicitHeight: 24
                    tip: qsTr("Close tab  (Ctrl+W)")
                    onClicked: strip.closeRequested(tab.index)
                }
            }
        }

        ToolButton {
            anchors.verticalCenter: parent.verticalCenter
            symbol: "add"
            symbolSize: 17
            implicitWidth: 30
            implicitHeight: 30
            tip: qsTr("New tab  (Ctrl+T)")
            onClicked: strip.newRequested()
        }
    }
}
