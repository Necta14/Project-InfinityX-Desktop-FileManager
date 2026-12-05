// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
import QtQuick
import FileManager

// Material 3 assist chip, used for the sort and view pickers.
Item {
    id: root

    property string symbol: ""
    property string label: ""
    property bool active: false
    property bool showChevron: false

    signal clicked()

    Accessible.role: Accessible.Button
    Accessible.name: root.label
    Accessible.checkable: true
    Accessible.checked: root.active
    Accessible.onPressAction: root.clicked()

    implicitWidth: row.implicitWidth + 24
    implicitHeight: 32

    activeFocusOnTab: true
    Keys.onReturnPressed: root.clicked()
    Keys.onEnterPressed: root.clicked()
    Keys.onSpacePressed: root.clicked()

    Rectangle {
        anchors.fill: parent
        radius: height / 2
        color: root.active ? Theme.secondaryContainer
                           : Theme.alpha(Theme.onSurface, mouse.pressed ? 0.11 : (mouse.containsMouse ? 0.06 : 0))
        border.width: root.activeFocus ? 2 : (root.active ? 0 : 1)
        border.color: root.activeFocus ? Theme.primary : Theme.outlineVariant

        Behavior on color {
            ColorAnimation { duration: 110 }
        }
    }

    Row {
        id: row
        anchors.centerIn: parent
        spacing: 5

        Sym {
            anchors.verticalCenter: parent.verticalCenter
            visible: root.symbol !== ""
            text: root.symbol
            size: 17
            color: root.active ? Theme.onSecondaryContainer : Theme.onSurfaceVariant
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: root.label
            font.family: "Google Sans Flex"
            font.pixelSize: 13
            color: root.active ? Theme.onSecondaryContainer : Theme.onSurfaceVariant
        }

        Sym {
            anchors.verticalCenter: parent.verticalCenter
            visible: root.showChevron
            text: "expand_more"
            size: 16
            color: root.active ? Theme.onSecondaryContainer : Theme.onSurfaceVariant
        }
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
    }
}
