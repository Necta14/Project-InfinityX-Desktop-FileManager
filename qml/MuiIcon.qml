// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
import QtQuick
import FileManager

// Same bundled Material Symbols as Sym, kept as a separate type because some
// call sites size it via implicitWidth/Height instead of a size property.
// Drawn through the cached image://sym provider — see Sym.qml for why.
Item {
    id: root

    property string name: "folder"
    property color color: Theme.onSurfaceVariant
    property real iconOpacity: 1

    implicitWidth: 20
    implicitHeight: 20

    Image {
        anchors.fill: parent
        source: "image://sym/" + root.name + "?color=" + root.color.toString().substring(1)
        sourceSize: Qt.size(Math.max(24, width * 2), Math.max(24, height * 2))
        fillMode: Image.PreserveAspectFit
        asynchronous: true
        smooth: true
        opacity: root.iconOpacity
    }
}
