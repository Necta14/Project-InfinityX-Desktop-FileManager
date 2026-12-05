// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import FileManager

// Explorer's View menu, entry for entry.
Menu {
    id: viewMenuRoot

    property int mode: FileView.Mode.MediumIcons
    property DirModel dirModel
    property bool detailsVisible: true

    signal modeSelected(int mode)
    signal detailsToggled()

    background: MenuSurface { implicitWidth: 264 }

    Repeater {
        model: [
            { label: qsTr("Extra large icons"), mode: FileView.Mode.ExtraLargeIcons, symbol: "photo_size_select_actual" },
            { label: qsTr("Large icons"),       mode: FileView.Mode.LargeIcons,      symbol: "grid_view" },
            { label: qsTr("Medium icons"),      mode: FileView.Mode.MediumIcons,     symbol: "apps" },
            { label: qsTr("Small icons"),       mode: FileView.Mode.SmallIcons,      symbol: "view_comfy" },
            { label: qsTr("List"),              mode: FileView.Mode.List,            symbol: "view_list" },
            { label: qsTr("Details"),           mode: FileView.Mode.Details,         symbol: "view_headline" },
            { label: qsTr("Tiles"),             mode: FileView.Mode.Tiles,           symbol: "view_module" },
            { label: qsTr("Content"),           mode: FileView.Mode.Content,         symbol: "view_agenda" }
        ]

        delegate: MenuEntry {
            required property var modelData
            text: modelData.label
            symbol: modelData.symbol
            checkable2: true
            checked2: viewMenuRoot.mode === modelData.mode
            onTriggered: viewMenuRoot.modeSelected(modelData.mode)
        }
    }

    MenuSeparator {
        contentItem: Rectangle { implicitHeight: 1; color: Theme.outlineVariant; opacity: 0.55 }
    }

    MenuEntry {
        text: qsTr("Show hidden files")
        symbol: "visibility"
        shortcutHint: "Ctrl+H"
        checkable2: true
        checked2: viewMenuRoot.dirModel && viewMenuRoot.dirModel.showHidden
        onTriggered: viewMenuRoot.dirModel.showHidden = !viewMenuRoot.dirModel.showHidden
    }

    MenuEntry {
        text: qsTr("Folders before files")
        symbol: "folder"
        checkable2: true
        checked2: viewMenuRoot.dirModel && viewMenuRoot.dirModel.foldersFirst
        onTriggered: viewMenuRoot.dirModel.foldersFirst = !viewMenuRoot.dirModel.foldersFirst
    }

    MenuEntry {
        text: qsTr("Details pane")
        symbol: "right_panel_open"
        checkable2: true
        checked2: viewMenuRoot.detailsVisible
        onTriggered: viewMenuRoot.detailsToggled()
    }
}
