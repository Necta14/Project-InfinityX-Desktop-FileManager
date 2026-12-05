// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
import QtQuick
import QtQuick.Controls
import FileManager

/*
 * The staging tray at the foot of the sidebar.
 *
 * Empty, it is just a dashed target inviting a drop. Filled, it becomes a list
 * of everything you have gathered — from any number of folders, across
 * restarts — with one button to land the whole pile in the folder you are
 * currently looking at.
 */
Item {
    id: root

    property string currentFolder: ""
    property bool canDropHere: root.currentFolder !== "" && Dropzone.count > 0

    // The drop target, reachable for the automated drop check (tools/test.sh).
    property alias dropTarget: dropArea

    signal notify(string message, bool isError)

    implicitHeight: column.implicitHeight

    Column {
        id: column
        width: parent.width
        spacing: 6

        // --- header ---
        Item {
            width: parent.width
            height: 26

            Row {
                anchors.left: parent.left
                anchors.leftMargin: 4
                anchors.verticalCenter: parent.verticalCenter
                spacing: 6

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: qsTr("Dropzone")
                    font.family: "Google Sans Flex"
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                    color: Theme.onSurfaceVariant
                    opacity: 0.75
                }

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: Dropzone.count > 0
                    width: countLabel.implicitWidth + 12
                    height: 16
                    radius: 8
                    color: Theme.primary

                    Text {
                        id: countLabel
                        anchors.centerIn: parent
                        text: Dropzone.count
                        font.family: "Google Sans Flex"
                        font.pixelSize: 10
                        font.weight: Font.Bold
                        color: Theme.onPrimary
                    }
                }
            }

            ToolButton {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                visible: Dropzone.count > 0
                symbol: "delete_sweep"
                symbolSize: 16
                tip: qsTr("Empty the dropzone")
                implicitWidth: 26
                implicitHeight: 24
                onClicked: Dropzone.clear()
            }
        }

        // --- the target itself ---
        Rectangle {
            id: target
            width: parent.width
            radius: 12
            clip: true
            color: dropArea.containsDrag ? Theme.alpha(Theme.primary, 0.16)
                                         : Theme.alpha(Theme.onSurface, 0.03)

            height: Dropzone.count === 0 ? 92
                                         : Math.min(stagedList.contentHeight, 190) + actionRow.height + 14

            Behavior on height {
                NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
            }
            Behavior on color {
                ColorAnimation { duration: 140 }
            }

            // Dashed outline, drawn manually because QML borders are solid only.
            Canvas {
                id: dashes
                anchors.fill: parent
                // A filled tray gets a solid, quieter edge; an empty one keeps
                // the dashes that say "drop here".
                visible: Dropzone.count === 0 || dropArea.containsDrag

                property color strokeColor: dropArea.containsDrag ? Theme.primary : Theme.outlineVariant

                onStrokeColorChanged: requestPaint()
                onWidthChanged: requestPaint()
                onHeightChanged: requestPaint()

                onPaint: {
                    const ctx = getContext("2d");
                    ctx.reset();
                    ctx.strokeStyle = strokeColor;
                    ctx.lineWidth = dropArea.containsDrag ? 2 : 1.4;
                    ctx.setLineDash([6, 5]);
                    const inset = ctx.lineWidth;
                    ctx.roundedRect(inset, inset,
                                    width - inset * 2, height - inset * 2, 12, 12);
                    ctx.stroke();
                }
            }

            // --- empty state ---
            Column {
                anchors.centerIn: parent
                visible: Dropzone.count === 0
                spacing: 5

                Sym {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: dropArea.containsDrag ? "download" : "add"
                    size: 22
                    color: dropArea.containsDrag ? Theme.primary : Theme.onSurfaceVariant
                    opacity: dropArea.containsDrag ? 1 : 0.6
                }

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: target.width - 24
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    text: dropArea.containsDrag ? qsTr("Release to stage")
                                                : qsTr("Drag files here to gather them from anywhere")
                    font.family: "Google Sans Flex"
                    font.pixelSize: 11
                    color: Theme.onSurfaceVariant
                    opacity: dropArea.containsDrag ? 1 : 0.65
                }
            }

            // --- staged items ---
            ListView {
                id: stagedList
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.margins: 7
                height: Math.min(contentHeight, 190)
                visible: Dropzone.count > 0
                clip: true
                model: Dropzone
                boundsBehavior: Flickable.StopAtBounds
                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                delegate: Item {
                    required property int index
                    required property string name
                    required property string iconName
                    required property string sourceFolder
                    required property string sizeText

                    width: stagedList.width
                    height: 34

                    Rectangle {
                        anchors.fill: parent
                        anchors.rightMargin: 2
                        radius: 7
                        color: itemMouse.containsMouse ? Theme.alpha(Theme.onSurface, 0.06) : "transparent"
                    }

                    MouseArea {
                        id: itemMouse
                        anchors.fill: parent
                        hoverEnabled: true
                    }

                    Image {
                        id: itemIcon
                        anchors.left: parent.left
                        anchors.leftMargin: 6
                        anchors.verticalCenter: parent.verticalCenter
                        width: 18
                        height: 18
                        sourceSize: Qt.size(36, 36)
                        source: "image://icon/" + parent.iconName
                        smooth: true
                    }

                    Column {
                        anchors.left: itemIcon.right
                        anchors.leftMargin: 7
                        anchors.right: removeButton.left
                        anchors.rightMargin: 4
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 0

                        Text {
                            width: parent.width
                            text: name
                            elide: Text.ElideMiddle
                            font.family: "Google Sans Flex"
                            font.pixelSize: 12
                            color: Theme.onSurface
                        }

                        Text {
                            width: parent.width
                            // The origin matters here: the whole point is that
                            // these came from different places.
                            text: sizeText ? sourceFolder + " · " + sizeText : sourceFolder
                            elide: Text.ElideLeft
                            font.family: "Google Sans Flex"
                            font.pixelSize: 10
                            color: Theme.onSurfaceVariant
                            opacity: 0.7
                        }
                    }

                    ToolButton {
                        id: removeButton
                        anchors.right: parent.right
                        anchors.rightMargin: 2
                        anchors.verticalCenter: parent.verticalCenter
                        opacity: itemMouse.containsMouse ? 1 : 0
                        symbol: "close"
                        symbolSize: 15
                        implicitWidth: 24
                        implicitHeight: 24
                        onClicked: Dropzone.removeAt(index)

                        Behavior on opacity { NumberAnimation { duration: 110 } }
                    }
                }
            }

            // --- actions ---
            Row {
                id: actionRow
                anchors.bottom: parent.bottom
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.margins: 7
                height: Dropzone.count > 0 ? 30 : 0
                visible: Dropzone.count > 0
                spacing: 6

                Rectangle {
                    width: (parent.width - parent.spacing) * 0.62
                    height: parent.height
                    radius: 8
                    color: root.canDropHere && !Dropzone.busy
                           ? (moveMouse.pressed ? Theme.primaryContainer : Theme.primary)
                           : Theme.alpha(Theme.onSurface, 0.08)

                    Row {
                        anchors.centerIn: parent
                        spacing: 5

                        Sym {
                            anchors.verticalCenter: parent.verticalCenter
                            text: Dropzone.busy ? "hourglass_top" : "drive_file_move"
                            size: 15
                            color: root.canDropHere && !Dropzone.busy ? Theme.onPrimary : Theme.onSurfaceVariant
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: Dropzone.busy ? qsTr("Moving…") : qsTr("Move here")
                            font.family: "Google Sans Flex"
                            font.pixelSize: 12
                            font.weight: Font.Medium
                            color: root.canDropHere && !Dropzone.busy ? Theme.onPrimary : Theme.onSurfaceVariant
                        }
                    }

                    MouseArea {
                        id: moveMouse
                        anchors.fill: parent
                        enabled: root.canDropHere && !Dropzone.busy
                        cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: Dropzone.moveAllTo(root.currentFolder)
                    }
                }

                Rectangle {
                    width: (parent.width - parent.spacing) * 0.38
                    height: parent.height
                    radius: 8
                    color: copyMouse.containsMouse ? Theme.alpha(Theme.onSurface, 0.09)
                                                   : Theme.alpha(Theme.onSurface, 0.04)
                    border.width: 1
                    border.color: Theme.outlineVariant

                    Text {
                        anchors.centerIn: parent
                        text: qsTr("Copy")
                        font.family: "Google Sans Flex"
                        font.pixelSize: 12
                        color: root.canDropHere ? Theme.onSurface : Theme.onSurfaceVariant
                        opacity: root.canDropHere ? 1 : 0.5
                    }

                    MouseArea {
                        id: copyMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        enabled: root.canDropHere && !Dropzone.busy
                        cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: Dropzone.copyAllTo(root.currentFolder)
                    }
                }
            }

            DropArea {
                id: dropArea
                anchors.fill: parent
                keys: ["text/uri-list"]

                onDropped: drop => {
                    if (!drop.hasUrls) {
                        return;
                    }
                    const r = Dropzone.stage(drop.urls);
                    const skipped = r.duplicates + r.unusable;
                    if (r.added > 0) {
                        root.notify(skipped > 0
                                    ? qsTr("Staged %1, skipped %2 already there").arg(r.added).arg(skipped)
                                    : qsTr("Staged %1 item(s)").arg(r.added), false);
                    } else if (r.duplicates > 0) {
                        root.notify(qsTr("Already in the dropzone"), false);
                    } else {
                        root.notify(qsTr("These cannot be staged: not files the dropzone can reach"), true);
                    }
                    drop.acceptProposedAction();
                }
            }
        }
    }

    Connections {
        target: Dropzone

        function onDone(destination, moved) {
            root.notify(moved ? qsTr("Moved everything into %1").arg(destination.split("/").pop())
                              : qsTr("Copied everything into %1").arg(destination.split("/").pop()),
                        false);
        }

        function onError(message) {
            root.notify(message, true);
        }
    }
}
