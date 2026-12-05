// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
import QtQuick
import QtQuick.Controls
import FileManager

// Quick Access shortcuts, the This PC entry, and the dropzone pinned to the foot.
Rectangle {
    id: root

    property string currentPath: ""
    property bool onStartPage: false

    signal navigate(string path)
    signal notify(string message, bool isError)

    // The phone row: the server on the phone starts first, then we go there.
    onVisibleChanged: if (visible) PhoneLink.refreshSpace()
    Component.onCompleted: PhoneLink.refreshSpace()

    Connections {
        target: PhoneLink
        function onReady(url) { if (root.visible && root.Window.active) root.navigate(url); }
        function onFailed(message) { if (root.visible && root.Window.active) root.notify(message, true); }
    }

    function pin(path) { places.pin(path); }

    color: Theme.surfaceContainerLow

    PlacesModel { id: places }
    readonly property DrivesModel sidebarDrives: Drives.model

    Connections {
        target: sidebarDrives
        function onMountFinished(path) { root.navigate(path); }
        function onError(message) { root.notify(message, true); }
    }

    // Everything above the dropzone scrolls as one: with Network added, a
    // short window used to push Google Drive under the dropzone label.
    Flickable {
        id: sideScroll
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.bottom: dropzone.top
        anchors.margins: 10
        anchors.bottomMargin: 6
        contentHeight: sideColumn.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

    Column {
        id: sideColumn
        width: sideScroll.width
        spacing: 8

        // --- This PC ---
        Item {
            width: parent.width
            height: 34

            Rectangle {
                anchors.fill: parent
                radius: 9
                color: root.onStartPage ? Theme.secondaryContainer
                                        : Theme.alpha(Theme.onSurface, pcMouse.containsMouse ? 0.10 : 0)

                Behavior on color { ColorAnimation { duration: 110 } }
            }

            Row {
                anchors.left: parent.left
                anchors.leftMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                spacing: 10

                Sym {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "computer"
                    size: 18
                    filled: root.onStartPage
                    color: root.onStartPage ? Theme.onSecondaryContainer : Theme.onSurfaceVariant
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: qsTr("This PC")
                    font.family: "Google Sans Flex"
                    font.pixelSize: 13
                    font.weight: root.onStartPage ? Font.DemiBold : Font.Normal
                    color: root.onStartPage ? Theme.onSecondaryContainer : Theme.onSurface
                }
            }

            MouseArea {
                id: pcMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.navigate("")
            }
        }

        // --- Trash ---
        Item {
            width: parent.width
            height: 34

            readonly property bool current: root.currentPath.startsWith("trash:")

            Rectangle {
                anchors.fill: parent
                radius: 9
                color: parent.current ? Theme.secondaryContainer
                                      : Theme.alpha(Theme.onSurface, trashMouse.containsMouse ? 0.10 : 0)
                border.width: trashDrop.containsDrag ? 2 : 0
                border.color: Theme.primary
                Behavior on color { ColorAnimation { duration: 110 } }
            }

            Row {
                anchors.left: parent.left
                anchors.leftMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                spacing: 10

                Sym {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "delete"
                    size: 18
                    color: parent.parent.current ? Theme.onSecondaryContainer : Theme.onSurfaceVariant
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: qsTr("Trash")
                    font.family: "Google Sans Flex"
                    font.pixelSize: 13
                    color: parent.parent.current ? Theme.onSecondaryContainer : Theme.onSurface
                }
            }

            MouseArea {
                id: trashMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.navigate("trash:/")
            }

            // Dropping on the Trash entry trashes the files, as everywhere else.
            DropArea {
                id: trashDrop
                anchors.fill: parent
                keys: ["text/uri-list"]
                onDropped: drop => {
                    if (drop.hasUrls) {
                        FileOps.moveToTrash(drop.urls.map(u => u.toString()));
                        drop.acceptProposedAction();
                    }
                }
            }
        }

        Rectangle {
            width: parent.width
            height: 1
            color: Theme.outlineVariant
            opacity: 0.5
        }

        // --- shortcuts ---
        ListView {
            id: placesList
            width: parent.width
            // Actual leftover space: the column's other fixed pieces are the
            // This PC row (34), Trash row (34), separator (1), drive section,
            // and the dropzone anchored outside this column, plus spacings.
            // Full height: the surrounding Flickable does the scrolling.
            height: contentHeight
            interactive: false
            model: places
            boundsBehavior: Flickable.StopAtBounds

            section.property: "section"
            section.delegate: Text {
                required property string section
                height: 26
                verticalAlignment: Text.AlignBottom
                leftPadding: 4
                bottomPadding: 3
                text: section
                font.family: "Google Sans Flex"
                font.pixelSize: 11
                font.weight: Font.DemiBold
                color: Theme.onSurfaceVariant
                opacity: 0.75
            }

            delegate: Item {
                required property string name
                required property string icon
                required property string path
                required property bool pinned

                readonly property bool current: !root.onStartPage && root.currentPath === path

                width: placesList.width
                height: 33

                Rectangle {
                    anchors.fill: parent
                    anchors.rightMargin: 2
                    radius: 9
                    color: parent.current ? Theme.secondaryContainer
                                          : Theme.alpha(Theme.onSurface, placeHover.hovered ? 0.10 : 0)

                    Behavior on color { ColorAnimation { duration: 110 } }
                }

                MuiIcon {
                    id: placeIcon
                    anchors.left: parent.left
                    anchors.leftMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    width: 19
                    height: 19
                    name: parent.icon.includes("download") ? "download"
                        : parent.icon.includes("desktop") ? "desktop_windows"
                        : parent.icon.includes("music") ? "music_note"
                        : parent.icon.includes("video") ? "video_library"
                        : parent.icon.includes("image") || parent.icon.includes("picture") ? "image"
                        : parent.icon.includes("document") ? "description" : "folder"
                    color: parent.current ? Theme.onSecondaryContainer : Theme.primary
                }

                Text {
                    anchors.left: placeIcon.right
                    anchors.leftMargin: 10
                    anchors.right: unpinButton.visible ? unpinButton.left : parent.right
                    anchors.rightMargin: 6
                    anchors.verticalCenter: parent.verticalCenter
                    text: parent.name
                    elide: Text.ElideRight
                    font.family: "Google Sans Flex"
                    font.pixelSize: 13
                    font.weight: parent.current ? Font.DemiBold : Font.Normal
                    color: parent.current ? Theme.onSecondaryContainer : Theme.onSurface
                }

                ToolButton {
                    id: unpinButton
                    z: 2
                    anchors.right: parent.right
                    anchors.rightMargin: 2
                    anchors.verticalCenter: parent.verticalCenter
                    visible: parent.pinned && placeHover.hovered
                    symbol: "close"
                    symbolSize: 14
                    implicitWidth: 24
                    implicitHeight: 24
                    tip: qsTr("Unpin")
                    onClicked: places.unpin(parent.path)
                }

                // Hover from a handler, not the MouseArea: the hover buttons sit on
                // top of it, and hovering them must not hide them.
                HoverHandler { id: placeHover }

                MouseArea {
                    id: placeMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.navigate(parent.path)
                }

                // Dropping onto a shortcut moves the files there — the
                // convention every file manager follows. Hold Ctrl to copy;
                // the dropzone tray keeps its own explicit drop target below.
                DropArea {
                    anchors.fill: parent
                    keys: ["text/uri-list"]
                    onDropped: drop => {
                        if (!drop.hasUrls) return;
                        const urls = drop.urls.map(u => u.toString());
                        FileOps.dropInto(urls, parent.path, drop.proposedAction);
                        drop.acceptProposedAction();
                    }
                }
            }
        }

        Column {
            id: driveSection
            width: parent.width
            spacing: 2

            Text {
                width: parent.width
                height: 25
                leftPadding: 4
                verticalAlignment: Text.AlignVCenter
                text: qsTr("Drives")
                font.family: "Google Sans Flex"
                font.pixelSize: 11
                font.weight: Font.DemiBold
                color: Theme.onSurfaceVariant
                opacity: 0.75
            }

            ListView {
                width: parent.width
                height: contentHeight
                interactive: false
                clip: true
                model: sidebarDrives
                boundsBehavior: Flickable.StopAtBounds

                delegate: Item {
                    id: driveRow
                    required property int index
                    required property string displayName
                    required property string path
                    required property bool mounted
                    required property bool isSystem
                    required property bool isRemovable

                    readonly property bool current: driveRow.mounted && root.currentPath === driveRow.path
                    width: ListView.view.width
                    height: 33

                    Rectangle {
                        anchors.fill: parent
                        anchors.rightMargin: 2
                        radius: 9
                        color: driveRow.current ? Theme.secondaryContainer
                             : Theme.alpha(Theme.onSurface, driveMouse.containsMouse ? 0.10 : 0)
                        Behavior on color { ColorAnimation { duration: 120 } }
                    }

                    MuiIcon {
                        anchors.left: parent.left
                        anchors.leftMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        width: 19
                        height: 19
                        name: driveRow.isRemovable ? "usb" : "storage"
                        color: driveRow.current ? Theme.onSecondaryContainer : Theme.primary
                    }

                    Text {
                        anchors.left: parent.left
                        anchors.leftMargin: 39
                        anchors.right: parent.right
                        anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        text: driveRow.displayName
                        elide: Text.ElideRight
                        font.family: "Google Sans Flex"
                        font.pixelSize: 12
                        font.weight: driveRow.current ? Font.DemiBold : Font.Normal
                        color: driveRow.current ? Theme.onSecondaryContainer : Theme.onSurface
                    }

                    MouseArea {
                        id: driveMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: sidebarDrives.activate(driveRow.index)
                    }
                }
            }

            // --- network: what Explorer puts under "Network", in KIO terms ---
            Text {
                width: parent.width
                height: 25
                leftPadding: 4
                verticalAlignment: Text.AlignVCenter
                text: qsTr("Network")
                font.family: "Google Sans Flex"
                font.pixelSize: 11
                font.weight: Font.DemiBold
                color: Theme.onSurfaceVariant
                opacity: 0.75
            }

            Repeater {
                // Cloud folders are FUSE mounts (rclone) read from the mount
                // table, never stat()ed — a dead remote must not freeze the panel.
                // "Recent files" is left out on purpose (removed 13.10.2026).
                model: {
                    const out = [
                        { name: qsTr("Network"), symbol: "lan", path: "remote:/" },
                        // The phone through the Phone Hub app (FTP over adb forward): fast,
                        // and it behaves like a normal folder. "phone" is resolved on click.
                        { name: qsTr("Phone"), symbol: "smartphone", path: PhoneLink.root, phone: true }
                    ];
                    for (const m of FileOps.cloudMounts())
                        out.push({ name: m.name, symbol: "cloud", path: m.path });
                    return out;
                }

                delegate: Item {
                    id: netRow
                    required property var modelData
                    readonly property bool current: !root.onStartPage
                                                    && root.currentPath.startsWith(netRow.modelData.path)
                    width: parent.width
                    height: 33

                    Rectangle {
                        anchors.fill: parent
                        anchors.rightMargin: 2
                        radius: 9
                        color: netRow.current ? Theme.secondaryContainer
                             : Theme.alpha(Theme.onSurface, netHover.hovered ? 0.10 : 0)
                        Behavior on color { ColorAnimation { duration: 120 } }
                    }

                    Sym {
                        anchors.left: parent.left
                        anchors.leftMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        text: netRow.modelData.symbol
                        size: 19
                        color: netRow.current ? Theme.onSecondaryContainer : Theme.primary
                    }

                    Text {
                        anchors.left: parent.left
                        anchors.leftMargin: 39
                        anchors.right: netFree.left
                        anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        text: netRow.modelData.name
                        elide: Text.ElideRight
                        font.family: "Google Sans Flex"
                        font.pixelSize: 12
                        font.weight: netRow.current ? Font.DemiBold : Font.Normal
                        color: netRow.current ? Theme.onSecondaryContainer : Theme.onSurface
                    }

                    // The phone's free space, like the bars of the drives above.
                    Text {
                        id: netFree
                        anchors.right: parent.right
                        anchors.rightMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        text: netRow.modelData.phone ? PhoneLink.freeText : ""
                        font.family: "Google Sans Flex"
                        font.pixelSize: 10
                        color: Theme.onSurfaceVariant
                    }

                    HoverHandler { id: netHover }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (netRow.modelData.phone) PhoneLink.open();
                            else root.navigate(netRow.modelData.path);
                        }
                    }
                }
            }
        }

        Item { width: 1; height: 1 }
    }
    }

    property alias dropzonePanel: dropzone

    // --- dropzone, anchored to the bottom ---
    DropzonePanel {
        id: dropzone
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: 10
        currentFolder: root.onStartPage ? "" : root.currentPath
        onNotify: (message, isError) => root.notify(message, isError)
    }
}
