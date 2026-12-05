// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
import QtQuick
import QtQuick.Controls
import FileManager

/*
 * F2 with several items selected. Explorer renames them all to
 * "Name (1)", "Name (2)"…; this does the same, with the number's place
 * ("#"), the starting number and the extensions under the user's control,
 * and a live preview so nothing surprising lands on disk.
 */
Popup {
    id: dialog

    property var paths: []
    readonly property int start: parseInt(startInput.text) || 0
    readonly property var preview: FileOps.batchNames(dialog.paths, nameField.text, dialog.start, keepExt.checked)

    function openFor(selection) {
        dialog.paths = selection;
        const first = String(selection[0]).split("/").pop();
        const dot = first.lastIndexOf(".");
        nameField.text = (dot > 0 ? first.substring(0, dot) : first) + " (#)";
        startInput.text = "1";
        keepExt.checked = true;
        dialog.open();
        nameField.forceActiveFocus();
        nameField.select(0, Math.max(0, nameField.text.length - 4));
    }

    function apply() {
        if (nameField.text.trim() === "") return;
        FileOps.batchRename(dialog.paths, nameField.text, dialog.start, keepExt.checked);
        dialog.close();
    }

    anchors.centerIn: Overlay.overlay
    width: 460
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
        spacing: 14

        Row {
            spacing: 10
            Sym { text: "drive_file_rename_outline"; size: 24; color: Theme.primary }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: qsTr("Rename %1 items").arg(dialog.paths.length)
                font.family: "Google Sans Flex"
                font.pixelSize: 18
                font.weight: Font.DemiBold
                color: Theme.onSurface
            }
        }

        Text {
            width: parent.width
            wrapMode: Text.WordWrap
            text: qsTr("“#” is replaced by the number.")
            font.family: "Google Sans Flex"
            font.pixelSize: 12
            color: Theme.onSurfaceVariant
        }

        Rectangle {
            width: parent.width
            height: 38
            radius: 9
            color: Theme.surfaceContainerHighest
            border.width: nameField.activeFocus ? 2 : 1
            border.color: nameField.activeFocus ? Theme.primary : Theme.outlineVariant

            TextInput {
                id: nameField
                anchors.fill: parent
                anchors.leftMargin: 11
                anchors.rightMargin: 11
                verticalAlignment: TextInput.AlignVCenter
                font.family: "Google Sans Flex"
                font.pixelSize: 13
                color: Theme.onSurface
                selectionColor: Theme.primary
                selectedTextColor: Theme.onPrimary
                clip: true
                onAccepted: dialog.apply()
            }
        }

        Row {
            spacing: 10

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: qsTr("Start at")
                font.family: "Google Sans Flex"
                font.pixelSize: 13
                color: Theme.onSurface
            }

            // Drawn from the palette like every other control here; the
            // stock SpinBox/CheckBox ignore the Material You colors.
            Rectangle {
                width: 70
                height: 32
                radius: 8
                color: Theme.surfaceContainerHighest
                border.width: startInput.activeFocus ? 2 : 1
                border.color: startInput.activeFocus ? Theme.primary : Theme.outlineVariant

                TextInput {
                    id: startInput
                    anchors.fill: parent
                    anchors.leftMargin: 9
                    anchors.rightMargin: 9
                    verticalAlignment: TextInput.AlignVCenter
                    text: "1"
                    validator: IntValidator { bottom: 0; top: 99999 }
                    font.family: "Google Sans Flex"
                    font.pixelSize: 13
                    color: Theme.onSurface
                    selectByMouse: true
                }
            }

            Item { width: 12; height: 1 }

            Chip {
                id: keepExt
                property bool checked: true
                anchors.verticalCenter: parent.verticalCenter
                symbol: checked ? "check" : ""
                label: qsTr("Keep extensions")
                active: checked
                onClicked: checked = !checked
            }
        }

        // First few results, the way they will appear.
        Column {
            width: parent.width
            spacing: 3

            Repeater {
                model: Math.min(4, dialog.preview.length)
                delegate: Text {
                    required property int index
                    width: parent.width
                    elide: Text.ElideMiddle
                    text: String(dialog.paths[index]).split("/").pop() + "  →  " + dialog.preview[index]
                    font.family: "Google Sans Flex"
                    font.pixelSize: 12
                    color: Theme.onSurfaceVariant
                }
            }

            Text {
                visible: dialog.preview.length > 4
                text: qsTr("…and %1 more").arg(dialog.preview.length - 4)
                font.family: "Google Sans Flex"
                font.pixelSize: 12
                color: Theme.onSurfaceVariant
                opacity: 0.7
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
                opacity: nameField.text.trim() !== "" ? 1 : 0.4
                color: renameMouse.pressed ? Theme.primaryContainer : Theme.primary

                Text {
                    anchors.centerIn: parent
                    text: qsTr("Rename")
                    font.family: "Google Sans Flex"
                    font.pixelSize: 13
                    font.weight: Font.Medium
                    color: Theme.onPrimary
                }

                MouseArea {
                    id: renameMouse
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: dialog.apply()
                }
            }
        }
    }
}
