// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
pragma ComponentBehavior: Bound

import QtCore
import QtQuick
import QtQuick.Controls
import FileManager

/*
 * The Open / Save dialog every application gets through the file-chooser
 * portal (org.freedesktop.impl.portal.FileChooser, see Portal). It is File Manager's
 * own browser — address bar, sidebar, the same views and context menu — with
 * Explorer's dialog footer underneath: name, file type, Cancel / Open|Save.
 */
ApplicationWindow {
    id: picker

    // Set by Portal::start.
    property string mode: "open"            // "open" | "save" | "saveFiles"
    property string dialogTitle: ""
    property string acceptLabel: ""
    property bool multiple: false
    property bool directory: false
    property var filters: []                // [{ name, patterns: ["*.png", "mime:image/png"] }]
    property int filterIndex: -1
    property var choices: []                // [{ id, label, options: [{ id, label }], value }]
    property string startFolder: ""
    property string startName: ""

    // (accepted, paths, filterIndex, [[choiceId, value], …])
    signal done(bool accepted, var paths, int filterIndex, var choiceValues)

    readonly property bool saving: picker.mode !== "open"
    readonly property Pane pane: mainPane
    readonly property string currentPath: mainPane.currentPath
    readonly property bool onStartPage: picker.currentPath === ""
    readonly property bool searching: breadcrumb.searchText.trim().length > 0
    readonly property var selectedPaths: mainPane.fileView.selectedPaths
    readonly property bool inRealFolder: picker.currentPath !== "" && !mainPane.dirModel.isTrash

    width: 1080
    height: 700
    minimumWidth: 760
    minimumHeight: 480
    visible: true
    color: Theme.surface
    title: picker.dialogTitle !== "" ? picker.dialogTitle
         : picker.mode === "open" ? (picker.directory ? qsTr("Select folder") : qsTr("Open"))
         : qsTr("Save as")

    // What the panes get as their shared view preferences. (A pane writing
    // "prefs: prefs" bound its own property to itself: sorting never arrived.)
    readonly property QtObject viewPrefs: prefs
    Settings {
        id: prefs
        category: "view"
        property bool showHidden: false
        property int sortKey: DirModel.SortByName
        property bool sortAscending: true
        property bool foldersFirst: true
        property int groupKey: DirModel.GroupNone
    }
    Settings {
        id: pickerPrefs
        category: "picker"
        property int viewMode: FileView.Mode.Details
        property int sidebarWidth: 210
        property string lastFolder: ""
    }

    readonly property string homePath: String(StandardPaths.writableLocation(StandardPaths.HomeLocation)).replace("file://", "")

    // --- answer ------------------------------------------------------------

    property bool answered: false
    function finish(accepted, paths) {
        if (picker.answered) return;
        picker.answered = true;
        if (accepted && picker.inRealFolder) pickerPrefs.lastFolder = picker.currentPath;
        const values = [];
        for (let i = 0; i < choicesRepeater.count; ++i) {
            const c = choicesRepeater.itemAt(i);
            if (c) values.push([c.choiceId, c.value]);
        }
        picker.done(accepted, accepted ? paths : [], picker.filterIndex, values);
        picker.close();
    }
    onClosing: picker.finish(false, [])

    function isDir(path) {
        const i = mainPane.dirModel.indexOfPath(path);
        return i >= 0 && mainPane.dirModel.data(mainPane.dirModel.index(i, 0), DirModel.IsDirRole);
    }
    function join(folder, name) { return folder === "/" ? "/" + name : folder + "/" + name; }

    readonly property var selectedFiles: picker.selectedPaths.filter(p => !picker.isDir(p))
    readonly property var selectedDirs: picker.selectedPaths.filter(p => picker.isDir(p))

    readonly property bool canAccept: {
        if (picker.mode === "save") return picker.inRealFolder && nameInput.text.trim() !== "";
        if (picker.mode === "saveFiles" || picker.directory)
            return picker.inRealFolder || picker.selectedDirs.length === 1;
        return picker.selectedPaths.length > 0;
    }

    function accept() {
        if (!picker.canAccept) return;
        if (picker.mode === "save") {
            let name = nameInput.text.trim();
            const target = name.startsWith("/") ? name : picker.join(picker.currentPath, name);
            // A typed folder name opens that folder, as in every Save dialog.
            if (picker.isDir(target)) { picker.go(target); nameInput.text = ""; return; }
            if (FileOps.exists(target) && !overwriteBar.visible) { overwriteBar.target = target; return; }
            picker.finish(true, [target]);
            return;
        }
        if (picker.mode === "saveFiles") {
            picker.finish(true, [picker.selectedDirs.length === 1 ? picker.selectedDirs[0] : picker.currentPath]);
            return;
        }
        if (picker.directory) {
            picker.finish(true, [picker.selectedDirs.length === 1 ? picker.selectedDirs[0] : picker.currentPath]);
            return;
        }
        // Open: a lone selected folder is entered, files are the answer.
        if (picker.selectedFiles.length === 0) {
            if (picker.selectedDirs.length > 0) picker.go(picker.selectedDirs[0]);
            return;
        }
        picker.finish(true, picker.multiple ? picker.selectedFiles : [picker.selectedFiles[0]]);
    }

    // --- navigation --------------------------------------------------------

    function go(path) {
        breadcrumb.clearSearch();
        mainPane.go(path);
    }
    function notify(message, isError) { banner.show(message, isError); }

    // Save: picking a file fills in its name, so "replace that one" is a click.
    onSelectedFilesChanged: {
        if (picker.mode === "save" && picker.selectedFiles.length === 1) {
            const p = picker.selectedFiles[0];
            nameInput.text = p.substring(p.lastIndexOf("/") + 1);
        }
    }

    // The type filter narrows the listing; in Save it also swaps the extension.
    function applyFilter() {
        const f = picker.filterIndex >= 0 && picker.filterIndex < picker.filters.length ? picker.filters[picker.filterIndex] : null;
        mainPane.dirModel.typeFilter = f && !picker.directory ? f.patterns : [];
        if (picker.mode !== "save" || !f) return;
        const glob = f.patterns.find(p => /^\*\.[^*?\[\]]+$/.test(p));
        const name = nameInput.text;
        if (!glob || name === "") return;
        const ext = glob.substring(1);
        const dot = name.lastIndexOf(".");
        nameInput.text = (dot > 0 ? name.substring(0, dot) : name) + ext;
    }
    onFilterIndexChanged: picker.applyFilter()

    Component.onCompleted: {
        if (picker.filterIndex < 0 && picker.filters.length > 0) picker.filterIndex = 0;
        nameInput.text = picker.startName;
        const start = picker.startFolder !== "" ? picker.startFolder
                    : pickerPrefs.lastFolder !== "" && FileOps.exists(pickerPrefs.lastFolder) ? pickerPrefs.lastFolder
                    : picker.homePath;
        mainPane.go(start);
        picker.applyFilter();
        if (picker.saving) {
            nameInput.forceActiveFocus();
            // Select the name without its extension, ready to be retyped.
            const dot = nameInput.text.lastIndexOf(".");
            nameInput.select(0, dot > 0 ? dot : nameInput.text.length);
        } else {
            mainPane.forceActiveFocus();
        }
    }

    Connections {
        target: FileOps
        function onError(message) { picker.notify(message, true); }
        function onSucceeded(message) { picker.notify(message, false); }
        function onCreated(name) { mainPane.revealAfterReload(name, true); }
        function onRenamed(name) { mainPane.revealAfterReload(name, false); }
    }

    // --- keyboard ----------------------------------------------------------

    function typing() {
        const f = picker.activeFocusItem;
        return f instanceof TextInput || f instanceof TextEdit;
    }
    Shortcut { sequence: "Escape"; onActivated: if (overwriteBar.visible) overwriteBar.target = ""; else if (!picker.searching) picker.finish(false, []) }
    Shortcut { sequences: [StandardKey.Back, "Alt+Left"]; onActivated: mainPane.goBack() }
    Shortcut { sequences: [StandardKey.Forward, "Alt+Right"]; onActivated: mainPane.goForward() }
    Shortcut { sequence: "Alt+Up"; onActivated: mainPane.goUp() }
    Shortcut { sequence: "Backspace"; onActivated: if (!picker.typing()) mainPane.goUp() }
    Shortcut { sequence: "Ctrl+H"; onActivated: mainPane.dirModel.showHidden = !mainPane.dirModel.showHidden }
    Shortcut { sequence: "Ctrl+L"; onActivated: breadcrumb.beginEdit() }
    Shortcut { sequence: "Ctrl+F"; onActivated: breadcrumb.focusSearch() }
    Shortcut { sequence: StandardKey.SelectAll; onActivated: if (!picker.typing() && picker.multiple) mainPane.fileView.selectAll() }
    Shortcut { sequence: "Ctrl+Shift+N"; onActivated: if (picker.inRealFolder) FileOps.createDocument(picker.currentPath, FileOps.uniqueName(picker.currentPath, qsTr("New folder")), "folder") }
    Shortcut { sequence: "F2"; onActivated: if (!picker.typing() && picker.selectedPaths.length === 1) mainPane.fileView.renamingPath = picker.selectedPaths[0] }
    Shortcut { sequence: "F5"; onActivated: mainPane.dirModel.reload() }

    // --- layout ------------------------------------------------------------

    Breadcrumb {
        id: breadcrumb
        anchors.top: parent.top
        width: parent.width
        currentPath: picker.currentPath
        onStartPage: picker.onStartPage
        canGoBack: mainPane.canGoBack
        canGoForward: mainPane.canGoForward
        canGoUp: mainPane.canGoUp
        onNavigate: path => picker.go(path)
        onBack: mainPane.goBack()
        onForward: mainPane.goForward()
        onUp: mainPane.goUp()
        onRefresh: mainPane.dirModel.reload()
        onSearchTextChanged: SearchIndex.query = breadcrumb.searchText
        onAddressCopied: picker.notify(qsTr("Location copied"), false)
        onPathError: path => picker.notify(qsTr("“%1” does not exist").arg(path), true)
    }

    Rectangle {
        id: topRule
        anchors.top: breadcrumb.bottom
        width: parent.width
        height: 1
        color: Theme.outlineVariant
        opacity: 0.5
    }

    Row {
        anchors.top: topRule.bottom
        anchors.bottom: footer.top
        width: parent.width

        Sidebar {
            id: sidebar
            width: pickerPrefs.sidebarWidth
            height: parent.height
            currentPath: picker.currentPath
            onStartPage: picker.onStartPage
            onNavigate: path => picker.go(path)
            onNotify: (message, isError) => picker.notify(message, isError)
        }

        SplitHandle {
            height: parent.height
            minimum: 160
            maximum: 360
            direction: -1
            value: pickerPrefs.sidebarWidth
            onValueChanged: pickerPrefs.sidebarWidth = value
        }

        Item {
            width: parent.width - pickerPrefs.sidebarWidth - 1
            height: parent.height

            Pane {
                id: mainPane
                anchors.fill: parent
                visible: !picker.searching
                prefs: picker.viewPrefs
                viewMode: pickerPrefs.viewMode
                active: true
                // Double-click / Enter on a file answers the dialog.
                fileActivator: path => {
                    if (picker.mode === "open" && !picker.directory) picker.finish(true, [path]);
                    else if (picker.mode === "save") { nameInput.text = path.substring(path.lastIndexOf("/") + 1); picker.accept(); }
                }
                onNotify: (message, isError) => picker.notify(message, isError)
                onRequestPin: path => { sidebar.pin(path); picker.notify(qsTr("Pinned to Quick access"), false); }
                onRequestProperties: path => propertiesDialog.openFor(path)
                onRequestNew: newMenu.popup()
                onRequestViewMenu: viewMenu.popup()
                onRequestMedia: (path, paths) => mediaViewer.openFor(path, paths)
                onRequestMode: mode => pickerPrefs.viewMode = mode
                onRequestBatchRename: paths => picker.notify(qsTr("Rename them one at a time here, or in File Manager."), false)
                onRequestCompress: (paths, folder) => picker.notify(qsTr("Compress them in File Manager."), false)
                onOpenInNewTab: path => picker.go(path)
            }

            SearchResults {
                anchors.fill: parent
                visible: picker.searching
                onNavigate: path => picker.go(path)
                onNotify: (message, isError) => picker.notify(message, isError)
                onRevealRequested: (folder, name) => {
                    breadcrumb.clearSearch();
                    mainPane.reveal(folder.startsWith("~") ? folder.replace("~", picker.homePath) : folder, name);
                }
            }
        }
    }

    // --- footer: Explorer's dialog bottom ------------------------------------

    Rectangle {
        id: footer
        anchors.bottom: parent.bottom
        width: parent.width
        height: footerColumn.implicitHeight + 28
        color: Theme.surfaceContainer

        Rectangle {
            anchors.top: parent.top
            width: parent.width
            height: 1
            color: Theme.outlineVariant
            opacity: 0.5
        }

        Column {
            id: footerColumn
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.margins: 16
            anchors.verticalCenter: parent.verticalCenter
            spacing: 10

            // Replace an existing file? Asked in place, never in another window.
            Rectangle {
                id: overwriteBar
                property string target: ""
                width: parent.width
                height: 44
                radius: 10
                visible: overwriteBar.target !== ""
                color: Theme.errorContainer

                Sym {
                    id: warnIcon
                    anchors.left: parent.left
                    anchors.leftMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                    text: "warning"
                    size: 18
                    color: Theme.onErrorContainer
                }
                Text {
                    anchors.left: warnIcon.right
                    anchors.leftMargin: 10
                    anchors.right: overwriteButtons.left
                    anchors.rightMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    text: qsTr("“%1” already exists. Replace it?").arg(overwriteBar.target.substring(overwriteBar.target.lastIndexOf("/") + 1))
                    elide: Text.ElideMiddle
                    font.family: "Google Sans Flex"
                    font.pixelSize: 13
                    color: Theme.onErrorContainer
                }
                Row {
                    id: overwriteButtons
                    anchors.right: parent.right
                    anchors.rightMargin: 6
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 6
                    ToolButton { label: qsTr("No"); onClicked: overwriteBar.target = "" }
                    ToolButton { label: qsTr("Replace"); danger: true; onClicked: picker.finish(true, [overwriteBar.target]) }
                }
            }

            // Name + file type.
            Row {
                width: parent.width
                spacing: 10
                visible: picker.mode === "save" || picker.filters.length > 0

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: picker.mode === "save"
                    text: qsTr("File name")
                    font.family: "Google Sans Flex"
                    font.pixelSize: 13
                    color: Theme.onSurfaceVariant
                }

                Rectangle {
                    id: nameBox
                    visible: picker.mode === "save"
                    width: parent.width - x - (typeButton.visible ? typeButton.width + 10 : 0)
                    height: 40
                    radius: 10
                    color: Theme.surfaceContainerLowest
                    border.width: nameInput.activeFocus ? 2 : 1
                    border.color: nameInput.activeFocus ? Theme.primary : Theme.outlineVariant

                    TextInput {
                        id: nameInput
                        anchors.fill: parent
                        anchors.leftMargin: 12
                        anchors.rightMargin: 12
                        verticalAlignment: TextInput.AlignVCenter
                        font.family: "Google Sans Flex"
                        font.pixelSize: 14
                        color: Theme.onSurface
                        selectionColor: Theme.primary
                        selectedTextColor: Theme.onPrimary
                        selectByMouse: true
                        clip: true
                        onTextEdited: overwriteBar.target = ""
                        Keys.onReturnPressed: picker.accept()
                        Keys.onEnterPressed: picker.accept()
                    }
                }

                Item {
                    visible: picker.mode !== "save"
                    width: parent.width - (typeButton.visible ? typeButton.width + 10 : 0)
                    height: 1
                }

                Chip {
                    id: typeButton
                    anchors.verticalCenter: parent.verticalCenter
                    visible: picker.filters.length > 0 && !picker.directory
                    implicitHeight: 40
                    symbol: "filter_alt"
                    showChevron: true
                    label: picker.filterIndex >= 0 && picker.filterIndex < picker.filters.length
                           ? picker.filters[picker.filterIndex].name : qsTr("All files")
                    onClicked: typeMenu.popup(typeButton, 0, -typeMenu.implicitHeight - 4)
                }
            }

            // Choices the application asked for (encoding, "open read-only"…).
            Flow {
                width: parent.width
                spacing: 14
                visible: choicesRepeater.count > 0

                Repeater {
                    id: choicesRepeater
                    model: picker.choices

                    delegate: Item {
                        id: choice
                        required property var modelData
                        readonly property string choiceId: choice.modelData.id
                        readonly property bool boolean: !choice.modelData.options || choice.modelData.options.length === 0
                        property string value: choice.modelData.value !== "" ? choice.modelData.value
                                              : (choice.boolean ? "false" : choice.modelData.options[0].id)
                        width: choiceRow.implicitWidth
                        height: 34

                        Row {
                            id: choiceRow
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 8

                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: choice.boolean
                                width: 18
                                height: 18
                                radius: 5
                                color: choice.value === "true" ? Theme.primary : "transparent"
                                border.width: choice.value === "true" ? 0 : 2
                                border.color: Theme.outline
                                Sym {
                                    anchors.centerIn: parent
                                    visible: choice.value === "true"
                                    text: "check"
                                    size: 13
                                    color: Theme.onPrimary
                                }
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: choice.modelData.label
                                font.family: "Google Sans Flex"
                                font.pixelSize: 13
                                color: Theme.onSurface
                            }
                            Chip {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: !choice.boolean
                                showChevron: true
                                label: {
                                    const opts = choice.modelData.options || [];
                                    const o = opts.find(x => x.id === choice.value);
                                    return o ? o.label : choice.value;
                                }
                                onClicked: {
                                    choiceMenu.target = choice;
                                    choiceMenu.popup(this, 0, height + 4);
                                }
                            }
                        }
                        MouseArea {
                            anchors.fill: parent
                            enabled: choice.boolean
                            cursorShape: Qt.PointingHandCursor
                            onClicked: choice.value = choice.value === "true" ? "false" : "true"
                        }
                    }
                }
            }

            // Where it goes + the two buttons.
            Item {
                width: parent.width
                height: 40

                Row {
                    anchors.left: parent.left
                    anchors.right: buttons.left
                    anchors.rightMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 8

                    Sym {
                        anchors.verticalCenter: parent.verticalCenter
                        text: picker.mode === "open" && !picker.directory ? "description" : "folder"
                        size: 16
                        color: Theme.onSurfaceVariant
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - 30
                        elide: Text.ElideMiddle
                        font.family: "Google Sans Flex"
                        font.pixelSize: 12
                        color: Theme.onSurfaceVariant
                        text: {
                            if (picker.mode === "open" && !picker.directory) {
                                const n = picker.selectedFiles.length;
                                if (n === 0) return picker.multiple ? qsTr("Select one or more files") : qsTr("Select a file");
                                if (n === 1) { const p = picker.selectedFiles[0]; return p.substring(p.lastIndexOf("/") + 1); }
                                return qsTr("%1 files selected").arg(n);
                            }
                            if (!picker.inRealFolder) return qsTr("Choose a folder");
                            return picker.selectedDirs.length === 1 && picker.mode !== "save" ? picker.selectedDirs[0] : picker.currentPath;
                        }
                    }
                }

                Row {
                    id: buttons
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 8

                    ToolButton {
                        label: qsTr("Cancel")
                        implicitHeight: 40
                        onClicked: picker.finish(false, [])
                    }

                    Rectangle {
                        width: Math.max(120, acceptText.implicitWidth + 36)
                        height: 40
                        radius: 20
                        opacity: picker.canAccept ? 1 : 0.45
                        color: acceptMouse.pressed ? Theme.primaryContainer : Theme.primary
                        Behavior on opacity { NumberAnimation { duration: 120 } }

                        Text {
                            id: acceptText
                            anchors.centerIn: parent
                            text: picker.acceptLabel !== "" ? picker.acceptLabel.replace("_", "")
                                : picker.mode === "save" ? qsTr("Save")
                                : picker.mode === "saveFiles" || picker.directory ? qsTr("Select folder")
                                : qsTr("Open")
                            font.family: "Google Sans Flex"
                            font.pixelSize: 13
                            font.weight: Font.DemiBold
                            color: acceptMouse.pressed ? Theme.onPrimaryContainer : Theme.onPrimary
                        }
                        MouseArea {
                            id: acceptMouse
                            anchors.fill: parent
                            enabled: picker.canAccept
                            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: picker.accept()
                        }
                    }
                }
            }
        }
    }

    // --- menus and dialogs -------------------------------------------------

    Menu {
        id: typeMenu
        background: MenuSurface { implicitWidth: 300 }
        Repeater {
            model: picker.filters
            delegate: MenuEntry {
                required property var modelData
                required property int index
                text: modelData.name
                checkable2: true
                checked2: picker.filterIndex === index
                onTriggered: picker.filterIndex = index
            }
        }
    }

    Menu {
        id: choiceMenu
        property Item target: null
        background: MenuSurface { implicitWidth: 220 }
        Repeater {
            model: choiceMenu.target ? choiceMenu.target.modelData.options : []
            delegate: MenuEntry {
                required property var modelData
                text: modelData.label
                checkable2: true
                checked2: choiceMenu.target !== null && choiceMenu.target.value === modelData.id
                onTriggered: choiceMenu.target.value = modelData.id
            }
        }
    }

    NewMenu {
        id: newMenu
        currentFolder: picker.currentPath
        onCreated: (kindId, suggestedName) => FileOps.createDocument(picker.currentPath, FileOps.uniqueName(picker.currentPath, suggestedName), kindId)
    }

    ViewMenu {
        id: viewMenu
        mode: pickerPrefs.viewMode
        dirModel: mainPane.dirModel
        detailsVisible: false
        onModeSelected: mode => pickerPrefs.viewMode = mode
    }

    Lazy { id: mediaViewer; file: "MediaViewer.qml" }
    Lazy { id: propertiesDialog; file: "PropertiesDialog.qml" }

    Banner {
        id: banner
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: footer.top
        anchors.bottomMargin: 14
        z: 100
    }
}
