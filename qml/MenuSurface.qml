// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
import QtQuick
import QtQuick.Controls
import FileManager

// The panel every menu sits on. Kept in one place so submenus and top-level
// menus never drift apart visually.
Rectangle {
    implicitWidth: 240
    color: Theme.surfaceContainerHigh
    radius: 12
    border.width: 1
    border.color: Theme.outlineVariant

    // Material 3 elevation, approximated with a soft outer ring since Qt Quick
    // has no drop shadow without the effects module.
    Rectangle {
        anchors.fill: parent
        anchors.margins: -1
        radius: parent.radius + 1
        color: "transparent"
        border.width: 1
        border.color: Theme.alpha(Theme.shadow, 0.07)
        z: -1
    }
}
