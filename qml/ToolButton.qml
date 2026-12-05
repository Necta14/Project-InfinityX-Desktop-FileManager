// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
import QtQuick
import QtQuick.Controls
import FileManager

/*
 * The command-bar button: a Material 3 state layer over a transparent ground,
 * so it picks up the wallpaper palette without ever painting its own color.
 */
Item {
    id: root

    property string symbol: ""
    property string label: ""
    property string tip: ""
    property bool active: false       // toggled-on look
    property bool danger: false       // destructive action
    property int symbolSize: 19
    property color accent: root.danger ? Theme.error : Theme.onSurfaceVariant

    signal clicked()

    // Screen readers (Orca) see a named button, not an anonymous rectangle.
    Accessible.role: Accessible.Button
    Accessible.name: root.tip !== "" ? root.tip : root.label
    Accessible.onPressAction: root.clicked()

    implicitWidth: content.implicitWidth + (root.label ? 22 : 16)
    implicitHeight: 34
    opacity: enabled ? 1 : 0.38

    // Reachable and usable from the keyboard, like a real button.
    activeFocusOnTab: true
    Keys.onReturnPressed: root.clicked()
    Keys.onEnterPressed: root.clicked()
    Keys.onSpacePressed: root.clicked()

    Rectangle {
        id: layer
        anchors.fill: parent
        radius: 8
        color: root.active ? Theme.secondaryContainer
                           : Theme.alpha(Theme.onSurface, mouse.pressed ? 0.12 : (mouse.containsMouse ? 0.07 : 0))
        border.width: root.activeFocus ? 2 : 0
        border.color: Theme.primary

        Behavior on color {
            ColorAnimation { duration: 110; easing.type: Easing.OutQuad }
        }
    }

    Row {
        id: content
        anchors.centerIn: parent
        spacing: 6

        Sym {
            anchors.verticalCenter: parent.verticalCenter
            visible: root.symbol !== ""
            text: root.symbol
            size: root.symbolSize
            color: root.active ? Theme.onSecondaryContainer : root.accent
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            visible: root.label !== ""
            text: root.label
            font.family: "Google Sans Flex"
            font.pixelSize: 13
            color: root.active ? Theme.onSecondaryContainer : root.accent
        }
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        enabled: root.enabled
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
    }

    ToolTip {
        visible: mouse.containsMouse && root.tip !== ""
        delay: 600
        text: root.tip

        contentItem: Text {
            text: root.tip
            font.family: "Google Sans Flex"
            font.pixelSize: 12
            color: Theme.inverseOnSurface
        }
        background: Rectangle {
            color: Theme.inverseSurface
            radius: 6
        }
    }
}
