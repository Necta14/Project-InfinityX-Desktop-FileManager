// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
import QtQuick
import FileManager

// A bundled Google Material Symbols Outlined SVG. Keeping icons in the binary
// makes rendering deterministic and independent of the user's icon fonts.
//
// Drawn through image://sym, which renders and tints each (name, color, size)
// once and caches the pixmap. The previous per-instance MultiEffect put a
// shader pass behind every glyph on screen, which dominated scroll cost.
Item {
    id: root

    property string text: ""
    property int size: 20
    property int weight: 400   // kept for API compatibility; single-weight assets
    property bool filled: false
    property color color: Theme.onSurface

    implicitWidth: root.size
    implicitHeight: root.size

    Image {
        anchors.centerIn: parent
        width: root.size
        height: root.size
        source: root.text.length > 0
            ? "image://sym/" + root.text + "?color=" + root.color.toString().substring(1)
            : ""
        sourceSize: Qt.size(Math.max(24, root.size * 2), Math.max(24, root.size * 2))
        fillMode: Image.PreserveAspectFit
        asynchronous: true
        smooth: true
    }
}
