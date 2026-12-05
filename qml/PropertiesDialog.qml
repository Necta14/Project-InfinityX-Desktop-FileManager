// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
import QtQuick
import QtQuick.Controls
import FileManager

// File and folder properties. A folder's size is measured in the background,
// because a deep tree can take seconds to walk. Several items at once show
// their combined size, the way Explorer's Properties does for a selection.
Popup {
    id: dialog

    property var info: null
    property string measuredSize: ""
    property var many: []          // set when several items are shown
    readonly property bool multi: dialog.many.length > 1
    property int mode: 0           // live permission bits for the grid

    function formatSize(bytes, items) {
        const units = ["B", "kB", "MB", "GB", "TB"];
        let value = bytes, u = 0;
        while (value >= 1024 && u < units.length - 1) { value /= 1024; ++u; }
        return qsTr("%1 %2 · %3 items").arg(value.toFixed(u === 0 ? 0 : 1)).arg(units[u]).arg(items);
    }

    function toggleBit(bit) {
        const next = dialog.mode ^ bit;
        if (FileOps.setMode(dialog.info.path, next)) dialog.mode = next;
    }

    anchors.centerIn: Overlay.overlay
    width: 420
    padding: 24
    modal: true
    focus: true
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside

    function openFor(target) {
        // Accepts one path or a list of paths.
        const list = typeof target === "string" ? [target] : Array.from(target);
        dialog.many = list;
        const path = list[0];
        dialog.info = FileOps.propertiesFor(path);
        dialog.mode = dialog.info && dialog.info.mode !== undefined ? dialog.info.mode : 0;
        dialog.measuredSize = "";
        if (dialog.multi) {
            dialog.measuredSize = qsTr("Calculating…");
            FileOps.measureSelection(list);
            dialog.open();
            return;
        }
        if (dialog.info && dialog.info.isDir) {
            dialog.measuredSize = qsTr("Calculating…");
            FileOps.measureFolder(path);
        }
        dialog.open();
    }

    background: Rectangle {
        color: Theme.surfaceContainerHigh
        radius: 20
        border.width: 1
        border.color: Theme.outlineVariant
    }
    Overlay.modal: Rectangle { color: Theme.alpha(Theme.scrim, 0.45) }

    Connections {
        target: FileOps
        function onFolderSizeReady(path, bytes, items) {
            if (dialog.multi || !dialog.info || dialog.info.path !== path) return;
            dialog.measuredSize = dialog.formatSize(bytes, items);
        }
        function onSelectionSizeReady(paths, bytes, items) {
            if (!dialog.multi || paths.length !== dialog.many.length || paths[0] !== dialog.many[0]) return;
            dialog.measuredSize = dialog.formatSize(bytes, items);
        }
    }

    Column {
        width: parent.width
        spacing: 16

        Row {
            width: parent.width
            spacing: 14

            Image {
                anchors.verticalCenter: parent.verticalCenter
                width: 52
                height: 52
                sourceSize: Qt.size(104, 104)
                source: dialog.multi ? "image://icon/edit-copy" : dialog.info ? "image://icon/" + dialog.info.iconName : ""
                smooth: true
            }

            Column {
                width: parent.width - 66
                anchors.verticalCenter: parent.verticalCenter
                spacing: 2

                Text {
                    width: parent.width
                    text: dialog.multi ? qsTr("%1 items").arg(dialog.many.length)
                                       : dialog.info ? dialog.info.name : ""
                    wrapMode: Text.Wrap
                    maximumLineCount: 2
                    elide: Text.ElideMiddle
                    font.family: "Google Sans Flex"
                    font.pixelSize: 17
                    font.weight: Font.DemiBold
                    color: Theme.onSurface
                }

                Text {
                    width: parent.width
                    text: dialog.multi ? qsTr("Multiple items") : dialog.info ? dialog.info.typeText : ""
                    elide: Text.ElideRight
                    font.family: "Google Sans Flex"
                    font.pixelSize: 12
                    color: Theme.onSurfaceVariant
                }
            }
        }

        Rectangle { width: parent.width; height: 1; color: Theme.outlineVariant; opacity: 0.5 }

        Column {
            width: parent.width
            spacing: 10

            Row {
                width: parent.width
                Label2 { text: qsTr("Size") }
                Value2 {
                    text: dialog.multi ? dialog.measuredSize
                        : dialog.info ? (dialog.info.isDir ? dialog.measuredSize : dialog.info.sizeText) : ""
                }
            }
            Row {
                width: parent.width
                Label2 { text: qsTr("Location") }
                Value2 { text: dialog.info ? dialog.info.location : ""; wrap: true }
            }
            Row {
                width: parent.width
                visible: !dialog.multi && dialog.info && dialog.info.isLink
                Label2 { text: qsTr("Links to") }
                Value2 { text: dialog.info ? dialog.info.linkTarget : ""; wrap: true }
            }
            Row {
                width: parent.width
                visible: !dialog.multi
                Label2 { text: qsTr("Type") }
                Value2 { text: dialog.info ? dialog.info.mimeType : "" }
            }
            Row {
                width: parent.width
                visible: !dialog.multi
                Label2 { text: qsTr("Created") }
                Value2 { text: dialog.info ? dialog.info.created : "" }
            }
            Row {
                width: parent.width
                visible: !dialog.multi
                Label2 { text: qsTr("Modified") }
                Value2 { text: dialog.info ? dialog.info.modified : "" }
            }
            Row {
                width: parent.width
                visible: !dialog.multi
                Label2 { text: qsTr("Owner") }
                Value2 {
                    text: dialog.info ? dialog.info.owner + " : " + dialog.info.group : ""
                }
            }
            Row {
                width: parent.width
                visible: !dialog.multi
                Label2 { text: qsTr("Permissions") }
                Value2 {
                    // rwxr-xr-x (755), recomputed as the grid below changes it.
                    text: {
                        const m = dialog.mode, b = "rwxrwxrwx";
                        let out = "";
                        for (let i = 0; i < 9; ++i) out += (m & (256 >> i)) ? b[i] : "-";
                        return out + "  (" + (m & 511).toString(8) + ")";
                    }
                    mono: true
                }
            }

            // Owner / group / others × read / write / execute. Only the owner
            // may change them; for anyone else the grid is read-only.
            Grid {
                visible: !dialog.multi && dialog.info !== null
                columns: 4
                columnSpacing: 6
                rowSpacing: 6
                leftPadding: 104

                Item { width: 64; height: 1 }
                Label2 { width: 70; text: qsTr("Read") }
                Label2 { width: 70; text: qsTr("Write") }
                Label2 { width: 70; text: dialog.info && dialog.info.isDir ? qsTr("Open") : qsTr("Run") }

                Repeater {
                    model: 12
                    delegate: Item {
                        id: cell
                        required property int index
                        readonly property int row: Math.floor(cell.index / 4)
                        readonly property int col: cell.index % 4
                        readonly property int shift: [6, 3, 0][cell.row]
                        readonly property int bit: cell.col === 0 ? 0 : (4 >> (cell.col - 1)) << cell.shift
                        width: cell.col === 0 ? 64 : 70
                        height: 28

                        Text {
                            visible: cell.col === 0
                            anchors.verticalCenter: parent.verticalCenter
                            text: [qsTr("Owner"), qsTr("Group"), qsTr("Others")][cell.row]
                            font.family: "Google Sans Flex"
                            font.pixelSize: 12
                            color: Theme.onSurface
                        }

                        Chip {
                            visible: cell.col > 0
                            anchors.verticalCenter: parent.verticalCenter
                            implicitHeight: 26
                            enabled: dialog.info !== null && dialog.info.canChmod
                            opacity: enabled ? 1 : 0.5
                            active: (dialog.mode & cell.bit) !== 0
                            symbol: active ? "check" : ""
                            label: active ? qsTr("Yes") : qsTr("No")
                            onClicked: dialog.toggleBit(cell.bit)
                        }
                    }
                }
            }
        }

        Rectangle { width: parent.width; height: 1; color: Theme.outlineVariant; opacity: 0.5 }

        Row {
            anchors.right: parent.right
            spacing: 8

            ToolButton {
                symbol: "link"
                label: qsTr("Copy path")
                implicitHeight: 38
                onClicked: FileOps.copyTextToClipboard(dialog.info.path)
            }

            Rectangle {
                width: 92
                height: 38
                radius: 9
                color: closeMouse.pressed ? Theme.primaryContainer : Theme.primary

                Text {
                    anchors.centerIn: parent
                    text: qsTr("Close")
                    font.family: "Google Sans Flex"
                    font.pixelSize: 13
                    font.weight: Font.Medium
                    color: Theme.onPrimary
                }

                MouseArea {
                    id: closeMouse
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: dialog.close()
                }
            }
        }
    }

    component Label2: Text {
        width: 104
        font.family: "Google Sans Flex"
        font.pixelSize: 12
        font.weight: Font.DemiBold
        color: Theme.onSurfaceVariant
        opacity: 0.8
    }

    component Value2: Text {
        property bool wrap: false
        property bool mono: false
        width: dialog.width - 152
        wrapMode: wrap ? Text.WrapAnywhere : Text.NoWrap
        elide: wrap ? Text.ElideNone : Text.ElideRight
        font.family: mono ? "JetBrains Mono NF" : "Google Sans Flex"
        font.pixelSize: 12
        color: Theme.onSurface
    }
}
