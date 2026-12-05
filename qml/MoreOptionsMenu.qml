// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
import QtQuick
import QtQuick.Controls
import FileManager

/*
 * Windows 11's "Show more options": everything other applications add to a
 * file's menu (Ark, KDE Connect, share/kio/servicemenus, KFileItemAction
 * plugins), fetched when the submenu opens, grouped under their own titles.
 */
Menu {
    id: moreMenu

    property var paths: []
    // Read by MenuEntry for the row that opens this submenu.
    property string symbol: "more_horiz"
    property var entries: []

    title: qsTr("Show more options")
    background: MenuSurface {}

    onAboutToShow: {
        const flat = ServiceActions.actionsFor(moreMenu.paths);
        const out = [];
        let group = null;
        for (const a of flat) {
            if (a.group !== group) {
                group = a.group;
                if (group !== "") out.push({ header: true, text: group });
            }
            out.push(a);
        }
        moreMenu.entries = out;
    }

    Repeater {
        model: moreMenu.entries
        delegate: MenuEntry {
            required property var modelData
            text: modelData.text
            header: modelData.header === true
            iconName: modelData.header ? "" : (modelData.icon || "")
            enabled: modelData.enabled !== false
            onTriggered: if (!modelData.header) ServiceActions.trigger(modelData.id)
        }
    }

    MenuEntry {
        text: qsTr("Nothing to show")
        enabled: false
        visible: moreMenu.entries.length === 0
        height: visible ? implicitHeight : 0
    }
}
