// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
import QtQuick
import FileManager

/*
 * One browsing location: its folder model, back/forward history, selection
 * and view. A tab holds one pane, or two side by side in split view (F3);
 * the window's chrome — address bar, command bar, details — always follows
 * whichever pane was used last.
 */
FocusScope {
    id: pane

    // "" means the This PC landing page rather than any folder.
    property string currentPath: ""
    property var history: [""]
    property int historyIndex: 0
    readonly property bool onStartPage: pane.currentPath === ""
    readonly property bool canGoBack: pane.historyIndex > 0
    readonly property bool canGoForward: pane.historyIndex < pane.history.length - 1
    readonly property bool canGoUp: !pane.onStartPage && pane.currentPath !== "/"
                                    && !/^[a-z][a-z0-9+.-]*:\/*$/i.test(pane.currentPath)

    property bool active: false
    property bool showActiveFrame: false
    property int viewMode: FileView.Mode.MediumIcons
    property string otherSidePath: ""
    property var fileActivator: null

    readonly property alias dirModel: model
    readonly property alias fileView: view
    readonly property alias thisPC: start

    // What the title, tab label and status bar show for this pane.
    readonly property string title: pane.onStartPage ? qsTr("This PC")
        : PhoneLink.contains(pane.currentPath) && PhoneLink.displayPath(pane.currentPath).replace(/\/+$/, "") === "" ? qsTr("Phone")
        : model.folderName

    signal activated()
    signal notify(string message, bool isError)
    signal requestPin(string path)
    signal requestProperties(var paths)
    signal requestNew()
    signal requestCompress(var paths, string folder)
    signal requestViewMenu()
    signal requestMedia(string path, var paths)
    signal openInNewTab(string path)
    signal requestBatchRename(var paths)
    signal requestMode(int mode)

    // Shared view preferences (the window's Settings): copied in at start and
    // whenever another pane changes them, written back when this one does.
    property QtObject prefs: null

    DirModel {
        id: model
        showHidden: false
    }

    Component.onCompleted: pane.pullPrefs()

    // While copying in, the model's own change signals must not write the
    // half-updated state back (sortKey lands before sortAscending does).
    property bool pulling: false

    function pullPrefs() {
        if (!pane.prefs) return;
        pane.pulling = true;
        model.showHidden = pane.prefs.showHidden;
        model.sortKey = pane.prefs.sortKey;
        model.sortAscending = pane.prefs.sortAscending;
        model.foldersFirst = pane.prefs.foldersFirst;
        if (pane.prefs.groupKey !== undefined) model.groupKey = pane.prefs.groupKey;
        pane.pulling = false;
    }

    Connections {
        target: pane.prefs
        ignoreUnknownSignals: true
        function onShowHiddenChanged() { pane.pullPrefs(); }
        function onSortKeyChanged() { pane.pullPrefs(); }
        function onSortAscendingChanged() { pane.pullPrefs(); }
        function onFoldersFirstChanged() { pane.pullPrefs(); }
        function onGroupKeyChanged() { pane.pullPrefs(); }
    }

    Connections {
        target: model
        function onShowHiddenChanged() { if (pane.prefs && !pane.pulling) pane.prefs.showHidden = model.showHidden; }
        function onSortChanged() {
            if (!pane.prefs || pane.pulling) return;
            pane.prefs.sortKey = model.sortKey;
            pane.prefs.sortAscending = model.sortAscending;
            pane.prefs.foldersFirst = model.foldersFirst;
            if (pane.prefs.groupKey !== undefined) pane.prefs.groupKey = model.groupKey;
        }
    }

    // --- navigation --------------------------------------------------------

    function go(path) {
        if (path === "") view.clearSelection();
        if (path === pane.currentPath) return;

        // A new destination truncates whatever was ahead in the history.
        const trimmed = pane.history.slice(0, pane.historyIndex + 1);
        trimmed.push(path);
        pane.history = trimmed;
        pane.historyIndex = trimmed.length - 1;
        pane.currentPath = path;
        if (path !== "") model.folder = path;
    }

    function jumpTo(index) {
        pane.historyIndex = index;
        pane.currentPath = pane.history[index];
        if (pane.currentPath !== "") model.folder = pane.currentPath;
    }

    function goBack() { if (pane.canGoBack) pane.jumpTo(pane.historyIndex - 1); }
    function goForward() { if (pane.canGoForward) pane.jumpTo(pane.historyIndex + 1); }

    function goUp() {
        if (!pane.canGoUp) return;
        // trash:/a/b -> trash:/a; trash:/a -> trash:/ (never "trash:" or "/trash:")
        const scheme = pane.currentPath.match(/^([a-z][a-z0-9+.-]*:\/*)(.*)$/i);
        if (scheme && !pane.currentPath.startsWith("/")) {
            const rest = scheme[2].replace(/\/+$/, "");
            const cut = rest.lastIndexOf("/");
            pane.go(scheme[1] + (cut > 0 ? rest.substring(0, cut) : ""));
            return;
        }
        const parent = pane.currentPath.substring(0, pane.currentPath.lastIndexOf("/"));
        pane.go(parent === "" ? "/" : parent);
    }

    // Opens a folder and selects one item inside it.
    property string pendingReveal: ""
    property bool pendingRenameAfterReveal: false
    property bool pendingProperties: false

    function reveal(folder, name) {
        if (folder === pane.currentPath) {
            // Already there: go() would return early and the pending name
            // would sit around to fire on some future unrelated load.
            pane.applyReveal(name);
            return;
        }
        pane.go(folder);
        pane.pendingReveal = name;
    }

    // Select AND scroll — a reveal into a 400-file folder used to select
    // something three screens below the fold with no visible feedback.
    function applyReveal(name) {
        const i = model.indexOfName(name);
        if (i < 0) return;
        view.selectOnly(model.data(model.index(i, 0), DirModel.PathRole), i);
        view.positionAtCurrent();
        view.forceActiveFocus();
    }

    // Select, scroll to, and (for new items) immediately offer to rename.
    function revealAfterReload(name, rename) {
        pane.pendingReveal = name;
        pane.pendingRenameAfterReveal = rename;
        model.reload();
    }

    Connections {
        target: model
        function onLoadingChanged() {
            if (model.loading || pane.pendingReveal === "") return;
            pane.applyReveal(pane.pendingReveal);
            pane.pendingReveal = "";
            if (pane.pendingProperties) {
                pane.pendingProperties = false;
                if (view.selectedPaths.length === 1) pane.requestProperties(view.selectedPaths[0]);
            }
            if (pane.pendingRenameAfterReveal) {
                pane.pendingRenameAfterReveal = false;
                if (view.selectedPaths.length === 1) view.renamingPath = view.selectedPaths[0];
            }
        }
    }

    // Any press inside makes this the pane the window's chrome follows.
    // Passive, so clicks still reach the views underneath.
    PointHandler {
        acceptedButtons: Qt.AllButtons
        onActiveChanged: if (active) pane.activated()
    }
    onActiveFocusChanged: if (activeFocus) pane.activated()

    ThisPC {
        id: start
        anchors.fill: parent
        visible: pane.onStartPage
        onNavigate: path => pane.go(path)
        onNotify: (message, isError) => pane.notify(message, isError)
        onRequestPin: path => pane.requestPin(path)
        onRequestProperties: path => pane.requestProperties(path)
    }

    FileView {
        id: view
        anchors.fill: parent
        visible: !pane.onStartPage
        focus: true
        dirModel: model
        mode: pane.viewMode
        otherSidePath: pane.otherSidePath
        fileActivator: pane.fileActivator
        onNavigate: path => pane.go(path)
        onNotify: (message, isError) => pane.notify(message, isError)
        onRequestNew: pane.requestNew()
        onRequestPin: path => pane.requestPin(path)
        onRequestCompress: pane.requestCompress(view.selectedPaths, pane.currentPath)
        onRequestProperties: path => pane.requestProperties(path)
        onRequestViewMenu: pane.requestViewMenu()
        onRequestMedia: (path, paths) => pane.requestMedia(path, paths)
        onRequestNewTab: path => pane.openInNewTab(path)
        onRequestBatchRename: paths => pane.requestBatchRename(paths)
        onRequestMode: mode => pane.requestMode(mode)
    }

    // In split view, a thin accent frame marks which side the toolbar acts on.
    Rectangle {
        anchors.fill: parent
        visible: pane.showActiveFrame && pane.active
        color: "transparent"
        border.width: 2
        border.color: Theme.alpha(Theme.primary, 0.55)
        radius: 4
        z: 50
    }
}
