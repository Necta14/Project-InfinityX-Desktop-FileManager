// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
import QtQuick
import QtQuick.Controls
import FileManager

// The 7-Zip style compression dialog: format, level, encryption and splitting,
// then a live progress view while the job runs.
Popup {
    id: dialog

    property var paths: []
    property string destinationFolder: ""

    anchors.centerIn: Overlay.overlay
    width: 460
    padding: 24
    modal: true
    focus: true
    closePolicy: Archiver.busy ? Popup.NoAutoClose
                               : (Popup.CloseOnEscape | Popup.CloseOnPressOutside)

    function openFor(selection, folder) {
        dialog.paths = selection;
        dialog.destinationFolder = folder;
        nameField.text = Archiver.suggestedName(selection);
        passwordField.text = "";
        confirmField.text = "";
        encryptNames.checked = false;
        splitField.text = "";
        dialog.open();
    }

    readonly property int format: formatRow.selected
    readonly property string extension: Archiver.extensionFor(dialog.format)
    readonly property bool supportsEncryption: dialog.format === Archiver.SevenZip
                                               || dialog.format === Archiver.Zip
    readonly property bool passwordsMatch: passwordField.text === confirmField.text
    readonly property bool canStart: nameField.text.trim() !== "" && dialog.passwordsMatch
                                     && !Archiver.busy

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
            Sym { text: "folder_zip"; size: 24; color: Theme.primary }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: Archiver.busy ? qsTr("Compressing…")
                                    : qsTr("Compress %1 item(s)").arg(dialog.paths.length)
                font.family: "Google Sans Flex"
                font.pixelSize: 18
                font.weight: Font.DemiBold
                color: Theme.onSurface
            }
        }

        // --- progress ------------------------------------------------------
        Column {
            width: parent.width
            visible: Archiver.busy
            spacing: 8

            Rectangle {
                width: parent.width
                height: 6
                radius: 3
                color: Theme.alpha(Theme.onSurface, 0.12)

                Rectangle {
                    width: Archiver.progress >= 0 ? parent.width * Archiver.progress / 100 : 0
                    height: parent.height
                    radius: 3
                    color: Theme.primary
                    Behavior on width { NumberAnimation { duration: 180 } }
                }
            }

            Text {
                width: parent.width
                text: Archiver.currentFile || qsTr("Working…")
                elide: Text.ElideMiddle
                font.family: "Google Sans Flex"
                font.pixelSize: 12
                color: Theme.onSurfaceVariant
            }
        }

        // --- options -------------------------------------------------------
        Column {
            width: parent.width
            visible: !Archiver.busy
            spacing: 14

            Field {
                label: qsTr("Archive name")
                Row {
                    width: parent.width
                    spacing: 0

                    Rectangle {
                        width: parent.width - extLabel.width
                        height: 42
                        radius: 9
                        color: Theme.surfaceContainerLowest
                        border.width: nameField.activeFocus ? 2 : 1
                        border.color: nameField.activeFocus ? Theme.primary : Theme.outlineVariant

                        TextInput {
                            id: nameField
                            anchors.fill: parent
                            anchors.leftMargin: 12
                            anchors.rightMargin: 8
                            verticalAlignment: TextInput.AlignVCenter
                            font.family: "Google Sans Flex"
                            font.pixelSize: 14
                            color: Theme.onSurface
                            selectionColor: Theme.primary
                            selectedTextColor: Theme.onPrimary
                            clip: true
                        }
                    }

                    Text {
                        id: extLabel
                        height: 42
                        leftPadding: 8
                        verticalAlignment: Text.AlignVCenter
                        text: dialog.extension
                        font.family: "Google Sans Flex"
                        font.pixelSize: 14
                        color: Theme.onSurfaceVariant
                    }
                }
            }

            Field {
                label: qsTr("Format")
                Row {
                    id: formatRow
                    property int selected: Archiver.SevenZip
                    spacing: 6

                    Repeater {
                        model: [
                            { label: "7z", value: Archiver.SevenZip },
                            { label: "zip", value: Archiver.Zip },
                            { label: "tar.gz", value: Archiver.TarGz },
                            { label: "tar.xz", value: Archiver.TarXz },
                            { label: "tar.zst", value: Archiver.TarZst }
                        ]

                        delegate: Chip {
                            required property var modelData
                            label: modelData.label
                            active: formatRow.selected === modelData.value
                            onClicked: formatRow.selected = modelData.value
                        }
                    }
                }
            }

            Field {
                label: qsTr("Compression: %1").arg(
                    levelSlider.value === 0 ? qsTr("store (no compression)")
                  : levelSlider.value <= 3 ? qsTr("fast")
                  : levelSlider.value <= 6 ? qsTr("normal")
                  : levelSlider.value <= 8 ? qsTr("maximum")
                  : qsTr("ultra"))

                Slider {
                    id: levelSlider
                    width: parent.width
                    from: 0
                    to: 9
                    stepSize: 1
                    snapMode: Slider.SnapAlways
                    value: 5

                    background: Rectangle {
                        x: levelSlider.leftPadding
                        y: levelSlider.topPadding + levelSlider.availableHeight / 2 - height / 2
                        width: levelSlider.availableWidth
                        height: 5
                        radius: 3
                        color: Theme.alpha(Theme.onSurface, 0.14)

                        Rectangle {
                            width: levelSlider.visualPosition * parent.width
                            height: parent.height
                            radius: 3
                            color: Theme.primary
                        }
                    }

                    handle: Rectangle {
                        x: levelSlider.leftPadding + levelSlider.visualPosition
                           * (levelSlider.availableWidth - width)
                        y: levelSlider.topPadding + levelSlider.availableHeight / 2 - height / 2
                        width: 18
                        height: 18
                        radius: 9
                        color: Theme.primary
                        border.width: 3
                        border.color: Theme.surfaceContainerHigh
                    }
                }
            }

            Field {
                label: qsTr("Password (optional)")
                visible: dialog.supportsEncryption

                Column {
                    width: parent.width
                    spacing: 8

                    Rectangle {
                        width: parent.width
                        height: 42
                        radius: 9
                        color: Theme.surfaceContainerLowest
                        border.width: passwordField.activeFocus ? 2 : 1
                        border.color: passwordField.activeFocus ? Theme.primary : Theme.outlineVariant

                        TextInput {
                            id: passwordField
                            anchors.fill: parent
                            anchors.leftMargin: 12
                            anchors.rightMargin: 40
                            verticalAlignment: TextInput.AlignVCenter
                            echoMode: revealButton.revealed ? TextInput.Normal : TextInput.Password
                            font.family: "Google Sans Flex"
                            font.pixelSize: 14
                            color: Theme.onSurface
                            clip: true
                        }

                        ToolButton {
                            id: revealButton
                            property bool revealed: false
                            anchors.right: parent.right
                            anchors.rightMargin: 4
                            anchors.verticalCenter: parent.verticalCenter
                            symbol: revealed ? "visibility_off" : "visibility"
                            symbolSize: 17
                            implicitWidth: 32
                            onClicked: revealed = !revealed
                        }
                    }

                    Rectangle {
                        width: parent.width
                        height: 42
                        radius: 9
                        visible: passwordField.text !== ""
                        color: Theme.surfaceContainerLowest
                        border.width: 1
                        border.color: dialog.passwordsMatch ? Theme.outlineVariant : Theme.error

                        TextInput {
                            id: confirmField
                            anchors.fill: parent
                            anchors.leftMargin: 12
                            anchors.rightMargin: 12
                            verticalAlignment: TextInput.AlignVCenter
                            echoMode: revealButton.revealed ? TextInput.Normal : TextInput.Password
                            font.family: "Google Sans Flex"
                            font.pixelSize: 14
                            color: Theme.onSurface
                            clip: true
                        }

                        Text {
                            anchors.left: parent.left
                            anchors.leftMargin: 12
                            anchors.verticalCenter: parent.verticalCenter
                            visible: confirmField.text === ""
                            text: qsTr("Repeat password")
                            font.family: "Google Sans Flex"
                            font.pixelSize: 14
                            color: Theme.alpha(Theme.onSurfaceVariant, 0.6)
                        }
                    }

                    Text {
                        visible: passwordField.text !== "" && !dialog.passwordsMatch
                        text: qsTr("The passwords do not match")
                        font.family: "Google Sans Flex"
                        font.pixelSize: 11
                        color: Theme.error
                    }

                    CheckRow {
                        id: encryptNames
                        width: parent.width
                        visible: dialog.format === Archiver.SevenZip && passwordField.text !== ""
                        text: qsTr("Also hide the file names")
                    }
                }
            }

            Field {
                label: qsTr("Split into volumes (optional)")
                visible: dialog.format === Archiver.SevenZip || dialog.format === Archiver.Zip

                Rectangle {
                    width: parent.width
                    height: 42
                    radius: 9
                    color: Theme.surfaceContainerLowest
                    border.width: 1
                    border.color: Theme.outlineVariant

                    TextInput {
                        id: splitField
                        anchors.fill: parent
                        anchors.leftMargin: 12
                        anchors.rightMargin: 12
                        verticalAlignment: TextInput.AlignVCenter
                        font.family: "Google Sans Flex"
                        font.pixelSize: 14
                        color: Theme.onSurface
                        clip: true
                    }

                    Text {
                        anchors.left: parent.left
                        anchors.leftMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        visible: splitField.text === ""
                        text: qsTr("e.g. 700m, 4g — empty for one file")
                        font.family: "Google Sans Flex"
                        font.pixelSize: 13
                        color: Theme.alpha(Theme.onSurfaceVariant, 0.6)
                    }
                }
            }
        }

        // --- actions -------------------------------------------------------
        Row {
            anchors.right: parent.right
            spacing: 8

            ToolButton {
                label: Archiver.busy ? qsTr("Cancel job") : qsTr("Cancel")
                implicitHeight: 40
                onClicked: {
                    if (Archiver.busy) Archiver.cancel();
                    dialog.close();
                }
            }

            Rectangle {
                width: 120
                height: 40
                radius: 10
                visible: !Archiver.busy
                opacity: dialog.canStart ? 1 : 0.45
                color: startMouse.pressed ? Theme.primaryContainer : Theme.primary

                Text {
                    anchors.centerIn: parent
                    text: qsTr("Compress")
                    font.family: "Google Sans Flex"
                    font.pixelSize: 13
                    font.weight: Font.Medium
                    color: Theme.onPrimary
                }

                MouseArea {
                    id: startMouse
                    anchors.fill: parent
                    enabled: dialog.canStart
                    cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: {
                        const target = dialog.destinationFolder + "/"
                                     + nameField.text.trim() + dialog.extension;
                        Archiver.compress(dialog.paths, target, dialog.format,
                                          levelSlider.value, passwordField.text,
                                          encryptNames.checked, splitField.text.trim());
                    }
                }
            }
        }
    }

    Connections {
        target: Archiver
        function onFinished(resultPath, wasExtraction) {
            if (!wasExtraction) dialog.close();
        }
    }

    // --- small building blocks ---------------------------------------------

    component Field: Column {
        property string label: ""
        width: parent ? parent.width : 0
        spacing: 6

        Text {
            text: parent.label
            font.family: "Google Sans Flex"
            font.pixelSize: 11
            font.weight: Font.DemiBold
            color: Theme.onSurfaceVariant
        }
    }

    component CheckRow: Item {
        id: check
        property string text: ""
        property bool checked: false
        height: 26

        Rectangle {
            id: box
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            width: 18
            height: 18
            radius: 5
            color: check.checked ? Theme.primary : "transparent"
            border.width: check.checked ? 0 : 2
            border.color: Theme.outline

            Sym {
                anchors.centerIn: parent
                visible: check.checked
                text: "check"
                size: 13
                color: Theme.onPrimary
            }
        }

        Text {
            anchors.left: box.right
            anchors.leftMargin: 9
            anchors.verticalCenter: parent.verticalCenter
            text: check.text
            font.family: "Google Sans Flex"
            font.pixelSize: 13
            color: Theme.onSurface
        }

        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: check.checked = !check.checked
        }
    }
}
