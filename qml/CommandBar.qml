// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
import QtQuick
import QtQuick.Controls
import FileManager

// The Windows 11 command bar: create and clipboard on the left, view controls
// on the right.
Item {
    id: root

    property string currentFolder: ""
    property int selectionCount: 0
    property bool selectionIsArchive: false
    property int viewMode: FileView.Mode.MediumIcons
    property int sortKeyValue: DirModel.SortByName
    property bool sortAscending: true
    property bool showHidden: false
    property bool detailsVisible: true

    readonly property bool hasSelection: root.selectionCount > 0

    signal newRequested()
    signal viewMenuRequested()
    // The View chip, so the window can open its menu right under it.
    readonly property Item viewAnchor: viewChip
    signal cut()
    signal copy()
    signal paste()
    signal renameRequested()
    signal trash()
    signal compressRequested()
    signal extractRequested()
    signal stageSelection()
    signal sortRequested(int key)
    signal sortDirectionToggled()
    signal foldersFirstToggled()
    signal groupRequested(int key)
    property int groupKeyValue: DirModel.GroupNone
    property bool foldersFirst: true
    signal hiddenToggled()
    signal detailsToggled()
    signal openTerminal()
    signal propertiesRequested()

    implicitHeight: 44

    Row {
        anchors.left: parent.left
        anchors.leftMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        spacing: 3

        ToolButton {
            symbol: "add"
            label: qsTr("New")
            tip: qsTr("Create a folder or document")
            enabled: root.currentFolder !== ""
            onClicked: root.newRequested()
        }

        Divider {}

        ToolButton {
            symbol: "content_cut"
            tip: qsTr("Cut  (Ctrl+X)")
            enabled: root.hasSelection
            onClicked: root.cut()
        }
        ToolButton {
            symbol: "content_copy"
            tip: qsTr("Copy  (Ctrl+C)")
            enabled: root.hasSelection
            onClicked: root.copy()
        }
        ToolButton {
            symbol: "content_paste"
            tip: FileOps.canPaste ? qsTr("Paste %1 item(s)  (Ctrl+V)").arg(FileOps.clipboardCount)
                                  : qsTr("Nothing to paste")
            enabled: FileOps.canPaste && root.currentFolder !== ""
            onClicked: root.paste()
        }
        ToolButton {
            symbol: "drive_file_rename_outline"
            tip: qsTr("Rename  (F2)")
            enabled: root.selectionCount === 1
            onClicked: root.renameRequested()
        }
        ToolButton {
            symbol: "delete"
            tip: qsTr("Move to trash  (Del)")
            enabled: root.hasSelection
            danger: true
            onClicked: root.trash()
        }

        Divider {}

        ToolButton {
            symbol: "folder_zip"
            tip: qsTr("Compress the selection")
            enabled: root.hasSelection
            onClicked: root.compressRequested()
        }
        ToolButton {
            symbol: "unarchive"
            tip: qsTr("Extract this archive")
            enabled: root.selectionIsArchive
            onClicked: root.extractRequested()
        }

        Divider {}

        ToolButton {
            symbol: "vertical_align_bottom"
            label: qsTr("To dropzone")
            tip: qsTr("Stage the selection in the dropzone  (Ctrl+D)")
            enabled: root.hasSelection
            onClicked: root.stageSelection()
        }
    }

    Row {
        anchors.right: parent.right
        anchors.rightMargin: 10
        anchors.verticalCenter: parent.verticalCenter
        spacing: 6

        Chip {
            id: sortChip
            symbol: "swap_vert"
            label: {
                switch (root.sortKeyValue) {
                case DirModel.SortBySize: return qsTr("Size");
                case DirModel.SortByModified: return qsTr("Date");
                case DirModel.SortByType: return qsTr("Type");
                case DirModel.SortByCreated: return qsTr("Created");
                case DirModel.SortByAccessed: return qsTr("Opened");
                case DirModel.SortByExtension: return qsTr("Extension");
                default: return qsTr("Name");
                }
            }
            showChevron: true
            // Under the chip, not wherever the cursor happens to be — that
            // also put it in a stale spot when opened from the keyboard.
            onClicked: sortMenu.popup(sortChip, 0, sortChip.height + 4)
        }

        ToolButton {
            symbol: root.sortAscending ? "arrow_upward" : "arrow_downward"
            tip: root.sortAscending ? qsTr("Ascending") : qsTr("Descending")
            implicitWidth: 32
            onClicked: root.sortDirectionToggled()
        }

        Chip {
            id: viewChip
            symbol: {
                switch (root.viewMode) {
                case FileView.Mode.ExtraLargeIcons: return "photo_size_select_actual";
                case FileView.Mode.LargeIcons: return "grid_view";
                case FileView.Mode.MediumIcons: return "apps";
                case FileView.Mode.SmallIcons: return "view_comfy";
                case FileView.Mode.List: return "view_list";
                case FileView.Mode.Details: return "view_headline";
                case FileView.Mode.Tiles: return "view_module";
                default: return "view_agenda";
                }
            }
            label: {
                switch (root.viewMode) {
                case FileView.Mode.ExtraLargeIcons: return qsTr("Extra large");
                case FileView.Mode.LargeIcons: return qsTr("Large");
                case FileView.Mode.MediumIcons: return qsTr("Medium");
                case FileView.Mode.SmallIcons: return qsTr("Small");
                case FileView.Mode.List: return qsTr("List");
                case FileView.Mode.Details: return qsTr("Details");
                case FileView.Mode.Tiles: return qsTr("Tiles");
                default: return qsTr("Content");
                }
            }
            showChevron: true
            onClicked: root.viewMenuRequested()
        }

        ToolButton {
            symbol: root.showHidden ? "visibility" : "visibility_off"
            tip: qsTr("Show hidden files  (Ctrl+H)")
            active: root.showHidden
            implicitWidth: 32
            onClicked: root.hiddenToggled()
        }

        ToolButton {
            symbol: "terminal"
            tip: qsTr("Open terminal here")
            enabled: root.currentFolder !== ""
            implicitWidth: 32
            onClicked: root.openTerminal()
        }

        ToolButton {
            symbol: "info"
            tip: qsTr("Folder properties")
            enabled: root.currentFolder !== ""
            implicitWidth: 32
            onClicked: root.propertiesRequested()
        }

        ToolButton {
            symbol: "right_panel_open"
            tip: qsTr("Details pane")
            active: root.detailsVisible
            implicitWidth: 32
            onClicked: root.detailsToggled()
        }
    }

    component Rule: Rectangle {
        implicitHeight: 1
        color: Theme.outlineVariant
        opacity: 0.55
    }

    component Divider: Rectangle {
        anchors.verticalCenter: parent ? parent.verticalCenter : undefined
        width: 1
        height: 20
        color: Theme.outlineVariant
        opacity: 0.6
    }

    Menu {
        id: sortMenu
        background: MenuSurface { implicitWidth: 230 }

        Repeater {
            model: [
                { label: qsTr("Name"), key: DirModel.SortByName },
                { label: qsTr("Date modified"), key: DirModel.SortByModified },
                { label: qsTr("Date created"), key: DirModel.SortByCreated },
                { label: qsTr("Date opened"), key: DirModel.SortByAccessed },
                { label: qsTr("Size"), key: DirModel.SortBySize },
                { label: qsTr("Type"), key: DirModel.SortByType },
                { label: qsTr("Extension"), key: DirModel.SortByExtension }
            ]

            delegate: MenuEntry {
                required property var modelData
                text: modelData.label
                checkable2: true
                checked2: root.sortKeyValue === modelData.key
                onTriggered: root.sortRequested(modelData.key)
            }
        }

        MenuSeparator { contentItem: Rule {} }
        MenuEntry {
            text: qsTr("Ascending")
            checkable2: true
            checked2: root.sortAscending
            onTriggered: if (!root.sortAscending) root.sortDirectionToggled()
        }
        MenuEntry {
            text: qsTr("Descending")
            checkable2: true
            checked2: !root.sortAscending
            onTriggered: if (root.sortAscending) root.sortDirectionToggled()
        }
        MenuSeparator { contentItem: Rule {} }
        MenuEntry {
            text: qsTr("Folders first")
            checkable2: true
            checked2: root.foldersFirst
            onTriggered: root.foldersFirstToggled()
        }

        Menu {
            title: qsTr("Group by")
            property string symbol: "view_agenda"
            background: MenuSurface { implicitWidth: 180 }

            Repeater {
                model: [
                    { label: qsTr("None"), key: DirModel.GroupNone },
                    { label: qsTr("Date"), key: DirModel.GroupByDate },
                    { label: qsTr("Type"), key: DirModel.GroupByType },
                    { label: qsTr("Size"), key: DirModel.GroupBySize },
                    { label: qsTr("Name"), key: DirModel.GroupByName }
                ]
                delegate: MenuEntry {
                    required property var modelData
                    text: modelData.label
                    checkable2: true
                    checked2: root.groupKeyValue === modelData.key
                    onTriggered: root.groupRequested(modelData.key)
                }
            }
        }
    }
}
