// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
import QtQuick
import QtQuick.Controls
import FileManager

/*
 * "Change drive letter" — the one piece of Disk Management people actually
 * use. Letters D–Z already held by another volume (plugged in or not) are left
 * out, so a pick can never collide.
 */
Popup {
    id: dialog

    property var drives: null
    property int row: -1
    property string driveName: ""
    property string current: ""
    property string picked: ""
    property var letters: []

    function openFor(model, index, name, letter) {
        dialog.drives = model;
        dialog.row = index;
        dialog.driveName = name;
        dialog.current = letter;
        dialog.picked = letter;
        dialog.letters = model.availableLetters(index);
        dialog.open();
    }

    anchors.centerIn: Overlay.overlay
    width: 420
    padding: 24
    modal: true
    focus: true
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside

    background: Rectangle {
        color: Theme.surfaceContainerHigh
        radius: 20
        border.width: 1
        border.color: Theme.outlineVariant
    }
    Overlay.modal: Rectangle { color: Theme.alpha(Theme.scrim, 0.45) }

    Column {
        width: parent.width
        spacing: 16

        Row {
            spacing: 10
            Sym { text: "storage"; size: 24; color: Theme.primary }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: qsTr("Change drive letter")
                font.family: "Google Sans Flex"
                font.pixelSize: 18
                font.weight: Font.DemiBold
                color: Theme.onSurface
            }
        }

        Text {
            width: parent.width
            wrapMode: Text.WordWrap
            text: qsTr("%1 keeps the new letter every time it is connected.").arg(dialog.driveName)
            font.family: "Google Sans Flex"
            font.pixelSize: 13
            color: Theme.onSurfaceVariant
        }

        Flow {
            width: parent.width
            spacing: 6

            Repeater {
                model: dialog.letters
                delegate: Chip {
                    required property string modelData
                    label: modelData + ":"
                    active: dialog.picked === modelData
                    onClicked: dialog.picked = modelData
                }
            }
        }

        Row {
            anchors.right: parent.right
            spacing: 8

            ToolButton {
                label: qsTr("Cancel")
                implicitHeight: 38
                onClicked: dialog.close()
            }

            Rectangle {
                width: 110
                height: 38
                radius: 9
                opacity: dialog.picked !== dialog.current ? 1 : 0.4
                color: okMouse.pressed ? Theme.primaryContainer : Theme.primary

                Text {
                    anchors.centerIn: parent
                    text: qsTr("Change")
                    font.family: "Google Sans Flex"
                    font.pixelSize: 13
                    font.weight: Font.Medium
                    color: Theme.onPrimary
                }

                MouseArea {
                    id: okMouse
                    anchors.fill: parent
                    enabled: dialog.picked !== dialog.current
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (dialog.drives.setLetter(dialog.row, dialog.picked)) dialog.close();
                    }
                }
            }
        }
    }
}
