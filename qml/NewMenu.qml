// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import FileManager

// The New droplist. Entries come from C++ so the menu and the code that
// actually writes each format can never drift apart.
Menu {
    id: newMenuRoot

    property string currentFolder: ""

    signal created(string kindId, string suggestedName)

    background: MenuSurface { implicitWidth: 250 }

    Repeater {
        model: FileOps.documentKinds()

        delegate: MenuEntry {
            required property var modelData
            required property int index

            text: modelData.label
            symbol: ""
            enabled: newMenuRoot.currentFolder !== ""

            // The icon here is a real mimetype icon rather than a glyph, so the
            // menu previews exactly what will appear in the folder.
            contentItem: Item {
                Image {
                    id: kindIcon
                    anchors.left: parent.left
                    anchors.leftMargin: 11
                    anchors.verticalCenter: parent.verticalCenter
                    width: 19
                    height: 19
                    sourceSize: Qt.size(38, 38)
                    source: "image://icon/" + modelData.icon
                    smooth: true
                }

                Text {
                    anchors.left: kindIcon.right
                    anchors.leftMargin: 12
                    anchors.right: suffix.left
                    anchors.rightMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                    text: modelData.label
                    elide: Text.ElideRight
                    font.family: "Google Sans Flex"
                    font.pixelSize: 13
                    color: Theme.onSurface
                }

                Text {
                    id: suffix
                    anchors.right: parent.right
                    anchors.rightMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                    text: modelData.suffix
                    font.family: "Google Sans Flex"
                    font.pixelSize: 11
                    color: Theme.onSurfaceVariant
                    opacity: 0.6
                }
            }

            onTriggered: {
                const base = modelData.id === "folder" ? qsTr("New folder")
                           : modelData.id === "file" ? qsTr("New file")
                           : qsTr("New %1").arg(modelData.label.toLowerCase());
                newMenuRoot.created(modelData.id, base + modelData.suffix);
            }
        }
    }

    // A folder separator after the first entry keeps folders visually distinct
    // from documents, the way Explorer groups them.
    Component.onCompleted: {
        if (newMenuRoot.count > 1) {
            insertItem(1, separatorComponent.createObject(newMenuRoot));
        }
    }

    Component {
        id: separatorComponent
        MenuSeparator {
            contentItem: Rectangle { implicitHeight: 1; color: Theme.outlineVariant; opacity: 0.55 }
        }
    }
}
