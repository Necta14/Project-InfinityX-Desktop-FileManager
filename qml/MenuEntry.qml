// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
import QtQuick
import QtQuick.Controls
import FileManager

// One row in any of the app's menus. Material 3 state layer, Material Symbols
// glyph, optional shortcut hint and check mark.
MenuItem {
    id: entry

    property string symbol: ""
    // A freedesktop icon name (service menus bring their own); wins over symbol.
    property string iconName: ""
    property string shortcutHint: ""
    property bool destructive: false
    property bool checkable2: false
    property bool checked2: false
    // A non-interactive group title (service-menu groups in "Show more options").
    property bool header: false
    // Submenus have no symbol of their own; a Menu may declare `symbol`.
    readonly property string effectiveSymbol: entry.symbol !== "" ? entry.symbol
        : (entry.subMenu && entry.subMenu.symbol !== undefined ? entry.subMenu.symbol : "")

    implicitHeight: entry.header ? 28 : 34
    enabled: !entry.header
    // Wide enough for the label plus glyph and hint — a fixed 240 truncated
    // entries like "Delete permanently…  Shift+Del".
    implicitWidth: Math.max(240, labelText.implicitWidth + hint.implicitWidth + glyph.width + 62)

    contentItem: Item {
        anchors.fill: parent

        Image {
            anchors.centerIn: glyph
            width: 18
            height: 18
            visible: entry.iconName !== "" && !entry.checkable2
            source: visible ? "image://icon/" + entry.iconName : ""
            sourceSize: Qt.size(36, 36)
            opacity: entry.enabled ? 1 : 0.4
        }

        Sym {
            id: glyph
            anchors.left: parent.left
            anchors.leftMargin: 12
            anchors.verticalCenter: parent.verticalCenter
            width: 18
            text: entry.checkable2 ? (entry.checked2 ? "check" : "")
                : entry.iconName !== "" ? "" : entry.effectiveSymbol
            size: 17
            color: entry.destructive ? Theme.error
                 : entry.checked2 ? Theme.primary
                 : Theme.onSurfaceVariant
            opacity: entry.enabled ? 1 : 0.4
        }

        Text {
            id: labelText
            anchors.left: glyph.right
            anchors.leftMargin: 12
            anchors.right: hint.left
            anchors.rightMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            text: entry.text
            elide: Text.ElideRight
            font.family: "Google Sans Flex"
            font.pixelSize: entry.header ? 11 : 13
            font.weight: entry.header ? Font.DemiBold : Font.Normal
            font.letterSpacing: entry.header ? 0.3 : 0
            color: entry.destructive ? Theme.error
                 : entry.header ? Theme.primary
                 : entry.highlighted || entry.hovered ? Theme.onSecondaryContainer : Theme.onSurface
            opacity: entry.enabled || entry.header ? 1 : 0.4
        }

        Text {
            id: hint
            anchors.right: parent.right
            anchors.rightMargin: 12
            anchors.verticalCenter: parent.verticalCenter
            text: entry.shortcutHint
            visible: !entry.subMenu
            font.family: "Google Sans Flex"
            font.pixelSize: 11
            color: Theme.onSurfaceVariant
            opacity: 0.6
        }
    }

    // Submenus get the same chevron the rest of the app uses, instead of the
    // stock style's arrow (which also brought its own font and padding).
    arrow: Sym {
        x: entry.width - width - 12
        y: (entry.height - height) / 2
        visible: entry.subMenu !== null
        text: "chevron_right"
        size: 17
        color: Theme.onSurfaceVariant
    }
    indicator: Item {}

    background: Rectangle {
        anchors.fill: parent
        anchors.leftMargin: 4
        anchors.rightMargin: 4
        radius: 7
        // highlighted is how Menu marks the keyboard cursor; without it,
        // arrow-keying through a menu moved an invisible selection.
        // The tinted container, not a 8% grey: on these light surfaces the
        // Material state layer alone was barely visible.
        color: (entry.highlighted || entry.hovered) && entry.enabled ? Theme.secondaryContainer : "transparent"
        Behavior on color { ColorAnimation { duration: 90 } }
    }
}
