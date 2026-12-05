// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
import QtQuick
import QtQuick.Controls
import FileManager

/*
 * The strip of icon-only commands at the top of a Windows 11 context menu
 * (Cut, Copy, Rename, Share, Delete). Lives inside a Menu as a plain item;
 * each button dismisses the menu before running, like a MenuItem would.
 */
Item {
    id: root

    // [{ symbol, tip, enabled?, danger?, run }]
    property var actions: []
    property Menu menu: null

    implicitWidth: strip.implicitWidth + 16
    implicitHeight: visible ? 48 : 0
    width: parent ? parent.width : implicitWidth

    Row {
        id: strip
        anchors.left: parent.left
        anchors.leftMargin: 8
        anchors.top: parent.top
        anchors.topMargin: 4
        spacing: 2

        Repeater {
            model: root.actions

            delegate: ToolButton {
                required property var modelData
                symbol: modelData.symbol
                tip: modelData.tip
                danger: modelData.danger === true
                enabled: modelData.enabled !== false
                implicitWidth: 38
                implicitHeight: 36
                symbolSize: 19
                onClicked: {
                    if (root.menu) root.menu.dismiss();
                    modelData.run();
                }
            }
        }
    }

    Rectangle {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.leftMargin: 8
        anchors.rightMargin: 8
        height: 1
        color: Theme.outlineVariant
        opacity: 0.55
    }
}
