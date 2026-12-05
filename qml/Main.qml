// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
import QtCore
import QtQuick
import QtQuick.Controls
import FileManager

ApplicationWindow {
    id: window

    // The pane the address bar, command bar, details panel and shortcuts act
    // on: the active side of the current tab.
    readonly property Pane pane: {
        const page = tabsRepeater.count > 0 && window.currentTab < tabsRepeater.count
                     ? tabsRepeater.itemAt(window.currentTab) : null;
        return page ? page.activePane : null;
    }
    readonly property DirModel dirModel: window.pane ? window.pane.dirModel : null
    readonly property FileView fileView: window.pane ? window.pane.fileView : null
    readonly property string currentPath: window.pane ? window.pane.currentPath : ""
    readonly property bool onStartPage: window.currentPath === ""
    readonly property bool searching: breadcrumb.searchText.trim().length > 0
    readonly property var selectedPaths: window.fileView ? window.fileView.selectedPaths : []

    width: 1240
    height: 780
    minimumWidth: 900
    minimumHeight: 560
    visible: true
    title: window.searching ? qsTr("Search")
         : (window.pane ? window.pane.title : qsTr("This PC")) + (window.onStartPage ? "" : " — File Manager")
    color: Theme.surface

    // Layout choices are remembered, the way a file manager is expected to.
    // Sorting and hidden files are shared by every pane: each DirModel copies
    // them in and writes its changes back (Pane.prefs).
    // What the panes get as their shared view preferences. (A pane writing
    // "prefs: prefs" bound its own property to itself: sorting never arrived.)
    readonly property QtObject viewPrefs: prefs
    Settings {
        id: prefs
        category: "view"
        property alias sidebarWidth: window.sidebarWidth
        property alias detailsWidth: window.detailsWidth
        property alias detailsVisible: window.detailsVisible
        property alias viewMode: window.viewMode
        property bool showHidden: false
        property int sortKey: DirModel.SortByName
        property bool sortAscending: true
        property bool foldersFirst: true
        property int groupKey: DirModel.GroupNone
    }

    property int sidebarWidth: 232
    property int detailsWidth: 268
    property bool detailsVisible: true
    property int viewMode: FileView.Mode.MediumIcons

    // Per-folder layouts, as Explorer remembers them: a folder switched to
    // Details stays in Details; everything else uses viewMode.
    Settings {
        id: folderViews
        category: "folderViews"
        property var modes: ({})
    }
    function modeFor(path) {
        const m = folderViews.modes[path];
        return m === undefined ? window.viewMode : m;
    }
    function setMode(mode) {
        if (!window.pane || window.onStartPage) { window.viewMode = mode; return; }
        const next = Object.assign({}, folderViews.modes);
        next[window.pane.currentPath] = mode;
        folderViews.modes = next;
    }

    // --- tabs ----------------------------------------------------------------

    ListModel { id: tabs }
    property int currentTab: 0
    // The keyboard follows the tab being shown.
    onCurrentTabChanged: Qt.callLater(() => { if (window.pane) window.pane.forceActiveFocus(); })

    function newTab(path, select) {
        tabs.append({ startPath: path || "", startSelect: select || "" });
        window.currentTab = tabs.count - 1;
    }

    function closeTab(index) {
        if (tabs.count <= 1) {
            window.close();
            return;
        }
        tabs.remove(index);
        if (window.currentTab >= tabs.count) window.currentTab = tabs.count - 1;
        else if (index < window.currentTab) window.currentTab -= 1;
    }

    function cycleTab(step) {
        window.currentTab = (window.currentTab + step + tabs.count) % tabs.count;
    }

    function go(path) {
        breadcrumb.clearSearch();
        if (window.pane) window.pane.go(path);
    }

    function notify(message, isError) { banner.show(message, isError); }

    // F2: inline for one item, the batch dialog for several (Explorer's way).
    function renameSelection() {
        const sel = window.selection();
        if (sel.length === 0 || window.dirModel.isTrash) return;
        if (sel.length === 1) window.fileView.renamingPath = sel[0];
        else batchRename.openFor(sel);
    }

    // Search results hand back "~/..." folders.
    function reveal(folder, name) {
        breadcrumb.clearSearch();
        const real = folder.startsWith("~") ? folder.replace("~", homePath) : folder;
        if (window.pane) window.pane.reveal(real, name);
    }

    readonly property string homePath: {
        const parts = String(StandardPaths.writableLocation(StandardPaths.HomeLocation));
        return parts.replace("file://", "");
    }

    // Set by Application::openWindow: where this window starts, and what to
    // select there (D-Bus ShowItems, `infinityx-filemanager --select`).
    property string initialPath: ""
    property string initialSelect: ""
    property bool initialProperties: false
    property bool restoreSession: false

    // A spare window: built hidden by the daemon on the start page, then pointed
    // at its real destination by start() the moment it is asked for.
    property bool deferred: false
    // Tabs to reopen: folders deleted since (or on a disk that is not mounted
    // now) are dropped instead of greeting the user with "does not exist".
    function savedTabs() {
        return (session.tabPaths || []).map(String)
            .filter(p => !PhoneLink.contains(p) && (p === "" || !p.startsWith("/") || FileOps.isDirectory(p)));
    }
    function start(path, select, properties, restore) {
        const saved = restore ? window.savedTabs() : [];
        const first = saved.length > 0 ? saved[0] : path;
        const p = window.pane;
        if (!p) {
            window.newTab(first, select);
        } else {
            if (select !== "") {
                p.pendingProperties = properties;
                p.reveal(first, select);
            } else if (first !== "") {
                p.go(first);
            }
            // The start page it waited on is not part of this window's history.
            p.history = [p.currentPath];
            p.historyIndex = 0;
        }
        for (let i = 1; i < saved.length; ++i) window.newTab(saved[i]);
        window.currentTab = 0;
    }

    // The open tabs, saved whenever a window closes and reopened by a plain
    // `infinityx-filemanager` (Dolphin's "remember open folders"; Explorer's restore at logon).
    Settings {
        id: session
        category: "session"
        property var tabPaths: []
    }

    onClosing: {
        const paths = [];
        for (let i = 0; i < tabsRepeater.count; ++i) {
            const page = tabsRepeater.itemAt(i);
            if (page && page.activePane) paths.push(page.activePane.currentPath);
        }
        session.tabPaths = paths;
    }

    // Development aid (see Application::openWindow): `infinityx-filemanager --test-copy "src|dest"`
    // starts a copy right away, to exercise the progress bubble.
    readonly property string testCopy: Qt.application.arguments.indexOf("--test-copy") >= 0
                                       ? Qt.application.arguments[Qt.application.arguments.indexOf("--test-copy") + 1] : ""

    readonly property string testExtract: Qt.application.arguments.indexOf("--test-extract") >= 0
                                          ? Qt.application.arguments[Qt.application.arguments.indexOf("--test-extract") + 1] : ""

    Component.onCompleted: {
        if (window.testCopy !== "") {
            const parts = window.testCopy.split("|");
            Qt.callLater(() => FileOps.copyTo([parts[0]], parts[1]));
        }
        // `infinityx-filemanager --test-send-phone file`: the "Send to phone" path, without the UI.
        const ts = Qt.application.arguments.indexOf("--test-send-phone");
        if (ts >= 0) {
            const file = Qt.application.arguments[ts + 1];
            PhoneLink.prepared.connect(downloads => FileOps.copyTo([file], downloads));
            Qt.callLater(() => PhoneLink.prepare());
        }
        // `infinityx-filemanager --test-batch-rename "pattern|undo|file1|file2…"` ("undo" or "keep"):
        // renames, then optionally undoes, without touching the UI.
        const tb = Qt.application.arguments.indexOf("--test-batch-rename");
        if (tb >= 0) {
            const parts = Qt.application.arguments[tb + 1].split("|");
            Qt.callLater(() => {
                FileOps.batchRename(parts.slice(2), parts[0], 1, true);
                if (parts[1] === "undo") FileOps.undo();
            });
        }
        // `infinityx-filemanager --test-new-folder "folder|name|newName|enter"`: opens the folder, creates
        // a folder the way Ctrl+Shift+N does, renames it the way the inline field does
        // ("enter" also opens it meanwhile) and closes. A crash shows as an abnormal exit.
        const tn = Qt.application.arguments.indexOf("--test-new-folder");
        if (tn >= 0) {
            const parts = Qt.application.arguments[tn + 1].split("|");
            testNewFolderTimer.parts = parts;
            testNewFolderTimer.start();
        }
        // `infinityx-filemanager --test-open file`: the double-click path (FileOps.openPath), for the launch checks.
        const to = Qt.application.arguments.indexOf("--test-open");
        if (to >= 0) {
            const file = Qt.application.arguments[to + 1];
            FileOps.error.connect(message => console.log("test-open error: " + message));
            Qt.callLater(() => FileOps.openPath(file));
        }
        // `infinityx-filemanager --test-dropzone "urls|path1|path2…"` stages the files the way a drop of
        // file:// URLs does ("paths" for plain paths); the tray lands in dropzone.json.
        const td = Qt.application.arguments.indexOf("--test-dropzone");
        if (td >= 0) {
            const parts = Qt.application.arguments[td + 1].split("|");
            const items0 = parts.slice(1);
            if (parts[0] === "drop") {
                // A real drop on the tray, after the first layout pass.
                testDropTimer.uris = items0.map(p => p.indexOf("://") > 0 ? p : "file://" + p.split("/").map(encodeURIComponent).join("/")).join("\r\n");
                testDropTimer.start();
            }
            Qt.callLater(() => {
                const items = parts.slice(1);
                if (parts[0] === "drop") return;
                if (parts[0] === "urls") Dropzone.addUrls(items.map(p => Qt.url("file://" + p.split("/").map(encodeURIComponent).join("/"))));
                else Dropzone.add(items);
            });
        }
        if (window.testExtract !== "") {
            const parts = window.testExtract.split("|");
            Qt.callLater(() => Archiver.extract(parts[0], parts[1], "", true));
        }
        if (window.deferred) {
            window.newTab("");
            return;
        }
        const saved = window.restoreSession ? window.savedTabs() : [];
        if (saved.length > 0) {
            for (const p of saved) window.newTab(String(p));
            window.currentTab = 0;
        } else {
            window.newTab(window.initialPath, window.initialSelect);
        }
    }

    Timer {
        id: testDropTimer
        property string uris: ""
        interval: 1500
        onTriggered: {
            const t = sidebar.dropzonePanel.dropTarget;
            const p = t.mapToItem(null, t.width / 2, t.height / 2);
            Dropzone.simulateDrop(window, p.x, p.y, testDropTimer.uris);
        }
    }

    Timer {
        id: testNewFolderTimer
        property var parts: []
        property int step: 0
        interval: 400
        repeat: true
        onTriggered: {
            if (step === 0) {
                window.pane.go(parts[0]);
            } else if (step === 2) {
                FileOps.createDocument(parts[0], parts[1], "folder");
                // Rename at once, as the inline field does when Enter commits...
                if (parts[2]) FileOps.rename(parts[0] + "/" + parts[1], parts[2]);
                // ...and open the folder under its old name, as a second Enter or a
                // double-click on the row does while the rename is still in flight.
                if (parts[3] === "enter") window.pane.go(parts[0] + "/" + parts[1]);
            } else if (step >= 8) {
                window.close(); // standalone: the process ends; a crash shows as an abnormal exit
            }
            step++;
        }
    }

    Connections {
        target: FileOps
        function onError(message) { window.notify(message, true); }
        function onSucceeded(message) { window.notify(message, false); }
        // Select, scroll to, and immediately offer to rename what was just made.
        function onCreated(name) { if (window.pane) window.pane.revealAfterReload(name, true); }
        // Keep the renamed item selected; routing this through onCreated
        // reopened the rename field.
        function onRenamed(name) { if (window.pane) window.pane.revealAfterReload(name, false); }
    }

    Connections {
        target: Archiver
        function onError(message) { window.notify(message, true); }
        // The progress bubble shows the finished job; just refresh the view.
        function onFinished(resultPath, wasExtraction) {
            if (window.dirModel) window.dirModel.reload();
        }
    }

    // --- keyboard ----------------------------------------------------------

    // Shortcuts are window-wide, so each one checks where the keyboard really
    // is: never while a text field has focus (rename, address, search), never
    // under a dialog, menu or the media viewer, and file commands only while
    // the folder view is what is on screen — otherwise Delete would trash a
    // selection the user can no longer see.
    function inOverlay(item) {
        for (let p = item; p; p = p.parent) {
            if (p.parent === window.Overlay.overlay) return true;
        }
        return false;
    }
    function typing() {
        const f = window.activeFocusItem;
        return f instanceof TextInput || f instanceof TextEdit;
    }
    function keysFree() { return !window.typing() && !window.inOverlay(window.activeFocusItem); }
    function fileKeys() { return window.keysFree() && !window.searching && window.fileView !== null && window.fileView.visible; }
    function selection() { return window.fileKeys() ? window.fileView.selectedPaths : []; }

    Shortcut { sequences: [StandardKey.Back, "Alt+Left"]; onActivated: if (window.keysFree()) window.pane.goBack() }
    Shortcut { sequences: [StandardKey.Forward, "Alt+Right"]; onActivated: if (window.keysFree()) window.pane.goForward() }
    Shortcut { sequence: "Alt+Up"; onActivated: if (window.keysFree()) window.pane.goUp() }
    Shortcut { sequence: "Backspace"; onActivated: if (window.keysFree()) window.pane.goUp() }
    Shortcut { sequence: StandardKey.Refresh; onActivated: if (window.keysFree()) window.dirModel.reload() }
    Shortcut { sequence: StandardKey.SelectAll; onActivated: if (window.fileKeys()) window.fileView.selectAll() }
    Shortcut { sequence: "Ctrl+C"; onActivated: if (window.selection().length > 0) FileOps.copyToClipboard(window.selection()) }
    // Not StandardKey.Cut: on Linux that also binds Shift+Del, which would
    // swallow "Delete permanently".
    Shortcut { sequence: "Ctrl+X"; onActivated: if (window.selection().length > 0) FileOps.cutToClipboard(window.selection()) }
    Shortcut { sequence: "Ctrl+V"; onActivated: if (window.fileKeys() && !window.dirModel.isTrash) FileOps.paste(window.currentPath) }
    Shortcut { sequence: "F2"; onActivated: window.renameSelection() }
    Shortcut {
        sequence: StandardKey.Delete
        onActivated: {
            // Trash view and cloud drives confirm a real delete instead.
            if (window.selection().length > 0) window.fileView.trashSelection();
        }
    }
    Shortcut { sequence: "Shift+Del"; onActivated: if (window.selection().length > 0) window.fileView.confirmDeletePermanently() }
    Shortcut { sequence: "Ctrl+H"; onActivated: if (window.fileKeys()) window.dirModel.showHidden = !window.dirModel.showHidden }
    Shortcut { sequence: "Ctrl+Shift+N"; onActivated: if (window.fileKeys() && !window.dirModel.isTrash) FileOps.createDocument(window.currentPath, FileOps.uniqueName(window.currentPath, qsTr("New folder")), "folder") }
    Shortcut { sequence: "Ctrl+F"; onActivated: if (!window.inOverlay(window.activeFocusItem)) breadcrumb.focusSearch() }
    Shortcut { sequence: "Ctrl+L"; onActivated: if (!window.inOverlay(window.activeFocusItem)) breadcrumb.beginEdit() }
    // Copy as path: the selection if there is one, else the folder itself.
    Shortcut {
        sequence: "Ctrl+Shift+C"
        onActivated: {
            if (!window.fileKeys()) return;
            if (window.fileView.selectedPaths.length > 0) {
                FileOps.copyTextToClipboard(window.fileView.selectedPaths.join("\n"));
                window.notify(qsTr("Path copied"), false);
            } else {
                breadcrumb.copyAddress();
            }
        }
    }
    Shortcut { sequence: "Ctrl+D"; onActivated: {
        const sel = window.selection();
        if (sel.length === 0) return;
        const n = Dropzone.add(sel);
        if (n > 0) window.notify(qsTr("Staged %1 item(s)").arg(n), false);
    } }
    Shortcut { sequence: "Alt+Return"; onActivated: { const sel = window.selection(); if (sel.length > 0) propertiesDialog.openFor(sel.length === 1 ? sel[0] : sel); } }
    Shortcut { sequence: StandardKey.Undo; onActivated: if (window.keysFree() && FileOps.canUndo) FileOps.undo() }
    Shortcut { sequence: "Ctrl+I"; onActivated: if (window.fileKeys()) filterBar.toggle() }

    Shortcut { sequences: [StandardKey.ZoomIn, "Ctrl+="]; onActivated: if (window.fileKeys()) window.fileView.zoom(1) }
    Shortcut { sequence: StandardKey.ZoomOut; onActivated: if (window.fileKeys()) window.fileView.zoom(-1) }

    // Tabs and split view, with Dolphin's and Explorer's keys.
    Shortcut { sequence: StandardKey.AddTab; onActivated: if (!window.inOverlay(window.activeFocusItem)) window.newTab(window.currentPath) }
    Shortcut { sequence: StandardKey.Close; onActivated: if (!window.inOverlay(window.activeFocusItem)) window.closeTab(window.currentTab) }
    Shortcut { sequences: [StandardKey.NextChild, "Ctrl+PgDown"]; onActivated: window.cycleTab(1) }
    Shortcut { sequences: [StandardKey.PreviousChild, "Ctrl+PgUp"]; onActivated: window.cycleTab(-1) }
    Shortcut { sequence: "F3"; onActivated: if (window.keysFree()) tabsRepeater.itemAt(window.currentTab).toggleSplit() }

    // --- layout ------------------------------------------------------------

    Column {
        anchors.fill: parent
        spacing: 0

        TabStrip {
            id: tabStrip
            width: parent.width
            count: tabs.count
            current: window.currentTab
            titleAt: index => {
                tabsRepeater.count; // re-evaluate once the tab's page exists
                const page = tabsRepeater.itemAt(index);
                return page && page.activePane ? page.activePane.title : "";
            }
            iconAt: index => {
                tabsRepeater.count;
                const page = tabsRepeater.itemAt(index);
                return page && page.activePane && page.activePane.onStartPage ? "computer" : "folder";
            }
            onSelected: index => window.currentTab = index
            onCloseRequested: index => window.closeTab(index)
            onNewRequested: window.newTab("")
        }

        Breadcrumb {
            id: breadcrumb
            width: parent.width
            currentPath: window.currentPath
            onStartPage: window.onStartPage
            canGoBack: window.pane !== null && window.pane.canGoBack
            canGoForward: window.pane !== null && window.pane.canGoForward
            canGoUp: window.pane !== null && window.pane.canGoUp

            onNavigate: path => window.go(path)
            onBack: window.pane.goBack()
            onForward: window.pane.goForward()
            onUp: window.pane.goUp()
            onRefresh: if (window.dirModel) window.dirModel.reload()
            onSearchTextChanged: SearchIndex.query = breadcrumb.searchText
            onAddressCopied: window.notify(qsTr("Location copied"), false)
            onPathError: path => window.notify(qsTr("“%1” does not exist").arg(path), true)
        }

        CommandBar {
            id: commandBar
            width: parent.width
            visible: !window.onStartPage && !window.searching
            currentFolder: window.currentPath
            selectionCount: window.selectedPaths.length
            selectionIsArchive: window.fileView !== null && window.fileView.selectionIsArchive
            viewMode: window.pane ? window.pane.viewMode : window.viewMode
            sortKeyValue: prefs.sortKey
            sortAscending: prefs.sortAscending
            showHidden: prefs.showHidden
            detailsVisible: window.detailsVisible

            onNewRequested: newMenu.popup(commandBar.mapToItem(null, 8, 40))
            onViewMenuRequested: {
                const a = commandBar.viewAnchor;
                if (a) viewMenu.popup(a, 0, a.height + 4); else viewMenu.popup();
            }
            onCut: FileOps.cutToClipboard(window.selectedPaths)
            onCopy: FileOps.copyToClipboard(window.selectedPaths)
            onPaste: FileOps.paste(window.currentPath)
            onRenameRequested: {
                if (window.selectedPaths.length === 1) window.fileView.renamingPath = window.selectedPaths[0];
                else batchRename.openFor(window.selectedPaths);
            }
            onTrash: window.fileView.trashSelection()
            onCompressRequested: compressDialog.openFor(window.selectedPaths, window.currentPath)
            onExtractRequested: Archiver.extract(window.selectedPaths[0], window.currentPath, "", true)
            onStageSelection: {
                const n = Dropzone.add(window.selectedPaths);
                window.notify(n > 0 ? qsTr("Staged %1 item(s)").arg(n)
                                    : qsTr("Already in the dropzone"), false);
            }
            onSortRequested: key => prefs.sortKey = key
            onSortDirectionToggled: prefs.sortAscending = !prefs.sortAscending
            foldersFirst: prefs.foldersFirst
            groupKeyValue: prefs.groupKey
            onGroupRequested: key => prefs.groupKey = key
            onFoldersFirstToggled: prefs.foldersFirst = !prefs.foldersFirst
            onHiddenToggled: prefs.showHidden = !prefs.showHidden
            onDetailsToggled: window.detailsVisible = !window.detailsVisible
            onOpenTerminal: FileOps.openTerminalAt(window.currentPath)
            onPropertiesRequested: propertiesDialog.openFor(window.currentPath)
        }

        Rectangle {
            width: parent.width
            height: 1
            color: Theme.outlineVariant
            opacity: 0.5
        }

        Row {
            width: parent.width
            height: parent.height - tabStrip.height - breadcrumb.height - statusBar.height - 1
                    - (commandBar.visible ? commandBar.height : 0)
                    - filterBar.height
            spacing: 0

            Sidebar {
                id: sidebar
                width: window.sidebarWidth
                height: parent.height
                currentPath: window.currentPath
                onStartPage: window.onStartPage
                onNavigate: path => window.go(path)
                onNotify: (message, isError) => window.notify(message, isError)
            }

            SplitHandle {
                height: parent.height
                minimum: 180
                maximum: 420
                direction: -1
                value: window.sidebarWidth
                onValueChanged: window.sidebarWidth = value
            }

            // Content: one page per tab (one pane, or two in split view), with
            // search results laid over whichever is showing.
            Item {
                id: content
                width: parent.width - window.sidebarWidth - 1
                       - (rightPane.visible ? window.detailsWidth + 1 : 0)
                height: parent.height

                Repeater {
                    id: tabsRepeater
                    model: tabs

                    delegate: Item {
                        id: page

                        required property int index
                        required property string startPath
                        required property string startSelect

                        property bool split: false
                        property bool rightActive: false
                        // Left side's share of the width, kept as a ratio so a
                        // window resize keeps the split where the user put it.
                        property real ratio: 0.5
                        readonly property Pane activePane: page.split && page.rightActive && rightLoader.item
                                                           ? rightLoader.item : leftPane

                        function toggleSplit() {
                            if (page.split) {
                                // Closing keeps the side being worked in, like Dolphin.
                                if (page.rightActive && rightLoader.item) leftPane.go(rightLoader.item.currentPath);
                                page.rightActive = false;
                                page.split = false;
                            } else {
                                page.split = true;
                            }
                        }

                        anchors.fill: parent
                        visible: page.index === window.currentTab && !window.searching

                        Pane {
                            id: leftPane
                            width: page.split ? Math.round((parent.width - 6) * page.ratio) : parent.width
                            height: parent.height
                            viewMode: window.modeFor(leftPane.currentPath)
                            prefs: window.viewPrefs
                            // Only real folders on the other side are targets.
                            otherSidePath: page.split && rightLoader.item && rightLoader.item.currentPath.startsWith("/")
                                           ? rightLoader.item.currentPath : ""
                            active: page.activePane === leftPane
                            showActiveFrame: page.split
                            onActivated: page.rightActive = false
                            onNotify: (message, isError) => window.notify(message, isError)
                            onRequestPin: path => { sidebar.pin(path); window.notify(qsTr("Pinned to Quick access"), false); }
                            onRequestProperties: path => propertiesDialog.openFor(path)
                            onRequestNew: newMenu.popup()
                            onRequestCompress: (paths, folder) => compressDialog.openFor(paths, folder)
                            onRequestViewMenu: viewMenu.popup()
                            onRequestMedia: (path, paths) => mediaViewer.openFor(path, paths)
                            onOpenInNewTab: path => window.newTab(path)
                            onRequestBatchRename: paths => batchRename.openFor(paths)
                            onRequestMode: mode => window.setMode(mode)

                            Component.onCompleted: {
                                if (page.startSelect !== "") {
                                    leftPane.pendingProperties = window.initialProperties && page.index === 0;
                                    leftPane.reveal(page.startPath, page.startSelect);
                                } else if (page.startPath !== "") {
                                    leftPane.go(page.startPath);
                                }
                            }
                        }

                        SplitHandle {
                            x: leftPane.width + 3
                            height: parent.height
                            visible: page.split
                            minimum: 220
                            maximum: Math.max(220, page.width - 220)
                            direction: -1
                            value: leftPane.width
                            // SplitHandle works in pixels; keep the split as a ratio.
                            onValueChanged: if (page.width > 0) page.ratio = value / (page.width - 6)
                        }

                        Loader {
                            id: rightLoader
                            x: leftPane.width + 6
                            width: parent.width - leftPane.width - 6
                            height: parent.height
                            active: page.split
                            sourceComponent: Pane {
                                id: rightPaneItem
                                viewMode: window.modeFor(rightPaneItem.currentPath)
                                prefs: window.viewPrefs
                                otherSidePath: leftPane.currentPath.startsWith("/") ? leftPane.currentPath : ""
                                active: page.activePane === rightPaneItem
                                showActiveFrame: true
                                onActivated: page.rightActive = true
                                onNotify: (message, isError) => window.notify(message, isError)
                                onRequestPin: path => { sidebar.pin(path); window.notify(qsTr("Pinned to Quick access"), false); }
                                onRequestProperties: path => propertiesDialog.openFor(path)
                                onRequestNew: newMenu.popup()
                                onRequestCompress: (paths, folder) => compressDialog.openFor(paths, folder)
                                onRequestViewMenu: viewMenu.popup()
                                onRequestMedia: (path, paths) => mediaViewer.openFor(path, paths)
                                onOpenInNewTab: path => window.newTab(path)
                                onRequestBatchRename: paths => batchRename.openFor(paths)
                                onRequestMode: mode => window.setMode(mode)
                            }
                            // The new side opens where the old one is, and takes over.
                            onLoaded: {
                                item.go(leftPane.currentPath);
                                page.rightActive = true;
                                item.forceActiveFocus();
                            }
                        }
                    }
                }

                SearchResults {
                    anchors.fill: parent
                    visible: window.searching
                    onNavigate: path => window.go(path)
                    onNotify: (message, isError) => window.notify(message, isError)
                    onRevealRequested: (folder, name) => window.reveal(folder, name)
                }
            }

            SplitHandle {
                height: parent.height
                visible: rightPane.visible
                minimum: 200
                maximum: 480
                direction: 1
                value: window.detailsWidth
                onValueChanged: window.detailsWidth = value
            }

            DetailsPanel {
                id: rightPane
                width: window.detailsWidth
                height: parent.height
                visible: window.detailsVisible && !window.onStartPage && !window.searching
                dirModel: window.dirModel
                selectedPaths: window.selectedPaths
                onRequestMedia: path => mediaViewer.openFor(path, window.fileView.mediaPaths())
            }
        }

        // Ctrl+I: filter the current listing as you type. DirModel has always
        // supported this; there was just no way to reach it.
        Rectangle {
            id: filterBar
            width: parent.width
            height: expanded ? 40 : 0
            visible: height > 0
            clip: true
            color: Theme.surfaceContainer

            property bool expanded: false
            function toggle() {
                expanded = !expanded;
                if (expanded) filterInput.forceActiveFocus();
                else { filterInput.text = ""; window.dirModel.filterText = ""; window.fileView.forceActiveFocus(); }
            }

            Behavior on height { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }

            Row {
                anchors.left: parent.left
                anchors.leftMargin: 13
                anchors.right: parent.right
                anchors.rightMargin: 8
                anchors.verticalCenter: parent.verticalCenter
                spacing: 9

                Sym {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "filter_alt"
                    size: 17
                    color: Theme.primary
                }

                TextInput {
                    id: filterInput
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - 120
                    font.family: "Google Sans Flex"
                    font.pixelSize: 13
                    color: Theme.onSurface
                    selectionColor: Theme.primary
                    selectedTextColor: Theme.onPrimary
                    clip: true
                    onTextChanged: if (window.dirModel) window.dirModel.filterText = text
                    Keys.onEscapePressed: filterBar.toggle()

                    Text {
                        anchors.fill: parent
                        visible: filterInput.text === ""
                        text: qsTr("Filter this folder… (Esc to close)")
                        font: filterInput.font
                        color: Theme.onSurfaceVariant
                        opacity: 0.6
                        verticalAlignment: Text.AlignVCenter
                    }
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: filterInput.text !== ""
                    text: qsTr("%1 match(es)").arg(window.dirModel ? window.dirModel.count : 0)
                    font.family: "Google Sans Flex"
                    font.pixelSize: 11
                    color: Theme.onSurfaceVariant
                }
            }
        }

        Rectangle {
            id: statusBar
            width: parent.width
            height: 28
            color: Theme.surfaceContainer

            Rectangle {
                anchors.top: parent.top
                width: parent.width
                height: 1
                color: Theme.outlineVariant
                opacity: 0.45
            }

            Row {
                anchors.left: parent.left
                anchors.leftMargin: 13
                anchors.verticalCenter: parent.verticalCenter
                spacing: 8

                Sym {
                    anchors.verticalCenter: parent.verticalCenter
                    text: window.selectedPaths.length > 0 ? "check_circle" : "folder_open"
                    size: 15
                    color: window.selectedPaths.length > 0 ? Theme.primary : Theme.onSurfaceVariant
                    Behavior on color { ColorAnimation { duration: 130 } }
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: {
                        if (window.searching) return qsTr("%1 search result(s)").arg(SearchIndex.count);
                        if (window.onStartPage) return qsTr("%1 drive(s)").arg(window.pane ? window.pane.thisPC.driveCount : 0);
                        if (window.selectedPaths.length > 0)
                            return qsTr("%1 selected · %2 item(s)").arg(window.selectedPaths.length).arg(window.dirModel.count);
                        return qsTr("%1 item(s)").arg(window.dirModel.count);
                    }
                    font.family: "Google Sans Flex"
                    font.pixelSize: 11
                    font.weight: window.selectedPaths.length > 0 ? Font.DemiBold : Font.Normal
                    color: window.selectedPaths.length > 0 ? Theme.primary : Theme.onSurfaceVariant
                    Behavior on color { ColorAnimation { duration: 130 } }
                }
            }

            Text {
                anchors.right: parent.right
                anchors.rightMargin: 13
                anchors.verticalCenter: parent.verticalCenter
                visible: !window.onStartPage && !window.searching
                text: window.selectedPaths.length > 1
                    ? qsTr("Ctrl-click to add/remove · Shift-click for a range")
                    : qsTr("Ctrl+A selects everything")
                font.family: "Google Sans Flex"
                font.pixelSize: 10
                color: Theme.onSurfaceVariant
                opacity: 0.72

                Behavior on opacity { NumberAnimation { duration: 120 } }
            }
        }
    }

    // --- menus and dialogs -------------------------------------------------

    NewMenu {
        id: newMenu
        currentFolder: window.currentPath
        onCreated: (kindId, suggestedName) => {
            const name = FileOps.uniqueName(window.currentPath, suggestedName);
            FileOps.createDocument(window.currentPath, name, kindId);
        }
    }

    ViewMenu {
        id: viewMenu
        mode: window.pane ? window.pane.viewMode : window.viewMode
        dirModel: window.dirModel
        detailsVisible: window.detailsVisible
        onModeSelected: mode => window.setMode(mode)
        onDetailsToggled: window.detailsVisible = !window.detailsVisible
    }

    Lazy { id: mediaViewer; file: "MediaViewer.qml" }
    Lazy { id: batchRename; file: "BatchRenameDialog.qml" }
    Lazy { id: compressDialog; file: "CompressDialog.qml" }
    Lazy { id: propertiesDialog; file: "PropertiesDialog.qml" }

    Banner {
        id: banner
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: statusBar.height + 14
        z: 100
    }

    // Copy / move / compress / extract progress and errors: a bubble in the
    // corner that grows into a card (ProgressBubble).
    ProgressBubble {
        id: progressBubble
        anchors.right: parent.right
        anchors.rightMargin: 18 + (rightPane.visible ? window.detailsWidth : 0)
        anchors.bottom: parent.bottom
        anchors.bottomMargin: statusBar.height + 14
        z: 99
    }
}
