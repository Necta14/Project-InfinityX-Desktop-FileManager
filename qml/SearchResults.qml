// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import FileManager

// Results from the in-memory index. Everything-style: hits appear while you
// type, ranked by how well the name matches rather than by folder order.
Item {
    id: root

    signal navigate(string path)
    signal notify(string message, bool isError)
    signal revealRequested(string folder, string name)

    // --- status strip ------------------------------------------------------

    Rectangle {
        id: status
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: 34
        color: "transparent"

        Row {
            anchors.left: parent.left
            anchors.leftMargin: 16
            anchors.verticalCenter: parent.verticalCenter
            spacing: 8

            BusyIndicator {
                anchors.verticalCenter: parent.verticalCenter
                running: SearchIndex.indexing || SearchIndex.searching
                visible: running
                implicitWidth: 15
                implicitHeight: 15
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: {
                    if (SearchIndex.indexing)
                        return qsTr("Building the index…");
                    if (SearchIndex.totalMatches === 0)
                        return qsTr("No matches in %1 indexed items").arg(SearchIndex.indexedCount);
                    // The timing is the point of this search, so it is shown.
                    return qsTr("%1 result(s) in %2 ms · %3 items indexed")
                        .arg(SearchIndex.totalMatches)
                        .arg(SearchIndex.lastSearchMs)
                        .arg(SearchIndex.indexedCount);
                }
                font.family: "Google Sans Flex"
                font.pixelSize: 11
                color: Theme.onSurfaceVariant
            }
        }

        Row {
            anchors.right: parent.right
            anchors.rightMargin: 12
            anchors.verticalCenter: parent.verticalCenter
            spacing: 4

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: qsTr("ext:png  folder:  file:  \"exact phrase\"")
                font.family: "JetBrains Mono NF"
                font.pixelSize: 10
                color: Theme.onSurfaceVariant
                opacity: 0.55
            }

            ToolButton {
                symbol: "refresh"
                symbolSize: 15
                tip: qsTr("Rebuild the index")
                implicitWidth: 28
                implicitHeight: 26
                onClicked: SearchIndex.rebuild()
            }
        }

        Rectangle {
            anchors.bottom: parent.bottom
            width: parent.width
            height: 1
            color: Theme.outlineVariant
            opacity: 0.4
        }
    }

    // --- results -----------------------------------------------------------

    ListView {
        id: list
        anchors.top: status.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: 8
        clip: true
        model: SearchIndex
        reuseItems: true
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        // The results are keyboard-navigable: arrows move, Enter opens,
        // and the view takes focus when it appears.
        currentIndex: -1
        focus: root.visible
        keyNavigationEnabled: true
        highlightMoveDuration: 100
        Keys.onReturnPressed: {
            if (currentIndex < 0) return;
            const item = list.itemAtIndex(currentIndex);
            if (item) item.open();
        }
        Keys.onEnterPressed: {
            if (currentIndex < 0) return;
            const item = list.itemAtIndex(currentIndex);
            if (item) item.open();
        }
        onVisibleChanged: if (visible) currentIndex = -1

        delegate: Item {
            id: hit

            required property int index
            required property string name
            required property string path
            required property string folder
            required property bool isDir
            required property bool isImage
            required property string iconName
            required property string sizeText
            required property string modifiedText

            readonly property bool current: ListView.isCurrentItem

            function open() {
                if (hit.isDir) root.navigate(hit.path);
                else FileOps.openPath(hit.path);
            }

            width: list.width
            height: 50

            Rectangle {
                anchors.fill: parent
                anchors.margins: 2
                radius: 10
                color: hit.current ? Theme.secondaryContainer
                                   : Theme.alpha(Theme.onSurface, hitHover.hovered ? 0.10 : 0)
                Behavior on color { ColorAnimation { duration: 100 } }
            }

            Image {
                id: hitIcon
                asynchronous: true
                anchors.left: parent.left
                anchors.leftMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                width: 30
                height: 30
                sourceSize: Qt.size(60, 60)
                source: "image://icon/" + hit.iconName
                smooth: true
            }

            Column {
                anchors.left: hitIcon.right
                anchors.leftMargin: 12
                anchors.right: hitMeta.left
                anchors.rightMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                spacing: 1

                Text {
                    width: parent.width
                    text: hit.name
                    elide: Text.ElideMiddle
                    font.family: "Google Sans Flex"
                    font.pixelSize: 13
                    font.weight: Font.Medium
                    color: Theme.onSurface
                }

                Text {
                    width: parent.width
                    text: hit.folder
                    elide: Text.ElideLeft
                    font.family: "Google Sans Flex"
                    font.pixelSize: 11
                    color: Theme.onSurfaceVariant
                    opacity: 0.75
                }
            }

            Row {
                id: hitMeta
                z: 2
                anchors.right: parent.right
                anchors.rightMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                spacing: 4

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: hit.sizeText !== "" && hit.width > 520
                    text: hit.sizeText
                    font.family: "Google Sans Flex"
                    font.pixelSize: 11
                    color: Theme.onSurfaceVariant
                }

                ToolButton {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: hitHover.hovered || hit.current
                    symbol: "folder_open"
                    symbolSize: 16
                    tip: qsTr("Show in folder")
                    implicitWidth: 30
                    implicitHeight: 30
                    onClicked: root.revealRequested(hit.folder, hit.name)
                }

                ToolButton {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: hitHover.hovered || hit.current
                    symbol: "vertical_align_bottom"
                    symbolSize: 16
                    tip: qsTr("Add to dropzone")
                    implicitWidth: 30
                    implicitHeight: 30
                    onClicked: {
                        const n = Dropzone.add([hit.path]);
                        root.notify(n > 0 ? qsTr("Staged 1 item")
                                          : qsTr("Already in the dropzone"), false);
                    }
                }
            }

            // Hover from a handler, not the MouseArea: the hover buttons sit on
            // top of it, and hovering them must not hide them.
            HoverHandler { id: hitHover }

            MouseArea {
                id: hitMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                // Click selects, double-click opens: a stray single click used
                // to launch applications straight from the list.
                onClicked: list.currentIndex = hit.index
                onDoubleClicked: hit.open()
            }
        }
    }

    Column {
        anchors.centerIn: parent
        visible: SearchIndex.count === 0 && !SearchIndex.indexing && !SearchIndex.searching
        spacing: 10

        Sym {
            anchors.horizontalCenter: parent.horizontalCenter
            text: "search"
            size: 44
            color: Theme.onSurfaceVariant
            opacity: 0.35
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: qsTr("Nothing found")
            font.family: "Google Sans Flex"
            font.pixelSize: 14
            color: Theme.onSurfaceVariant
        }
    }
}
