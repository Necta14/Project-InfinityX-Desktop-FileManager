// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
import QtQuick
import QtQuick.Controls
import FileManager

// The right-hand pane: a large preview and the facts about what is selected.
Rectangle {
    id: root

    property DirModel dirModel
    property var selectedPaths: []

    signal requestMedia(string path)

    readonly property int selectionCount: root.selectedPaths ? root.selectedPaths.length : 0
    readonly property var info: {
        if (!root.dirModel || root.selectionCount !== 1) {
            return null;
        }
        const i = root.dirModel.indexOfPath(root.selectedPaths[0]);
        return i >= 0 ? root.dirModel.itemAt(i) : null;
    }
    readonly property string previewKind: root.info ? FileOps.previewKind(root.info.path) : ""

    // Debounced: the preview is a synchronous disk read, and binding it
    // directly meant a 64 KB read per keypress while arrow-keying a folder.
    property string previewText: ""
    onInfoChanged: {
        root.previewText = "";
        if (root.previewKind === "text" && root.info) previewDebounce.restart();
    }
    Timer {
        id: previewDebounce
        interval: 180
        onTriggered: {
            if (root.previewKind === "text" && root.info)
                root.previewText = FileOps.textPreview(root.info.path, 65536);
        }
    }

    color: Theme.surfaceContainerLow

    // --- nothing selected ---
    Column {
        anchors.centerIn: parent
        width: parent.width - 40
        visible: root.selectionCount === 0
        spacing: 10

        Sym {
            anchors.horizontalCenter: parent.horizontalCenter
            text: "info"
            size: 34
            color: Theme.onSurfaceVariant
            opacity: 0.35
        }

        Text {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            text: qsTr("Select an item to see its details")
            font.family: "Google Sans Flex"
            font.pixelSize: 12
            color: Theme.onSurfaceVariant
            opacity: 0.7
        }
    }

    // --- several selected ---
    Column {
        anchors.centerIn: parent
        width: parent.width - 40
        visible: root.selectionCount > 1
        spacing: 8

        Sym {
            anchors.horizontalCenter: parent.horizontalCenter
            text: "checklist"
            size: 34
            color: Theme.primary
        }

        Text {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: qsTr("%1 items selected").arg(root.selectionCount)
            font.family: "Google Sans Flex"
            font.pixelSize: 15
            font.weight: Font.DemiBold
            color: Theme.onSurface
        }
    }

    // --- exactly one selected ---
    Flickable {
        anchors.fill: parent
        anchors.margins: 16
        visible: root.info !== null
        contentHeight: detailColumn.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        Column {
            id: detailColumn
            width: parent.width
            spacing: 12

            // Content-aware preview: KIO thumbnails for media/PDF/Office,
            // actual source text for code and documents that are text-based.
            Rectangle {
                width: parent.width
                height: width * 0.76
                radius: 14
                color: Theme.surfaceContainer
                clip: true
                border.width: 1
                border.color: Theme.outlineVariant

                Image {
                    id: preview
                    anchors.fill: parent
                    anchors.margins: 5
                    fillMode: Image.PreserveAspectFit
                    asynchronous: true
                    smooth: true
                    sourceSize: Qt.size(640, 640)
                    source: root.info && ["image", "video", "pdf", "document"].indexOf(root.previewKind) >= 0
                            ? "image://thumbnail/" + encodeURIComponent(root.info.path) : ""
                    visible: status === Image.Ready
                }

                ScrollView {
                    anchors.fill: parent
                    anchors.margins: 10
                    visible: root.previewKind === "text" && root.previewText !== ""
                    clip: true

                    TextArea {
                        text: root.previewText
                        readOnly: true
                        wrapMode: TextEdit.NoWrap
                        selectByMouse: true
                        font.family: "JetBrains Mono NF"
                        font.pixelSize: 10
                        color: Theme.onSurface
                        background: null
                    }
                }

                MuiIcon {
                    anchors.centerIn: parent
                    width: 72
                    height: 72
                    visible: preview.status !== Image.Ready && root.previewText === ""
                    name: root.previewKind === "pdf" ? "picture_as_pdf"
                        : root.previewKind === "video" ? "movie"
                        : root.previewKind === "audio" ? "audio_file"
                        : root.previewKind === "archive" ? "folder_zip"
                        : root.previewKind === "text" ? "code" : "insert_drive_file"
                    color: Theme.primary
                    iconOpacity: 0.82
                }

                Rectangle {
                    anchors.centerIn: parent
                    width: 48
                    height: 48
                    radius: 24
                    visible: root.previewKind === "video" || root.previewKind === "image"
                    color: Theme.primary
                    opacity: previewMouse.containsMouse ? 1 : 0.9
                    scale: previewMouse.pressed ? 0.94 : 1
                    Behavior on scale { NumberAnimation { duration: 100 } }

                    MuiIcon { anchors.centerIn: parent; width: 25; height: 25; name: root.previewKind === "video" ? "play_arrow" : "zoom_in"; color: Theme.onPrimary }
                    MouseArea {
                        id: previewMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.requestMedia(root.info.path)
                    }
                }
            }

            Text {
                width: parent.width
                text: root.info ? root.info.name : ""
                wrapMode: Text.Wrap
                maximumLineCount: 3
                elide: Text.ElideMiddle
                font.family: "Google Sans Flex"
                font.pixelSize: 15
                font.weight: Font.DemiBold
                color: Theme.onSurface
            }

            Rectangle {
                width: parent.width
                height: 1
                color: Theme.outlineVariant
                opacity: 0.5
            }

            Column {
                width: parent.width
                spacing: 9

                Field {
                    label: qsTr("Type")
                    value: root.info ? root.info.typeText : ""
                }
                Field {
                    label: qsTr("Size")
                    value: root.info ? (root.info.isDir ? "—" : root.info.sizeText) : ""
                }
                Field {
                    label: qsTr("Modified")
                    value: root.info ? root.info.modifiedText : ""
                }
                Field {
                    label: qsTr("Location")
                    value: {
                        if (!root.info) return "";
                        const p = String(root.info.path);
                        return p.substring(0, p.lastIndexOf("/")) || "/";
                    }
                    wrap: true
                }
            }

            Rectangle {
                width: parent.width
                height: 1
                color: Theme.outlineVariant
                opacity: 0.5
            }

            Row {
                width: parent.width
                spacing: 6

                ToolButton {
                    symbol: "vertical_align_bottom"
                    label: qsTr("Dropzone")
                    tip: qsTr("Stage this item")
                    onClicked: Dropzone.add([root.info.path])
                }

                ToolButton {
                    symbol: "open_in_new"
                    label: qsTr("Open")
                    onClicked: FileOps.openPath(root.info.path)
                }
            }
        }
    }

    component Field: Column {
        property string label: ""
        property string value: ""
        property bool wrap: false

        width: parent ? parent.width : 0
        spacing: 1

        Text {
            text: label
            font.family: "Google Sans Flex"
            font.pixelSize: 10
            font.weight: Font.DemiBold
            color: Theme.onSurfaceVariant
            opacity: 0.7
        }

        Text {
            width: parent.width
            text: value
            wrapMode: wrap ? Text.WrapAnywhere : Text.NoWrap
            elide: wrap ? Text.ElideNone : Text.ElideRight
            font.family: "Google Sans Flex"
            font.pixelSize: 12
            color: Theme.onSurface
        }
    }
}
