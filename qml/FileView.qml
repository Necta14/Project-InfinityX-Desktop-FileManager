// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
pragma ComponentBehavior: Bound

import QtCore
import QtQuick
import QtQuick.Controls
import Qt.labs.qmlmodels
import FileManager

/*
 * The folder contents, in any of the layouts Explorer offers.
 *
 * Selection is tracked by path rather than by row index: the listing is live,
 * so a file appearing or vanishing in the background would otherwise silently
 * shift what is selected out from under the user.
 */
Item {
    id: root

    // Matches Explorer's View menu, in its order.
    enum Mode {
        ExtraLargeIcons,
        LargeIcons,
        MediumIcons,
        SmallIcons,
        List,
        Details,
        Tiles,
        Content
    }

    property DirModel dirModel
    property int mode: FileView.Mode.MediumIcons

    // Ctrl+wheel / Ctrl+= / Ctrl+-: step through the layouts in Explorer's
    // order, largest icons to Details. The owner decides what mode becomes.
    signal requestMode(int mode)
    function zoom(step) {
        const order = [FileView.Mode.ExtraLargeIcons, FileView.Mode.LargeIcons, FileView.Mode.MediumIcons,
                       FileView.Mode.SmallIcons, FileView.Mode.List, FileView.Mode.Details];
        let i = order.indexOf(root.mode);
        if (i < 0) i = 2;
        const next = Math.max(0, Math.min(order.length - 1, i - step));
        if (order[next] !== root.mode) root.requestMode(order[next]);
    }

    // Lives inside each view: a Flickable takes wheel events before anything
    // behind it, so a handler on this root item would never see Ctrl+wheel.
    component CtrlZoom: WheelHandler {
        acceptedModifiers: Qt.ControlModifier
        onWheel: event => {
            if (event.angleDelta.y !== 0) root.zoom(event.angleDelta.y > 0 ? 1 : -1);
        }
    }

    // --- cloud sync badges (rclone / Google Drive), like OneDrive's ---------
    readonly property bool inCloud: root.dirModel !== null && CloudSync.isRcloneFolder(root.dirModel.folder)
    property var cloudStates: ({})
    function refreshCloud() {
        root.cloudStates = root.inCloud ? CloudSync.statesFor(root.dirModel.folder) : ({});
    }
    // "" outside cloud folders; otherwise cloud / local / syncing.
    function cloudState(path) {
        if (!root.inCloud) return "";
        return root.cloudStates[path] || "cloud";
    }
    onInCloudChanged: root.refreshCloud()
    // The cache directories are local, so polling them is cheap; uploads
    // finish in the background and the badges follow.
    Timer {
        interval: 2500
        repeat: true
        running: root.inCloud && root.visible
        triggeredOnStart: true
        onTriggered: root.refreshCloud()
    }

    component CloudBadge: Rectangle {
        id: badge
        property string state: ""
        property int size: 16
        visible: badge.state !== ""
        width: size
        height: size
        radius: size / 2
        color: Theme.surface
        border.width: 1
        border.color: Theme.outlineVariant
        z: 4

        Sym {
            id: badgeGlyph
            anchors.centerIn: parent
            text: badge.state === "syncing" ? "sync" : badge.state === "local" ? "check_circle" : "cloud"
            size: Math.round(badge.size * 0.72)
            // Explorer's colours: blue cloud, green check, blue arrows.
            color: badge.state === "local" ? "#2e9e4f" : Theme.primary
            RotationAnimation on rotation {
                running: badge.state === "syncing" && badge.visible
                from: 360; to: 0; duration: 1400
                loops: Animation.Infinite
            }
        }

        Accessible.role: Accessible.StaticText
        Accessible.name: badge.state === "syncing" ? qsTr("Syncing")
                       : badge.state === "local" ? qsTr("Available on this device") : qsTr("Available when online")
    }

    // Details column widths, remembered; Name takes whatever is left.
    Settings {
        category: "details"
        property alias sizeW: root.sizeW
        property alias dateW: root.dateW
        property alias typeW: root.typeW
    }
    property int sizeW: 100
    property int dateW: 130
    property int typeW: 120
    property var selectedPaths: []
    // Open/Save dialog: a double-clicked file is the answer, not something to open.
    property var fileActivator: null
    property string renamingPath: ""
    property string selectionAnchorPath: ""
    property int currentIndex: -1

    activeFocusOnTab: true
    focus: visible

    signal navigate(string path)
    signal notify(string message, bool isError)
    signal requestPin(string path)
    signal requestNew()
    signal requestCompress()
    signal requestProperties(var paths)
    signal requestViewMenu()
    signal requestMedia(string path, var availablePaths)
    signal requestNewTab(string path)
    // In split view: the folder shown on the other side ("" otherwise).
    property string otherSidePath: ""
    signal requestBatchRename(var paths)

    readonly property bool iconMode: root.mode <= FileView.Mode.SmallIcons
    readonly property int iconEdge: {
        switch (root.mode) {
        case FileView.Mode.ExtraLargeIcons: return 112;
        case FileView.Mode.LargeIcons: return 84;
        case FileView.Mode.MediumIcons: return 60;
        default: return 40;
        }
    }

    function muiIconFor(iconName, isDir) {
        const n = String(iconName).toLowerCase();
        if (isDir) return "folder";
        if (n.includes("folder")) return n.includes("zip") ? "folder_zip" : "folder";
        if (n.includes("pdf")) return "picture_as_pdf";
        if (n.includes("image") || n.includes("photo")) return "image";
        if (n.includes("video") || n.includes("movie")) return "movie";
        if (n.includes("audio") || n.includes("music")) return "audio_file";
        if (n.includes("zip") || n.includes("archive") || n.includes("compressed")) return "folder_zip";
        if (n.includes("script") || n.includes("code") || n.includes("python")) return "code";
        return "insert_drive_file";
    }

    // --- selection ---------------------------------------------------------

    // The model mirrors the selection and gives each row a "selected" role, so
    // a change touches only the rows that flipped. (Every visible delegate used
    // to re-evaluate a JS lookup on every change.)
    onSelectedPathsChanged: if (root.dirModel) root.dirModel.selectedPaths = root.selectedPaths
    onDirModelChanged: if (root.dirModel) root.dirModel.selectedPaths = root.selectedPaths

    function isSelected(path) { return root.dirModel ? root.dirModel.isSelected(path) : false; }

    function confirmDeletePermanently() {
        if (root.selectedPaths.length > 0) confirmDelete.open();
    }

    // Delete key / Delete button. Cloud drives (rclone) skip the local trash:
    // trashing there downloads every file into ~/.local/share/Trash.
    // "Send to phone": the selection goes to the phone's Download folder, through
    // the same copy (and progress card) as any other paste.
    property var phoneSend: []
    function sendToPhone() {
        root.phoneSend = root.selectedPaths.slice();
        PhoneLink.prepare();
    }
    Connections {
        target: PhoneLink
        function onPrepared(downloads) {
            if (root.phoneSend.length === 0) return;
            FileOps.copyTo(root.phoneSend, downloads);
            root.phoneSend = [];
        }
        function onFailed() { root.phoneSend = []; }
    }

    function trashSelection() {
        if (root.selectedPaths.length === 0) return;
        // No trash on remote locations (the phone, smb, ftp): ask, then delete for good.
        const remote = root.selectedPaths.some(p => !String(p).startsWith("/"));
        if ((root.dirModel && root.dirModel.isTrash) || remote || FileOps.onCloudMount(root.selectedPaths))
            confirmDelete.open();
        else
            FileOps.moveToTrash(root.selectedPaths);
    }

    function clearSelection() {
        root.selectedPaths = [];
        root.selectionAnchorPath = "";
    }

    function selectOnly(path, index) {
        root.selectedPaths = [path];
        root.selectionAnchorPath = path;
        if (index !== undefined) root.currentIndex = index;
    }

    function toggle(path) {
        const next = root.selectedPaths.slice();
        const at = next.indexOf(path);
        if (at === -1) next.push(path); else next.splice(at, 1);
        root.selectedPaths = next;
    }

    function pathAt(i) {
        return root.dirModel.data(root.dirModel.index(i, 0), DirModel.PathRole);
    }

    function selectRange(fromIndex, toIndex, additive) {
        const lo = Math.min(fromIndex, toIndex);
        const hi = Math.max(fromIndex, toIndex);
        const next = additive ? root.selectedPaths.slice() : [];
        const seen = {};
        for (const p of next) seen[p] = true;
        for (let i = lo; i <= hi; ++i) {
            const path = root.pathAt(i);
            if (!seen[path]) { seen[path] = true; next.push(path); }
        }
        root.selectedPaths = next;
    }

    function selectAll() {
        const next = [];
        for (let i = 0; i < root.dirModel.count; ++i) next.push(root.pathAt(i));
        root.selectedPaths = next;
        if (root.dirModel.count > 0) {
            root.currentIndex = 0;
            root.selectionAnchorPath = root.pathAt(0);
        }
    }

    function handleClick(index, path, modifiers) {
        const ctrl = Boolean(modifiers & Qt.ControlModifier);
        const shift = Boolean(modifiers & Qt.ShiftModifier);
        const anchorIndex = root.selectionAnchorPath !== ""
                          ? root.dirModel.indexOfPath(root.selectionAnchorPath) : -1;

        root.currentIndex = index;
        if (shift && anchorIndex >= 0) {
            root.selectRange(anchorIndex, index, ctrl);
        } else if (ctrl) {
            root.toggle(path);
            root.selectionAnchorPath = path;
        } else {
            root.selectOnly(path, index);
        }
    }

    function moveCurrent(index, extendSelection) {
        if (!root.dirModel || root.dirModel.count === 0) return;
        const nextIndex = Math.max(0, Math.min(root.dirModel.count - 1, index));
        const path = root.pathAt(nextIndex);
        const previousIndex = root.currentIndex;
        root.currentIndex = nextIndex;

        if (extendSelection) {
            let anchor = root.selectionAnchorPath !== ""
                       ? root.dirModel.indexOfPath(root.selectionAnchorPath) : -1;
            if (anchor < 0) {
                anchor = previousIndex >= 0 ? previousIndex : nextIndex;
                root.selectionAnchorPath = root.pathAt(anchor);
            }
            root.selectRange(anchor, nextIndex, false);
        } else {
            root.selectOnly(path, nextIndex);
        }

        if (root.groupedGrid) groupGrid.positionViewAtRow(groupProxy.rowOfIndex(nextIndex), TableView.Contain);
        else if (root.iconMode) grid.positionViewAtIndex(nextIndex, GridView.Contain);
        else if (root.mode === FileView.Mode.List) listGrid.positionViewAtIndex(nextIndex, GridView.Contain);
        else if (root.mode === FileView.Mode.Tiles) tileGrid.positionViewAtIndex(nextIndex, GridView.Contain);
        else if (root.mode === FileView.Mode.Content) contentList.positionViewAtIndex(nextIndex, ListView.Contain);
        else if (root.mode === FileView.Mode.Details) detailList.positionViewAtIndex(nextIndex, ListView.Contain);
    }

    function positionAtCurrent() {
        const i = root.currentIndex;
        if (i < 0) return;
        if (root.groupedGrid) groupGrid.positionViewAtRow(groupProxy.rowOfIndex(i), TableView.Contain);
        else if (root.iconMode) grid.positionViewAtIndex(i, GridView.Contain);
        else if (root.mode === FileView.Mode.List) listGrid.positionViewAtIndex(i, GridView.Contain);
        else if (root.mode === FileView.Mode.Tiles) tileGrid.positionViewAtIndex(i, GridView.Contain);
        else if (root.mode === FileView.Mode.Content) contentList.positionViewAtIndex(i, ListView.Contain);
        else if (root.mode === FileView.Mode.Details) detailList.positionViewAtIndex(i, ListView.Contain);
    }

    // Grouped folders: headings between the lines (see GridProxy for the icon and tile layouts).
    readonly property bool grouped: root.dirModel ? root.dirModel.groupKey !== DirModel.GroupNone : false
    readonly property bool groupedGrid: root.grouped && (root.iconMode || root.mode === FileView.Mode.Tiles)

    function verticalStep() {
        if (root.groupedGrid) return groupProxy.columns;
        if (root.iconMode) return Math.max(1, Math.floor(grid.width / grid.cellWidth));
        if (root.mode === FileView.Mode.Tiles) return Math.max(1, Math.floor(tileGrid.width / tileGrid.cellWidth));
        return 1;
    }

    // List mode flows top-to-bottom, so horizontal arrows jump a whole column;
    // in the single-column views they mean nothing rather than aliasing Up/Down.
    function horizontalStep() {
        if (root.iconMode || root.mode === FileView.Mode.Tiles) return 1;
        if (root.mode === FileView.Mode.List)
            return Math.max(1, Math.floor(listGrid.height / listGrid.cellHeight));
        return 0;
    }

    function pruneSelection() {
        if (!root.dirModel || root.dirModel.loading) return;
        const next = root.selectedPaths.filter(path => root.dirModel.indexOfPath(path) >= 0);
        if (next.length !== root.selectedPaths.length) root.selectedPaths = next;
        if (root.selectionAnchorPath !== "" && root.dirModel.indexOfPath(root.selectionAnchorPath) < 0)
            root.selectionAnchorPath = next.length > 0 ? next[0] : "";
        // Re-derive the keyboard cursor from the anchor path: a re-sort moves
        // rows, and a merely clamped index would sit on some unrelated file.
        const anchorIndex = root.selectionAnchorPath !== ""
                          ? root.dirModel.indexOfPath(root.selectionAnchorPath) : -1;
        if (anchorIndex >= 0) root.currentIndex = anchorIndex;
        else if (root.currentIndex >= root.dirModel.count) root.currentIndex = root.dirModel.count - 1;
    }

    function mediaPaths() {
        const paths = [];
        if (!root.dirModel) return paths;
        for (let i = 0; i < root.dirModel.count; ++i) {
            const path = root.pathAt(i);
            if (FileOps.mediaKind(path) !== "") paths.push(path);
        }
        return paths;
    }

    // Double-click / Enter opens with the default application (VLC, Gwenview…);
    // File Manager's own viewer is the Space-bar quick look, as in Explorer's
    // QuickLook / macOS Finder.
    function activate(path, isDir) {
        if (isDir) root.navigate(path);
        else if (root.fileActivator) root.fileActivator(path);
        else FileOps.openPath(path);
    }

    function quickLook(path) {
        if (path && FileOps.mediaKind(path) !== "") root.requestMedia(path, root.mediaPaths());
    }

    function openContextFor(index, path) {
        if (!root.isSelected(path)) {
            root.selectOnly(path, index);
        }
        fileMenu.popup();
    }

    Connections {
        target: root.dirModel
        function onFolderChanged() {
            root.clearSelection();
            root.currentIndex = -1;
            root.renamingPath = "";
        }
        // Coalesced: a trash job removes rows in many small batches, and
        // pruning after each one was quadratic in the selection size.
        function onRowsRemoved() { Qt.callLater(root.pruneSelection); }
        function onModelReset() { Qt.callLater(root.pruneSelection); }
        // F5 empties the model and refills it asynchronously; prune once the
        // listing is back instead of against the empty model in between.
        function onLoadingChanged() { if (!root.dirModel.loading) Qt.callLater(root.pruneSelection); }
    }

    Keys.onEscapePressed: root.clearSelection()
    Keys.onReturnPressed: {
        if (root.currentIndex < 0 || root.currentIndex >= root.dirModel.count) return;
        const info = root.dirModel.itemAt(root.currentIndex);
        root.activate(info.path, info.isDir);
    }
    Keys.onEnterPressed: {
        if (root.currentIndex < 0 || root.currentIndex >= root.dirModel.count) return;
        const info = root.dirModel.itemAt(root.currentIndex);
        root.activate(info.path, info.isDir);
    }
    // Space: quick look at the current file. Ctrl+Space toggles it in the
    // selection (Dolphin's key for that).
    Keys.onSpacePressed: event => {
        if (root.currentIndex < 0 || root.currentIndex >= root.dirModel.count) return;
        const path = root.pathAt(root.currentIndex);
        if (event.modifiers & Qt.ControlModifier) {
            root.toggle(path);
            root.selectionAnchorPath = path;
        } else {
            root.quickLook(path);
        }
    }
    // Typing plain letters jumps to the first name starting with what was
    // typed, the way every desktop file manager behaves.
    property string typeAheadBuffer: ""
    Timer {
        id: typeAheadReset
        interval: 700
        onTriggered: root.typeAheadBuffer = ""
    }
    function typeAhead(text) {
        root.typeAheadBuffer += text.toLowerCase();
        typeAheadReset.restart();
        for (let i = 0; i < root.dirModel.count; ++i) {
            const name = root.dirModel.data(root.dirModel.index(i, 0), DirModel.NameRole);
            if (String(name).toLowerCase().startsWith(root.typeAheadBuffer)) {
                root.moveCurrent(i, false);
                return;
            }
        }
    }

    // Rows that fit on screen, for PageUp/PageDown.
    function pageRows() {
        const rowHeight = root.iconMode ? grid.cellHeight
                        : root.mode === FileView.Mode.Tiles ? tileGrid.cellHeight : 34;
        return Math.max(1, Math.floor((root.height - 40) / Math.max(1, rowHeight)));
    }

    Keys.onPressed: event => {
        const shift = Boolean(event.modifiers & Qt.ShiftModifier);
        if ((event.key === Qt.Key_PageDown || event.key === Qt.Key_PageUp) && root.dirModel && root.dirModel.count > 0) {
            const delta = root.pageRows() * root.verticalStep() * (event.key === Qt.Key_PageDown ? 1 : -1);
            const from = root.currentIndex < 0 ? 0 : root.currentIndex;
            root.moveCurrent(Math.max(0, Math.min(root.dirModel.count - 1, from + delta)), shift);
            event.accepted = true;
            return;
        }
        // Menu key / Shift+F10: the context menu from the keyboard.
        if (event.key === Qt.Key_Menu || (event.key === Qt.Key_F10 && shift)) {
            if (root.currentIndex >= 0 && root.currentIndex < root.dirModel.count) {
                const path = root.pathAt(root.currentIndex);
                if (!root.isSelected(path)) root.selectOnly(path, root.currentIndex);
                fileMenu.popup(root, root.width / 3, root.height / 3);
            } else {
                folderMenu.popup(root, root.width / 3, root.height / 3);
            }
            event.accepted = true;
            return;
        }
        if (event.key === Qt.Key_Home) {
            root.moveCurrent(0, Boolean(event.modifiers & Qt.ShiftModifier));
            event.accepted = true;
        } else if (event.key === Qt.Key_End) {
            root.moveCurrent(root.dirModel.count - 1, Boolean(event.modifiers & Qt.ShiftModifier));
            event.accepted = true;
        } else if (event.key === Qt.Key_Delete && (event.modifiers & Qt.ShiftModifier)) {
            // The menu has advertised this shortcut all along; honor it.
            root.confirmDeletePermanently();
            event.accepted = true;
        } else if (event.text.length === 1 && event.text > " "
                   && !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier))) {
            root.typeAhead(event.text);
            event.accepted = true;
        }
    }
    Keys.onLeftPressed: event => {
        const step = root.horizontalStep();
        if (step > 0) root.moveCurrent((root.currentIndex < 0 ? step : root.currentIndex) - step, Boolean(event.modifiers & Qt.ShiftModifier));
    }
    Keys.onRightPressed: event => {
        const step = root.horizontalStep();
        if (step > 0) root.moveCurrent((root.currentIndex < 0 ? -step : root.currentIndex) + step, Boolean(event.modifiers & Qt.ShiftModifier));
    }
    Keys.onUpPressed: event => root.moveCurrent(root.groupedGrid && root.currentIndex >= 0
            ? groupProxy.moveVertically(root.currentIndex, -1)
            : (root.currentIndex < 0 ? 0 : root.currentIndex) - root.verticalStep(), Boolean(event.modifiers & Qt.ShiftModifier))
    Keys.onDownPressed: event => root.moveCurrent(root.groupedGrid && root.currentIndex >= 0
            ? groupProxy.moveVertically(root.currentIndex, 1)
            : (root.currentIndex < 0 ? -root.verticalStep() : root.currentIndex) + root.verticalStep(), Boolean(event.modifiers & Qt.ShiftModifier))

    // --- background: click to deselect, drag to rubber-band select ---------
    //
    // The views are Flickables and swallow left presses over their whole area,
    // so a sibling underneath never saw them. Each view instead hosts an
    // EmptyAreaInteraction inside its contentItem at z:-1: delegates win where
    // they exist, and everywhere else the press lands here.

    component EmptyAreaInteraction: MouseArea {
        id: emptyArea

        // The view this lives in, and a mapping from a content-coordinate
        // rectangle to the model indexes whose cells it touches.
        required property Item view
        property var indicesInBand: null

        parent: view.contentItem
        z: -1
        width: Math.max(view.contentWidth, view.width)
        height: Math.max(view.contentHeight, view.height)
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        // Without this the view steals the grab for flicking a few pixels into
        // the drag — the band died instantly and the content panned instead.
        preventStealing: true

        property bool banding: false
        property bool additive: false
        property real bandX0: 0
        property real bandY0: 0
        property real bandX1: 0
        property real bandY1: 0

        onPressed: mouse => {
            root.forceActiveFocus();
            if (mouse.button === Qt.RightButton) {
                root.clearSelection();
                folderMenu.popup();
                return;
            }
            additive = Boolean(mouse.modifiers & Qt.ControlModifier);
            if (!additive) root.clearSelection();
            banding = false;
            bandX0 = bandX1 = mouse.x;
            bandY0 = bandY1 = mouse.y;
        }
        onPositionChanged: mouse => {
            if (!pressed) return;
            bandX1 = mouse.x;
            bandY1 = mouse.y;
            if (!banding && (Math.abs(bandX1 - bandX0) > 4 || Math.abs(bandY1 - bandY0) > 4))
                banding = true;
            if (banding && indicesInBand) {
                const lo = indicesInBand(Math.min(bandX0, bandX1), Math.min(bandY0, bandY1),
                                         Math.max(bandX0, bandX1), Math.max(bandY0, bandY1));
                const next = additive ? root.selectedPaths.slice() : [];
                const seen = new Set(next);
                for (const i of lo) {
                    const path = root.pathAt(i);
                    if (!seen.has(path)) {
                        seen.add(path);
                        next.push(path);
                    }
                }
                root.selectedPaths = next;
            }
        }
        onReleased: banding = false
        onCanceled: banding = false

        // The band itself, drawn in content coordinates.
        Rectangle {
            visible: emptyArea.banding
            x: Math.min(emptyArea.bandX0, emptyArea.bandX1)
            y: Math.min(emptyArea.bandY0, emptyArea.bandY1)
            width: Math.abs(emptyArea.bandX1 - emptyArea.bandX0)
            height: Math.abs(emptyArea.bandY1 - emptyArea.bandY0)
            color: Theme.alpha(Theme.primary, 0.12)
            border.width: 1
            border.color: Theme.alpha(Theme.primary, 0.6)
            radius: 3
        }
    }

    // Cell geometry for each layout, shared by the rubber band math.
    function gridBandIndices(view, x0, y0, x1, y1) {
        const cols = Math.max(1, Math.floor(view.width / view.cellWidth));
        const out = [];
        const c0 = Math.max(0, Math.floor(x0 / view.cellWidth));
        const c1 = Math.min(cols - 1, Math.floor(x1 / view.cellWidth));
        const r0 = Math.max(0, Math.floor(y0 / view.cellHeight));
        const r1 = Math.floor(y1 / view.cellHeight);
        for (let r = r0; r <= r1; ++r)
            for (let c = c0; c <= c1; ++c) {
                const i = r * cols + c;
                if (i >= 0 && i < root.dirModel.count) out.push(i);
            }
        return out;
    }
    function columnFlowBandIndices(view, x0, y0, x1, y1) {
        const rows = Math.max(1, Math.floor(view.height / view.cellHeight));
        const out = [];
        const c0 = Math.max(0, Math.floor(x0 / view.cellWidth));
        const c1 = Math.floor(x1 / view.cellWidth);
        const r0 = Math.max(0, Math.floor(y0 / view.cellHeight));
        const r1 = Math.min(rows - 1, Math.floor(y1 / view.cellHeight));
        for (let c = c0; c <= c1; ++c)
            for (let r = r0; r <= r1; ++r) {
                const i = c * rows + r;
                if (i >= 0 && i < root.dirModel.count) out.push(i);
            }
        return out;
    }
    function rowBandIndices(rowHeight, y0, y1, view) {
        const out = [];
        if (root.grouped && view) {
            // Section headings shift the rows: ask the view what lies under the band.
            for (let y = y0; y <= y1; y += 12) {
                const i = view.indexAt(20, y);
                if (i >= 0 && out.indexOf(i) < 0) out.push(i);
            }
            return out;
        }
        const r0 = Math.max(0, Math.floor(y0 / rowHeight));
        const r1 = Math.floor(y1 / rowHeight);
        for (let r = r0; r <= r1 && r < root.dirModel.count; ++r) out.push(r);
        return out;
    }

    // --- empty and loading states ------------------------------------------

    Column {
        anchors.centerIn: parent
        visible: root.dirModel && !root.dirModel.loading && root.dirModel.count === 0
        spacing: 10

        Sym {
            anchors.horizontalCenter: parent.horizontalCenter
            text: root.dirModel && root.dirModel.filterText ? "search_off" : "folder_open"
            size: 46
            color: Theme.onSurfaceVariant
            opacity: 0.4
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: {
                if (!root.dirModel) return "";
                if (root.dirModel.errorString) return root.dirModel.errorString;
                if (root.dirModel.filterText) return qsTr("Nothing matches “%1”").arg(root.dirModel.filterText);
                if (root.dirModel.totalCount > 0) return qsTr("Only hidden items here — press Ctrl+H to show them");
                return qsTr("This folder is empty");
            }
            font.family: "Google Sans Flex"
            font.pixelSize: 14
            color: Theme.onSurfaceVariant
        }
    }

    BusyIndicator {
        anchors.centerIn: parent
        running: root.dirModel ? root.dirModel.loading && root.dirModel.count === 0 : false
        visible: running
    }

    // --- icon grid (extra large / large / medium / small) -------------------

    GridView {
        id: grid
        anchors.fill: parent
        anchors.margins: 12
        visible: root.iconMode && !root.groupedGrid
        clip: true
        reuseItems: true
        model: visible && root.dirModel ? root.dirModel : null
        cellWidth: root.iconEdge + 60
        cellHeight: root.iconEdge + 82
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        delegate: IconTile {
            width: grid.cellWidth - 8
            height: grid.cellHeight - 8
        }
        CtrlZoom {}
        EmptyAreaInteraction {
            view: grid
            indicesInBand: (x0, y0, x1, y1) => root.gridBandIndices(grid, x0, y0, x1, y1)
        }
    }

    // --- grouped icons / tiles: a table, so heading rows can be short ---------

    GridProxy {
        id: groupProxy
        source: root.groupedGrid ? root.dirModel : null
        columns: Math.max(1, Math.floor(groupGrid.width / groupGrid.cellWidth))
        itemKind: root.iconMode ? "icon" : "tile"
    }

    component GroupHeading: Item {
        id: heading
        property string title: ""
        property real span: width
        Text {
            id: headingText
            x: 6
            anchors.verticalCenter: parent.verticalCenter
            anchors.verticalCenterOffset: 4
            text: heading.title
            font.family: "Google Sans Flex"
            font.pixelSize: 13
            font.weight: Font.DemiBold
            color: Theme.primary
        }
        Rectangle {
            x: headingText.x + headingText.width + 12
            width: Math.max(0, heading.span - x - 12)
            height: 1
            anchors.verticalCenter: headingText.verticalCenter
            color: Theme.outlineVariant
            opacity: 0.55
        }
    }

    TableView {
        id: groupGrid
        readonly property real cellWidth: root.iconMode ? root.iconEdge + 60 : 290
        readonly property real cellHeight: root.iconMode ? root.iconEdge + 82 : 68
        readonly property real headingHeight: 40
        anchors.fill: parent
        anchors.margins: 12
        visible: root.groupedGrid
        clip: true
        model: visible ? groupProxy : null
        boundsBehavior: Flickable.StopAtBounds
        columnWidthProvider: () => groupGrid.cellWidth
        rowHeightProvider: row => groupProxy.isHeaderRow(row) ? groupGrid.headingHeight : groupGrid.cellHeight
        onCellWidthChanged: forceLayout()
        onCellHeightChanged: forceLayout()
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        delegate: DelegateChooser {
            role: "kind"
            DelegateChoice {
                roleValue: "header"
                GroupHeading {
                    required property var model
                    z: 2
                    title: model.title
                    span: groupGrid.width
                }
            }
            DelegateChoice {
                roleValue: "icon"
                Item {
                    id: cell
                    required property var model
                    IconTile {
                        width: groupGrid.cellWidth - 8
                        height: groupGrid.cellHeight - 8
                        index: cell.model.flatIndex; name: cell.model.name; path: cell.model.path; isDir: cell.model.isDir
                        isImage: cell.model.isImage; mimeType: cell.model.mimeType; iconName: cell.model.iconName
                        sizeText: cell.model.sizeText; selected: cell.model.selected
                    }
                }
            }
            DelegateChoice {
                roleValue: "tile"
                Item {
                    id: tileCell
                    required property var model
                    WideRow {
                        width: groupGrid.cellWidth - 8
                        height: groupGrid.cellHeight - 6
                        iconEdge: 44
                        showSecondLine: true
                        index: tileCell.model.flatIndex; name: tileCell.model.name; path: tileCell.model.path
                        isDir: tileCell.model.isDir; isImage: tileCell.model.isImage; mimeType: tileCell.model.mimeType
                        iconName: tileCell.model.iconName; sizeText: tileCell.model.sizeText
                        typeText: tileCell.model.typeText; modifiedText: tileCell.model.modifiedText
                        selected: tileCell.model.selected
                    }
                }
            }
            DelegateChoice {
                Item {}
            }
        }
        CtrlZoom {}
        EmptyAreaInteraction {
            view: groupGrid
            indicesInBand: (x0, y0, x1, y1) => groupProxy.indicesInRect(x0, y0, x1, y1, groupGrid.cellWidth,
                                                                         groupGrid.cellHeight, groupGrid.headingHeight)
        }
    }

    // --- list: small icons flowing top to bottom, as Explorer does ----------

    GridView {
        id: listGrid
        anchors.fill: parent
        anchors.margins: 12
        visible: root.mode === FileView.Mode.List
        clip: true
        model: root.mode === FileView.Mode.List && root.dirModel ? root.dirModel : null
        flow: GridView.FlowTopToBottom
        cellWidth: 240
        cellHeight: 30
        reuseItems: true
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.horizontal: ScrollBar { policy: ScrollBar.AsNeeded }

        delegate: CompactRow {
            width: listGrid.cellWidth - 6
            height: listGrid.cellHeight - 2
        }
        CtrlZoom {}
        EmptyAreaInteraction {
            view: listGrid
            indicesInBand: (x0, y0, x1, y1) => root.columnFlowBandIndices(listGrid, x0, y0, x1, y1)
        }
    }

    // --- tiles: medium icon with name, type and size ------------------------

    GridView {
        id: tileGrid
        anchors.fill: parent
        anchors.margins: 12
        visible: root.mode === FileView.Mode.Tiles && !root.groupedGrid
        clip: true
        model: visible && root.dirModel ? root.dirModel : null
        cellWidth: 290
        cellHeight: 68
        reuseItems: true
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        delegate: WideRow {
            width: tileGrid.cellWidth - 8
            height: tileGrid.cellHeight - 6
            iconEdge: 44
            showSecondLine: true
        }
        CtrlZoom {}
        EmptyAreaInteraction {
            view: tileGrid
            indicesInBand: (x0, y0, x1, y1) => root.gridBandIndices(tileGrid, x0, y0, x1, y1)
        }
    }

    // --- content: full width rows with more metadata ------------------------

    ListView {
        id: contentList
        anchors.fill: parent
        anchors.margins: 12
        visible: root.mode === FileView.Mode.Content
        clip: true
        model: root.mode === FileView.Mode.Content && root.dirModel ? root.dirModel : null
        section.property: root.grouped ? "groupTitle" : ""
        section.delegate: GroupHeading {
            required property string section
            width: contentList.width
            height: 36
            title: section
        }
        reuseItems: true
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        delegate: WideRow {
            width: contentList.width
            height: 60
            iconEdge: 40
            showSecondLine: true
            showDate: true
        }
        CtrlZoom {}
        EmptyAreaInteraction {
            view: contentList
            indicesInBand: (x0, y0, x1, y1) => root.rowBandIndices(60, y0, y1, contentList)
        }
    }

    // --- details: the column view -------------------------------------------

    Column {
        anchors.fill: parent
        anchors.margins: 12
        visible: root.mode === FileView.Mode.Details
        spacing: 0

        Item {
            id: header
            width: parent.width
            height: 30

            readonly property int sizeX: Math.max(200, width - root.typeW - root.dateW - root.sizeW)
            readonly property int dateX: sizeX + root.sizeW
            readonly property int typeX: dateX + root.dateW

            // Drag a column's left edge to resize it, as in Explorer. Each
            // divider trades width between the two columns it separates
            // (the first one with Name, which absorbs the rest).
            Repeater {
                model: [
                    { x: header.sizeX, left: "", right: "sizeW" },
                    { x: header.dateX, left: "sizeW", right: "dateW" },
                    { x: header.typeX, left: "dateW", right: "typeW" }
                ]
                delegate: MouseArea {
                    required property var modelData
                    x: modelData.x - 4
                    width: 8
                    height: header.height
                    z: 3
                    cursorShape: Qt.SplitHCursor
                    property real lastX: 0
                    onPressed: mouse => lastX = mapToItem(header, mouse.x, 0).x
                    onPositionChanged: mouse => {
                        if (!pressed) return;
                        const nowX = mapToItem(header, mouse.x, 0).x;
                        const dx = Math.round(nowX - lastX);
                        if (dx === 0) return;
                        const r = modelData.right, l = modelData.left;
                        const newRight = root[r] - dx;
                        const newLeft = l === "" ? 0 : root[l] + dx;
                        if (newRight < 60 || (l !== "" && newLeft < 60)) return;
                        if (l === "" && header.sizeX + dx < 200) return;
                        root[r] = newRight;
                        if (l !== "") root[l] = newLeft;
                        lastX = nowX;
                    }

                    Rectangle {
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: 1
                        height: parent.height - 10
                        anchors.verticalCenter: parent.verticalCenter
                        color: Theme.outlineVariant
                        opacity: parent.containsMouse || parent.pressed ? 1 : 0.5
                    }
                    hoverEnabled: true
                }
            }

            Repeater {
                model: [
                    { label: qsTr("Name"), x: 44, w: header.sizeX - 44, key: DirModel.SortByName },
                    { label: qsTr("Size"), x: header.sizeX, w: header.dateX - header.sizeX, key: DirModel.SortBySize },
                    { label: qsTr("Date modified"), x: header.dateX, w: header.typeX - header.dateX, key: DirModel.SortByModified },
                    { label: qsTr("Type"), x: header.typeX, w: header.width - header.typeX, key: DirModel.SortByType }
                ]

                delegate: Item {
                    required property var modelData
                    x: modelData.x
                    height: header.height
                    // The hit area is the whole column, and a column pushed off
                    // the right edge by a narrow window hides instead of
                    // painting into nowhere.
                    width: Math.max(0, Math.min(modelData.w, header.width - modelData.x))
                    visible: modelData.x + 40 < header.width

                    Row {
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 3

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: modelData.label
                            font.family: "Google Sans Flex"
                            font.pixelSize: 11
                            font.weight: Font.DemiBold
                            color: root.dirModel && root.dirModel.sortKey === modelData.key
                                   ? Theme.primary : Theme.onSurfaceVariant
                        }

                        Sym {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: root.dirModel && root.dirModel.sortKey === modelData.key
                            text: root.dirModel && root.dirModel.sortAscending ? "arrow_upward" : "arrow_downward"
                            size: 13
                            color: Theme.primary
                        }
                    }

                    // Clicking a column sorts by it, and clicking it again flips
                    // the direction — the one interaction people expect here.
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (root.dirModel.sortKey === modelData.key)
                                root.dirModel.sortAscending = !root.dirModel.sortAscending;
                            else
                                root.dirModel.sortKey = modelData.key;
                        }
                    }
                }
            }

            Rectangle {
                anchors.bottom: parent.bottom
                width: parent.width
                height: 1
                color: Theme.outlineVariant
                opacity: 0.5
            }
        }

        ListView {
            id: detailList
            width: parent.width
            height: parent.height - header.height
            clip: true
            model: root.mode === FileView.Mode.Details && root.dirModel ? root.dirModel : null
            section.property: root.grouped ? "groupTitle" : ""
            section.delegate: GroupHeading {
                required property string section
                width: detailList.width
                height: 36
                title: section
            }
            reuseItems: true
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

            delegate: DetailRow {
                width: detailList.width
                sizeX: header.sizeX
                dateX: header.dateX
                typeX: header.typeX
            }
            CtrlZoom {}
            EmptyAreaInteraction {
                view: detailList
                indicesInBand: (x0, y0, x1, y1) => root.rowBandIndices(34, y0, y1, detailList)
            }
        }
    }

    // =======================================================================
    // Delegates
    // =======================================================================

    component ItemBehaviour: MouseArea {
        id: behaviour

        property int itemIndex: 0
        property string itemPath: ""
        property bool itemIsDir: false
        property bool handledOnPress: false

        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton

        onClicked: mouse => {
            if (mouse.button === Qt.RightButton) {
                root.openContextFor(behaviour.itemIndex, behaviour.itemPath);
                return;
            }
            // Middle-click a folder: open it in a new tab, as in Explorer/Dolphin.
            if (mouse.button === Qt.MiddleButton) {
                if (behaviour.itemIsDir) root.requestNewTab(behaviour.itemPath);
                return;
            }
            if (behaviour.handledOnPress) {
                behaviour.handledOnPress = false;
                return;
            }
            root.handleClick(behaviour.itemIndex, behaviour.itemPath, mouse.modifiers);
        }

        onDoubleClicked: mouse => {
            if (mouse.button === Qt.LeftButton)
                root.activate(behaviour.itemPath, behaviour.itemIsDir);
        }

        onPressed: mouse => {
            root.forceActiveFocus();
            behaviour.handledOnPress = false;
            if (mouse.button !== Qt.LeftButton) return;

            const ctrl = Boolean(mouse.modifiers & Qt.ControlModifier);
            const shift = Boolean(mouse.modifiers & Qt.ShiftModifier);
            // Select on press so dragging an unselected file immediately gets
            // the correct payload. Ctrl/Shift are handled exactly once here.
            if (ctrl || shift || !root.isSelected(behaviour.itemPath)) {
                root.handleClick(behaviour.itemIndex, behaviour.itemPath, mouse.modifiers);
                behaviour.handledOnPress = true;
            }
        }

        onCanceled: behaviour.handledOnPress = false
    }

    component SelectionMark: Rectangle {
        id: selectionMark

        property bool selected: false
        property bool hovered: false

        width: 20
        height: 20
        radius: 7
        visible: opacity > 0
        opacity: selected ? 1 : (hovered ? 0.58 : 0)
        scale: selected ? 1 : 0.82
        color: selected ? Theme.primary : Theme.surfaceContainerHigh
        border.width: selected ? 0 : 1
        border.color: Theme.outline
        z: 5

        Sym {
            anchors.centerIn: parent
            text: "check"
            size: 14
            color: selectionMark.selected ? Theme.onPrimary : Theme.onSurfaceVariant
            opacity: selectionMark.selected ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: 100 } }
        }

        Behavior on opacity { NumberAnimation { duration: 120 } }
        Behavior on scale { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
        Behavior on color { ColorAnimation { duration: 120 } }
    }

    function fileUrlFor(path) {
        // encodeURI leaves # and ? bare, which truncates the URL at the first
        // fragment — "Track #1.mp3" arrived at other apps as "Track ".
        // Places KIO reaches (the phone, ftp, smb) are URLs already.
        if (!String(path).startsWith("/")) return String(path);
        return "file://" + String(path).split("/").map(encodeURIComponent).join("/");
    }

    component DragPayload: Item {
        property string ghostIcon: "insert_drive_file"
        Drag.dragType: Drag.Automatic
        Drag.supportedActions: Qt.CopyAction | Qt.MoveAction | Qt.LinkAction
        // A visible payload under the cursor; without one the drag looked dead.
        Drag.imageSource: "image://sym/" + ghostIcon + "?color=" + Theme.primary.toString().substring(1)
        // Built only for the delegate under the pressed mouse: as a plain
        // binding every visible delegate re-encoded the whole selection on
        // each change, which made Ctrl+A and rubber-banding stutter.
        property bool armed: false
        Drag.mimeData: armed ? {
            "text/uri-list": root.selectedPaths.map(p => root.fileUrlFor(p)).join("\r\n")
        } : ({})
    }

    component FolderDrop: DropArea {
        property string targetPath: ""
        anchors.fill: parent
        keys: ["text/uri-list"]
        onDropped: drop => {
            if (!drop.hasUrls) return;
            // Explorer's rules (FileOps.dropInto): Ctrl copies, Ctrl+Shift
            // links, a plain drag moves on one drive and copies across drives.
            const urls = drop.urls.map(u => u.toString());
            FileOps.dropInto(urls, targetPath, drop.proposedAction);
            drop.acceptProposedAction();
        }
    }

    // Dropping anywhere in the view lands in the folder being looked at —
    // previously only subfolder icons were drop targets, so a drag from
    // another window silently failed unless it hit one.
    DropArea {
        anchors.fill: parent
        keys: ["text/uri-list"]
        onDropped: drop => {
            if (!drop.hasUrls || !root.dirModel || root.dirModel.isTrash) return;
            const target = root.dirModel.folder;
            const urls = drop.urls.map(u => u.toString());
            // A move into the folder the files already live in is a no-op.
            const sameFolder = urls.every(u => {
                const p = u.replace("file://", "");
                return decodeURIComponent(p.substring(0, p.lastIndexOf("/"))) === target;
            });
            if (sameFolder) return;
            FileOps.dropInto(urls, target, drop.proposedAction);
            drop.acceptProposedAction();
        }
    }

    // --- grid tile ---
    component IconTile: Item {
        id: tile

        required property int index
        required property string name
        Accessible.role: Accessible.ListItem
        Accessible.name: tile.name
        Accessible.selected: tile.selected
        required property string path
        required property bool isDir
        required property bool isImage
        required property string mimeType
        required property string iconName
        required property string sizeText

        required property bool selected
        readonly property bool renaming: root.renamingPath === tile.path

        scale: mouse.pressed ? 0.985 : 1
        Behavior on scale { NumberAnimation { duration: 100; easing.type: Easing.OutCubic } }

        Rectangle {
            anchors.fill: parent
            radius: 12
            color: tile.selected ? Theme.secondaryContainer
                                 : Theme.alpha(Theme.onSurface, mouse.containsMouse ? 0.10 : 0)
            border.width: folderDrop.containsDrag ? 2 : (tile.selected ? 2 : 0)
            border.color: Theme.alpha(Theme.primary, tile.selected ? 0.85 : 1)
            Behavior on color { ColorAnimation { duration: 150 } }
            Behavior on border.width { NumberAnimation { duration: 100 } }
        }

        SelectionMark {
            anchors.top: parent.top
            anchors.right: parent.right
            anchors.margins: 7
            selected: tile.selected
            hovered: mouse.containsMouse
        }

        Thumb {
            id: thumbBox
            anchors.top: parent.top
            anchors.topMargin: 12
            anchors.horizontalCenter: parent.horizontalCenter
            edge: root.iconEdge
            path: tile.path
            iconName: tile.iconName
            isDir: tile.isDir
            isImage: tile.isImage
            mimeType: tile.mimeType
        }

        Text {
            id: label
            anchors.top: thumbBox.bottom
            anchors.topMargin: 6
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.margins: 8
            // Fixed two-line box: rows align whether the name wraps or not,
            // and the caption below keeps its place instead of disappearing.
            height: Math.ceil(font.pixelSize * 1.35) * 2
            visible: !tile.renaming
            text: tile.name
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignTop
            wrapMode: Text.Wrap
            maximumLineCount: 2
            elide: Text.ElideMiddle
            font.family: "Google Sans Flex"
            font.pixelSize: 12
            color: tile.selected ? Theme.onSecondaryContainer : Theme.onSurface
        }

        Text {
            anchors.top: label.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.margins: 8
            anchors.topMargin: 0
            visible: !tile.renaming
            text: tile.isDir ? qsTr("Folder") : tile.sizeText
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            font.family: "Google Sans Flex"
            font.pixelSize: 10
            color: Theme.onSurfaceVariant
            opacity: 0.75
        }

        RenameField {
            anchors.top: thumbBox.bottom
            anchors.topMargin: 6
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.margins: 6
            visible: tile.renaming
            targetPath: tile.path
            originalName: tile.name
        }

        ItemBehaviour {
            id: mouse
            itemIndex: tile.index
            itemPath: tile.path
            itemIsDir: tile.isDir
            drag.target: proxy
            // Cover the thumb and the text, not the whole cell: the strip of
            // cell padding around them is where a rubber band can start.
            anchors.fill: undefined
            anchors.top: thumbBox.top
            anchors.topMargin: -6
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 2
            anchors.horizontalCenter: parent.horizontalCenter
            width: Math.max(thumbBox.width + 24, parent.width - 24)
        }

        DragPayload { id: proxy; armed: mouse.pressed; Drag.active: mouse.drag.active; ghostIcon: root.muiIconFor(tile.iconName, tile.isDir) }
        FolderDrop { id: folderDrop; enabled: tile.isDir; targetPath: tile.path }
    }

    // --- one-line row, used by List mode ---
    component CompactRow: Item {
        id: crow

        required property int index
        required property string name
        Accessible.role: Accessible.ListItem
        Accessible.name: crow.name
        Accessible.selected: crow.selected
        required property string path
        required property bool isDir
        required property string iconName

        required property bool selected
        readonly property bool renaming: root.renamingPath === crow.path

        scale: cmouse.pressed ? 0.992 : 1
        Behavior on scale { NumberAnimation { duration: 90; easing.type: Easing.OutCubic } }

        Rectangle {
            anchors.fill: parent
            radius: 7
            color: crow.selected ? Theme.secondaryContainer
                                 : Theme.alpha(Theme.onSurface, cmouse.containsMouse ? 0.09 : 0)
            border.width: cdrop.containsDrag ? 2 : (crow.selected ? 2 : 0)
            border.color: Theme.alpha(Theme.primary, crow.selected ? 0.85 : 1)
            Behavior on color { ColorAnimation { duration: 140 } }
            Behavior on border.width { NumberAnimation { duration: 100 } }
        }

        SelectionMark {
            anchors.right: parent.right
            anchors.rightMargin: 5
            anchors.verticalCenter: parent.verticalCenter
            width: 18
            height: 18
            selected: crow.selected
            hovered: cmouse.containsMouse
        }

        Image {
            id: cicon
            anchors.left: parent.left
            anchors.leftMargin: 8
            anchors.verticalCenter: parent.verticalCenter
            width: 18
            height: 18
            source: "image://icon/" + encodeURIComponent(crow.iconName || "application-x-zerosize")
                    + "?theme=" + Theme.iconEpoch
            sourceSize: Qt.size(36, 36)
            fillMode: Image.PreserveAspectFit
            smooth: true

            CloudBadge {
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.rightMargin: -4
                anchors.bottomMargin: -4
                size: 11
                state: root.cloudState(crow.path)
            }
        }

        Text {
            anchors.left: cicon.right
            anchors.leftMargin: 9
            anchors.right: parent.right
            anchors.rightMargin: 8
            anchors.verticalCenter: parent.verticalCenter
            visible: !crow.renaming
            text: crow.name
            elide: Text.ElideMiddle
            font.family: "Google Sans Flex"
            font.pixelSize: 12
            color: crow.selected ? Theme.onSecondaryContainer : Theme.onSurface
        }

        RenameField {
            anchors.left: cicon.right
            anchors.leftMargin: 6
            anchors.right: parent.right
            anchors.rightMargin: 6
            anchors.verticalCenter: parent.verticalCenter
            visible: crow.renaming
            targetPath: crow.path
            originalName: crow.name
        }

        ItemBehaviour {
            id: cmouse
            itemIndex: crow.index
            itemPath: crow.path
            itemIsDir: crow.isDir
            drag.target: cproxy
        }

        DragPayload { id: cproxy; armed: cmouse.pressed; Drag.active: cmouse.drag.active; ghostIcon: root.muiIconFor(crow.iconName, crow.isDir) }
        FolderDrop { id: cdrop; enabled: crow.isDir; targetPath: crow.path }
    }

    // --- two-line row, used by Tiles and Content ---
    component WideRow: Item {
        id: wrow

        required property int index
        required property string name
        Accessible.role: Accessible.ListItem
        Accessible.name: wrow.name
        Accessible.selected: wrow.selected
        required property string path
        required property bool isDir
        required property bool isImage
        required property string mimeType
        required property string iconName
        required property string sizeText
        required property string typeText
        required property string modifiedText

        property int iconEdge: 44
        property bool showSecondLine: true
        property bool showDate: false

        required property bool selected
        readonly property bool renaming: root.renamingPath === wrow.path

        scale: wmouse.pressed ? 0.992 : 1
        Behavior on scale { NumberAnimation { duration: 90; easing.type: Easing.OutCubic } }

        Rectangle {
            anchors.fill: parent
            radius: 10
            color: wrow.selected ? Theme.secondaryContainer
                                 : Theme.alpha(Theme.onSurface, wmouse.containsMouse ? 0.09 : 0)
            border.width: wdrop.containsDrag ? 2 : (wrow.selected ? 2 : 0)
            border.color: Theme.alpha(Theme.primary, wrow.selected ? 0.85 : 1)
            Behavior on color { ColorAnimation { duration: 150 } }
            Behavior on border.width { NumberAnimation { duration: 100 } }
        }

        SelectionMark {
            anchors.right: parent.right
            anchors.rightMargin: 8
            anchors.top: parent.top
            anchors.topMargin: 7
            selected: wrow.selected
            hovered: wmouse.containsMouse
        }

        Thumb {
            id: wthumb
            anchors.left: parent.left
            anchors.leftMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            edge: wrow.iconEdge
            path: wrow.path
            iconName: wrow.iconName
            isDir: wrow.isDir
            isImage: wrow.isImage
            mimeType: wrow.mimeType
        }

        Column {
            anchors.left: wthumb.right
            anchors.leftMargin: 12
            anchors.right: wdate.visible ? wdate.left : parent.right
            anchors.rightMargin: 12
            anchors.verticalCenter: parent.verticalCenter
            spacing: 1

            Text {
                width: parent.width
                visible: !wrow.renaming
                text: wrow.name
                elide: Text.ElideMiddle
                font.family: "Google Sans Flex"
                font.pixelSize: 13
                font.weight: Font.Medium
                color: wrow.selected ? Theme.onSecondaryContainer : Theme.onSurface
            }

            Text {
                width: parent.width
                visible: wrow.showSecondLine && !wrow.renaming
                text: {
                    const bits = [wrow.typeText];
                    if (wrow.sizeText) bits.push(wrow.sizeText);
                    return bits.join(" · ");
                }
                elide: Text.ElideRight
                font.family: "Google Sans Flex"
                font.pixelSize: 11
                color: Theme.onSurfaceVariant
                opacity: 0.8
            }
        }

        Text {
            id: wdate
            anchors.right: parent.right
            anchors.rightMargin: 14
            anchors.verticalCenter: parent.verticalCenter
            visible: wrow.showDate && wrow.width > 420
            text: wrow.modifiedText
            font.family: "Google Sans Flex"
            font.pixelSize: 11
            color: Theme.onSurfaceVariant
        }

        RenameField {
            anchors.left: wthumb.right
            anchors.leftMargin: 10
            anchors.right: parent.right
            anchors.rightMargin: 12
            anchors.verticalCenter: parent.verticalCenter
            visible: wrow.renaming
            targetPath: wrow.path
            originalName: wrow.name
        }

        ItemBehaviour {
            id: wmouse
            itemIndex: wrow.index
            itemPath: wrow.path
            itemIsDir: wrow.isDir
            drag.target: wproxy
        }

        DragPayload { id: wproxy; armed: wmouse.pressed; Drag.active: wmouse.drag.active; ghostIcon: root.muiIconFor(wrow.iconName, wrow.isDir) }
        FolderDrop { id: wdrop; enabled: wrow.isDir; targetPath: wrow.path }
    }

    // --- details row ---
    component DetailRow: Item {
        id: drow

        required property int index
        required property string name
        Accessible.role: Accessible.ListItem
        Accessible.name: drow.name
        Accessible.selected: drow.selected
        required property string path
        required property bool isDir
        required property string iconName
        required property string sizeText
        required property string modifiedText
        required property string typeText

        property int sizeX: 0
        property int dateX: 0
        property int typeX: 0

        required property bool selected
        readonly property bool renaming: root.renamingPath === drow.path

        scale: dmouse.pressed ? 0.995 : 1
        Behavior on scale { NumberAnimation { duration: 80; easing.type: Easing.OutCubic } }

        height: 34

        Rectangle {
            anchors.fill: parent
            anchors.rightMargin: 4
            radius: 8
            color: drow.selected ? Theme.secondaryContainer
                                 : Theme.alpha(Theme.onSurface, dmouse.containsMouse ? 0.09 : 0)
            border.width: ddrop.containsDrag ? 2 : (drow.selected ? 2 : 0)
            border.color: Theme.alpha(Theme.primary, drow.selected ? 0.85 : 1)
            Behavior on color { ColorAnimation { duration: 140 } }
            Behavior on border.width { NumberAnimation { duration: 100 } }
        }

        SelectionMark {
            anchors.right: parent.right
            anchors.rightMargin: 7
            anchors.verticalCenter: parent.verticalCenter
            width: 18
            height: 18
            selected: drow.selected
            hovered: dmouse.containsMouse
        }

        Image {
            id: dicon
            anchors.left: parent.left
            anchors.leftMargin: 12
            anchors.verticalCenter: parent.verticalCenter
            width: 20
            height: 20
            source: "image://icon/" + encodeURIComponent(drow.iconName || "application-x-zerosize")
                    + "?theme=" + Theme.iconEpoch
            sourceSize: Qt.size(40, 40)
            fillMode: Image.PreserveAspectFit
            smooth: true

            CloudBadge {
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.rightMargin: -4
                anchors.bottomMargin: -4
                size: 11
                state: root.cloudState(drow.path)
            }
        }

        Text {
            anchors.left: dicon.right
            anchors.leftMargin: 12
            anchors.verticalCenter: parent.verticalCenter
            width: drow.sizeX - 56
            visible: !drow.renaming
            text: drow.name
            elide: Text.ElideMiddle
            font.family: "Google Sans Flex"
            font.pixelSize: 13
            color: drow.selected ? Theme.onSecondaryContainer : Theme.onSurface
        }

        RenameField {
            anchors.left: dicon.right
            anchors.leftMargin: 8
            anchors.verticalCenter: parent.verticalCenter
            width: drow.sizeX - 56
            visible: drow.renaming
            targetPath: drow.path
            originalName: drow.name
        }

        Text {
            x: drow.sizeX
            width: Math.max(0, drow.dateX - drow.sizeX - 12)
            visible: drow.sizeX + 40 < drow.width
            anchors.verticalCenter: parent.verticalCenter
            text: drow.sizeText
            elide: Text.ElideRight
            font.family: "Google Sans Flex"
            font.pixelSize: 12
            color: Theme.onSurfaceVariant
        }

        Text {
            x: drow.dateX
            width: Math.max(0, drow.typeX - drow.dateX - 12)
            visible: drow.dateX + 40 < drow.width
            anchors.verticalCenter: parent.verticalCenter
            text: drow.modifiedText
            elide: Text.ElideRight
            font.family: "Google Sans Flex"
            font.pixelSize: 12
            color: Theme.onSurfaceVariant
        }

        Text {
            x: drow.typeX
            width: Math.max(0, parent.width - drow.typeX - 16)
            visible: drow.typeX + 40 < drow.width
            anchors.verticalCenter: parent.verticalCenter
            text: drow.typeText
            elide: Text.ElideRight
            font.family: "Google Sans Flex"
            font.pixelSize: 12
            color: Theme.onSurfaceVariant
        }

        ItemBehaviour {
            id: dmouse
            itemIndex: drow.index
            itemPath: drow.path
            itemIsDir: drow.isDir
            drag.target: dproxy
        }

        DragPayload { id: dproxy; armed: dmouse.pressed; Drag.active: dmouse.drag.active; ghostIcon: root.muiIconFor(drow.iconName, drow.isDir) }
        FolderDrop { id: ddrop; enabled: drow.isDir; targetPath: drow.path }
    }

    // --- thumbnail with icon fallback ---
    component Thumb: Item {
        id: thumb

        property int edge: 60
        property string path: ""
        property string iconName: ""
        property bool isDir: false
        property bool isImage: false
        property string mimeType: ""

        width: edge
        height: edge

        CloudBadge {
            anchors.left: parent.left
            anchors.bottom: parent.bottom
            anchors.leftMargin: -2
            anchors.bottomMargin: -2
            size: Math.max(14, Math.round(thumb.edge * 0.26))
            state: root.cloudState(thumb.path)
        }

        // The system icon theme, resolved live — switching packs in the shell
        // settings recolors every file icon here without a restart, the same
        // way Dolphin follows the theme. iconEpoch busts QML's URL cache.
        Image {
            anchors.centerIn: parent
            width: thumb.edge * 0.86
            height: thumb.edge * 0.86
            source: "image://icon/" + encodeURIComponent(thumb.iconName || (thumb.isDir ? "folder" : "application-x-zerosize"))
                    + "?theme=" + Theme.iconEpoch
            sourceSize: Qt.size(Math.round(thumb.edge * 1.75), Math.round(thumb.edge * 1.75))
            fillMode: Image.PreserveAspectFit
            smooth: true
            visible: preview.status !== Image.Ready
        }

        Rectangle {
            anchors.fill: parent
            visible: preview.status === Image.Ready
            radius: 8
            clip: true
            color: "transparent"

            Image {
                id: preview
                anchors.fill: parent
                // Photos and video fill the square; covers, pages and fonts
                // are shown whole.
                fillMode: thumb.mimeType.startsWith("image/") || thumb.mimeType.startsWith("video/")
                          ? Image.PreserveAspectCrop : Image.PreserveAspectFit
                asynchronous: true
                cache: true
                smooth: true
                sourceSize: Qt.size(thumb.edge * 2, thumb.edge * 2)
                source: thumb.isImage ? "image://thumbnail/" + encodeURIComponent(thumb.path) : ""
            }
        }
    }

    // --- inline rename ---
    component RenameField: Rectangle {
        id: field

        property string targetPath: ""
        property string originalName: ""

        height: 26
        radius: 6
        color: Theme.surfaceContainerHighest
        border.width: 2
        border.color: Theme.primary

        onVisibleChanged: {
            if (!visible) return;
            input.text = field.originalName;
            input.forceActiveFocus();
            // Preselect the stem so a retyped name keeps its extension.
            const dot = field.originalName.lastIndexOf(".");
            if (dot > 0) input.select(0, dot); else input.selectAll();
        }

        TextInput {
            id: input
            anchors.fill: parent
            anchors.leftMargin: 7
            anchors.rightMargin: 7
            verticalAlignment: TextInput.AlignVCenter
            font.family: "Google Sans Flex"
            font.pixelSize: 12
            color: Theme.onSurface
            selectionColor: Theme.primary
            selectedTextColor: Theme.onPrimary
            clip: true

            onAccepted: {
                const newName = input.text.trim();
                root.renamingPath = "";
                root.forceActiveFocus(); // arrows and type-ahead keep working
                if (newName !== "" && newName !== field.originalName)
                    FileOps.rename(field.targetPath, newName);
            }

            Keys.onEscapePressed: {
                root.renamingPath = "";
                root.forceActiveFocus();
            }
            onActiveFocusChanged: {
                if (!activeFocus && root.renamingPath === field.targetPath)
                    root.renamingPath = "";
            }
        }
    }

    // =======================================================================
    // Context menus
    // =======================================================================

    readonly property string firstSelected: root.selectedPaths.length > 0 ? root.selectedPaths[0] : ""
    readonly property bool singleSelection: root.selectedPaths.length === 1
    readonly property bool selectionIsArchive: root.singleSelection && Archiver.isArchive(root.firstSelected)
    // Whether the item the menu acts on is a folder, independent of how many
    // others are selected — "Open" on a mixed selection must still navigate.
    readonly property bool firstIsDir: {
        if (!root.firstSelected || !root.dirModel) return false;
        const i = root.dirModel.indexOfPath(root.firstSelected);
        return i >= 0 ? root.dirModel.data(root.dirModel.index(i, 0), DirModel.IsDirRole) : false;
    }
    readonly property bool selectionIsDir: {
        if (!root.singleSelection || !root.dirModel) return false;
        const i = root.dirModel.indexOfPath(root.firstSelected);
        return i >= 0 ? root.dirModel.data(root.dirModel.index(i, 0), DirModel.IsDirRole) : false;
    }

    // Windows 11 order: an icon strip for the everyday verbs, then Open,
    // Open with, the folder-only entries, path/compress, Properties last.
    Menu {
        id: fileMenu
        background: MenuSurface {}
        // Rows for submenus (Open with, Show more options, Sort by) are made
        // from this; the stock delegate had another font, padding and arrow.
        delegate: MenuEntry {}

        readonly property bool inTrash: root.dirModel !== null && root.dirModel.isTrash

        MenuQuickRow {
            menu: fileMenu
            visible: !fileMenu.inTrash
            actions: [
                { symbol: "content_cut", tip: qsTr("Cut (Ctrl+X)"),
                  run: () => FileOps.cutToClipboard(root.selectedPaths) },
                { symbol: "content_copy", tip: qsTr("Copy (Ctrl+C)"),
                  run: () => FileOps.copyToClipboard(root.selectedPaths) },
                { symbol: "drive_file_rename_outline", tip: qsTr("Rename (F2)"),
                  run: () => root.singleSelection ? root.renamingPath = root.firstSelected
                                                  : root.requestBatchRename(root.selectedPaths) },
                { symbol: "delete", tip: qsTr("Delete (Del)"), danger: true,
                  run: () => root.trashSelection() }
            ]
        }

        MenuEntry {
            text: qsTr("Open")
            symbol: "open_in_new"
            shortcutHint: qsTr("Enter")
            visible: !fileMenu.inTrash
            height: visible ? implicitHeight : 0
            onTriggered: root.activate(root.firstSelected, root.firstIsDir)
        }

        MenuEntry {
            text: qsTr("Quick look")
            symbol: "visibility"
            shortcutHint: qsTr("Space")
            visible: root.singleSelection && !root.firstIsDir && FileOps.mediaKind(root.firstSelected) !== ""
            height: visible ? implicitHeight : 0
            onTriggered: root.quickLook(root.firstSelected)
        }

        MenuEntry {
            text: qsTr("Restore")
            symbol: "restore_from_trash"
            visible: fileMenu.inTrash
            height: visible ? implicitHeight : 0
            onTriggered: FileOps.restoreFromTrash(root.selectedPaths)
        }

        MenuEntry {
            text: qsTr("Send to phone")
            symbol: "send_to_mobile"
            // Local files only: from the phone itself, or from the trash, it means nothing.
            visible: !fileMenu.inTrash && root.selectedPaths.length > 0
                     && root.selectedPaths.every(p => String(p).startsWith("/"))
            height: visible ? implicitHeight : 0
            onTriggered: root.sendToPhone()
        }

        Menu {
            id: openWithMenu
            title: qsTr("Open with")
            property string symbol: "apps"
            background: MenuSurface {}

            // Rebuilt on each open: installed applications can change, and the
            // list depends on the type of whatever is selected now.
            property var apps: []
            onAboutToShow: apps = root.firstSelected ? FileOps.applicationsFor(root.firstSelected) : []

            Repeater {
                model: openWithMenu.apps
                delegate: MenuEntry {
                    required property var modelData
                    text: modelData.name
                    symbol: ""
                    onTriggered: FileOps.openWith(root.selectedPaths, modelData.desktopFile)
                }
            }

            MenuEntry {
                text: qsTr("No applications found")
                enabled: false
                visible: openWithMenu.apps.length === 0
                height: visible ? implicitHeight : 0
            }

            MenuSeparator { contentItem: Rule {} }

            MenuEntry {
                text: qsTr("Choose another app…")
                symbol: "apps"
                onTriggered: FileOps.chooseApplication(root.selectedPaths)
            }
        }

        MenuEntry {
            text: qsTr("Open in new tab")
            symbol: "tab"
            visible: root.selectionIsDir && !fileMenu.inTrash
            height: visible ? implicitHeight : 0
            onTriggered: root.requestNewTab(root.firstSelected)
        }
        MenuEntry {
            text: qsTr("Open in new window")
            symbol: "open_in_browser"
            visible: root.selectionIsDir && !fileMenu.inTrash
            height: visible ? implicitHeight : 0
            onTriggered: FileOps.openInNewWindow(root.firstSelected)
        }
        MenuEntry {
            text: qsTr("Open in Terminal")
            symbol: "terminal"
            visible: root.selectionIsDir && !fileMenu.inTrash
            height: visible ? implicitHeight : 0
            onTriggered: FileOps.openTerminalAt(root.firstSelected)
        }
        // Dolphin's admin mode: browse and edit as root through kio-admin
        // (polkit asks for the password once). Offered only when installed.
        MenuEntry {
            text: qsTr("Open as administrator")
            symbol: "admin_panel_settings"
            visible: root.selectionIsDir && !fileMenu.inTrash && root.firstSelected.startsWith("/")
                     && FileOps.hasProtocol("admin")
            height: visible ? implicitHeight : 0
            onTriggered: root.navigate("admin:" + root.firstSelected)
        }
        MenuEntry {
            text: qsTr("Pin to Quick access")
            symbol: "keep"
            visible: root.selectionIsDir && !fileMenu.inTrash
            height: visible ? implicitHeight : 0
            onTriggered: root.requestPin(root.firstSelected)
        }

        MenuSeparator {
            visible: root.otherSidePath !== "" && !fileMenu.inTrash
            height: visible ? implicitHeight : 0
            contentItem: Rule {}
        }
        // Dolphin's F5/F6 "to the other split view", as menu entries.
        MenuEntry {
            text: qsTr("Copy to the other side")
            symbol: "content_copy"
            visible: root.otherSidePath !== "" && !fileMenu.inTrash
            height: visible ? implicitHeight : 0
            onTriggered: FileOps.copyTo(root.selectedPaths, root.otherSidePath)
        }
        MenuEntry {
            text: qsTr("Move to the other side")
            symbol: "drive_file_move"
            visible: root.otherSidePath !== "" && !fileMenu.inTrash
            height: visible ? implicitHeight : 0
            onTriggered: FileOps.moveTo(root.selectedPaths, root.otherSidePath)
        }

        MenuSeparator { contentItem: Rule {} }

        MenuEntry {
            text: qsTr("Compress to…")
            symbol: "folder_zip"
            visible: !fileMenu.inTrash
            height: visible ? implicitHeight : 0
            onTriggered: root.requestCompress()
        }
        MenuEntry {
            text: qsTr("Extract here")
            symbol: "unarchive"
            visible: root.selectionIsArchive
            height: visible ? implicitHeight : 0
            onTriggered: Archiver.extract(root.firstSelected, root.dirModel.folder, "", true)
        }
        MenuEntry {
            text: qsTr("Copy as path")
            symbol: "link"
            shortcutHint: "Ctrl+Shift+C"
            onTriggered: {
                FileOps.copyTextToClipboard(root.selectedPaths.join("\n"));
                root.notify(qsTr("Path copied"), false);
            }
        }
        MenuEntry {
            text: qsTr("Create shortcut")
            symbol: "link"
            visible: !fileMenu.inTrash && root.dirModel !== null && !String(root.dirModel.folder).includes(":")
            height: visible ? implicitHeight : 0
            onTriggered: FileOps.createLinks(root.selectedPaths, root.dirModel.folder)
        }
        MenuEntry {
            text: qsTr("Add to dropzone")
            symbol: "vertical_align_bottom"
            shortcutHint: "Ctrl+D"
            onTriggered: {
                const n = Dropzone.add(root.selectedPaths);
                root.notify(n > 0 ? qsTr("Staged %1 item(s)").arg(n)
                                  : qsTr("Already in the dropzone"), false);
            }
        }

        // Windows 11's "Show more options": what other applications add.
        MoreOptionsMenu { paths: root.selectedPaths }

        MenuSeparator { contentItem: Rule {} }

        MenuEntry {
            text: qsTr("Delete permanently…")
            symbol: "delete_forever"
            shortcutHint: "Shift+Del"
            destructive: true
            onTriggered: confirmDelete.open()
        }
        MenuEntry {
            text: qsTr("Properties")
            symbol: "info"
            shortcutHint: "Alt+Enter"
            onTriggered: root.requestProperties(root.singleSelection ? root.firstSelected : root.selectedPaths)
        }
    }

    Menu {
        id: folderMenu
        background: MenuSurface {}
        // Rows for submenus (Open with, Show more options, Sort by) are made
        // from this; the stock delegate had another font, padding and arrow.
        delegate: MenuEntry {}

        MenuEntry {
            text: qsTr("New")
            symbol: "add"
            visible: !root.dirModel || !root.dirModel.isTrash
            height: visible ? implicitHeight : 0
            onTriggered: root.requestNew()
        }

        MenuEntry {
            text: qsTr("Empty trash…")
            symbol: "delete_forever"
            destructive: true
            visible: root.dirModel && root.dirModel.isTrash
            height: visible ? implicitHeight : 0
            enabled: root.dirModel && root.dirModel.count > 0
            onTriggered: confirmEmptyTrash.open()
        }

        MenuSeparator { contentItem: Rule {} }

        MenuEntry {
            text: qsTr("Paste")
            symbol: "content_paste"
            shortcutHint: "Ctrl+V"
            visible: !root.dirModel || !root.dirModel.isTrash
            height: visible ? implicitHeight : 0
            enabled: FileOps.canPaste
            onTriggered: FileOps.paste(root.dirModel.folder)
        }
        MenuEntry {
            text: qsTr("Select all")
            symbol: "select_all"
            shortcutHint: "Ctrl+A"
            onTriggered: root.selectAll()
        }

        MenuSeparator { contentItem: Rule {} }

        Menu {
            title: qsTr("Sort by")
            property string symbol: "swap_vert"
            background: MenuSurface {}

            MenuEntry {
                text: qsTr("Name"); checkable2: true
                checked2: root.dirModel && root.dirModel.sortKey === DirModel.SortByName
                onTriggered: root.dirModel.sortKey = DirModel.SortByName
            }
            MenuEntry {
                text: qsTr("Size"); checkable2: true
                checked2: root.dirModel && root.dirModel.sortKey === DirModel.SortBySize
                onTriggered: root.dirModel.sortKey = DirModel.SortBySize
            }
            MenuEntry {
                text: qsTr("Date modified"); checkable2: true
                checked2: root.dirModel && root.dirModel.sortKey === DirModel.SortByModified
                onTriggered: root.dirModel.sortKey = DirModel.SortByModified
            }
            MenuEntry {
                text: qsTr("Type"); checkable2: true
                checked2: root.dirModel && root.dirModel.sortKey === DirModel.SortByType
                onTriggered: root.dirModel.sortKey = DirModel.SortByType
            }
            MenuEntry {
                text: qsTr("Date created"); checkable2: true
                checked2: root.dirModel && root.dirModel.sortKey === DirModel.SortByCreated
                onTriggered: root.dirModel.sortKey = DirModel.SortByCreated
            }
            MenuEntry {
                text: qsTr("Date opened"); checkable2: true
                checked2: root.dirModel && root.dirModel.sortKey === DirModel.SortByAccessed
                onTriggered: root.dirModel.sortKey = DirModel.SortByAccessed
            }
            MenuEntry {
                text: qsTr("Extension"); checkable2: true
                checked2: root.dirModel && root.dirModel.sortKey === DirModel.SortByExtension
                onTriggered: root.dirModel.sortKey = DirModel.SortByExtension
            }

            MenuSeparator { contentItem: Rule {} }

            MenuEntry {
                text: qsTr("Ascending"); checkable2: true
                checked2: root.dirModel && root.dirModel.sortAscending
                onTriggered: root.dirModel.sortAscending = true
            }
            MenuEntry {
                text: qsTr("Descending"); checkable2: true
                checked2: root.dirModel && !root.dirModel.sortAscending
                onTriggered: root.dirModel.sortAscending = false
            }
        }

        Menu {
            title: qsTr("Group by")
            property string symbol: "view_agenda"
            background: MenuSurface {}

            MenuEntry {
                text: qsTr("None"); checkable2: true
                checked2: root.dirModel && root.dirModel.groupKey === DirModel.GroupNone
                onTriggered: root.dirModel.groupKey = DirModel.GroupNone
            }
            MenuEntry {
                text: qsTr("Date"); checkable2: true
                checked2: root.dirModel && root.dirModel.groupKey === DirModel.GroupByDate
                onTriggered: root.dirModel.groupKey = DirModel.GroupByDate
            }
            MenuEntry {
                text: qsTr("Type"); checkable2: true
                checked2: root.dirModel && root.dirModel.groupKey === DirModel.GroupByType
                onTriggered: root.dirModel.groupKey = DirModel.GroupByType
            }
            MenuEntry {
                text: qsTr("Size"); checkable2: true
                checked2: root.dirModel && root.dirModel.groupKey === DirModel.GroupBySize
                onTriggered: root.dirModel.groupKey = DirModel.GroupBySize
            }
            MenuEntry {
                text: qsTr("Name"); checkable2: true
                checked2: root.dirModel && root.dirModel.groupKey === DirModel.GroupByName
                onTriggered: root.dirModel.groupKey = DirModel.GroupByName
            }
        }

        MenuEntry {
            text: qsTr("View")
            symbol: "grid_view"
            onTriggered: root.requestViewMenu()
        }

        MenuSeparator { contentItem: Rule {} }

        MenuEntry {
            text: qsTr("Show hidden files")
            symbol: "visibility"
            shortcutHint: "Ctrl+H"
            checkable2: true
            checked2: root.dirModel && root.dirModel.showHidden
            onTriggered: root.dirModel.showHidden = !root.dirModel.showHidden
        }
        MenuEntry {
            text: qsTr("Open terminal here")
            symbol: "terminal"
            onTriggered: FileOps.openTerminalAt(root.dirModel.folder)
        }
        MenuEntry {
            text: qsTr("Refresh")
            symbol: "refresh"
            shortcutHint: "F5"
            onTriggered: root.dirModel.reload()
        }

        MenuSeparator { contentItem: Rule {} }

        MenuEntry {
            text: qsTr("Open as administrator")
            symbol: "admin_panel_settings"
            visible: root.dirModel !== null && String(root.dirModel.folder).startsWith("/")
                     && FileOps.hasProtocol("admin")
            height: visible ? implicitHeight : 0
            onTriggered: root.navigate("admin:" + root.dirModel.folder)
        }
        MoreOptionsMenu { paths: root.dirModel ? [root.dirModel.folder] : [] }

        MenuEntry {
            text: qsTr("Properties")
            symbol: "info"
            onTriggered: root.requestProperties(root.dirModel.folder)
        }
    }

    component Rule: Rectangle {
        implicitHeight: 1
        color: Theme.outlineVariant
        opacity: 0.55
    }

    Popup {
        id: confirmEmptyTrash

        anchors.centerIn: Overlay.overlay
        width: 380
        padding: 22
        modal: true
        focus: true
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside

        background: Rectangle {
            color: Theme.surfaceContainerHigh
            radius: 18
            border.width: 1
            border.color: Theme.outlineVariant
        }
        Overlay.modal: Rectangle { color: Theme.alpha(Theme.scrim, 0.4) }

        Column {
            width: parent.width
            spacing: 14

            Row {
                spacing: 10
                Sym { text: "warning"; size: 24; color: Theme.error }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: qsTr("Empty the trash?")
                    font.family: "Google Sans Flex"
                    font.pixelSize: 18
                    font.weight: Font.DemiBold
                    color: Theme.onSurface
                }
            }

            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                text: qsTr("Everything in the trash will be permanently erased.")
                font.family: "Google Sans Flex"
                font.pixelSize: 13
                color: Theme.onSurfaceVariant
            }

            Row {
                anchors.right: parent.right
                spacing: 8

                ToolButton {
                    label: qsTr("Cancel")
                    implicitHeight: 38
                    onClicked: confirmEmptyTrash.close()
                }

                Rectangle {
                    width: 110
                    height: 38
                    radius: 9
                    color: emptyMouse.pressed ? Theme.errorContainer : Theme.error

                    Text {
                        anchors.centerIn: parent
                        text: qsTr("Empty")
                        font.family: "Google Sans Flex"
                        font.pixelSize: 13
                        font.weight: Font.Medium
                        color: Theme.onError
                    }

                    MouseArea {
                        id: emptyMouse
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            FileOps.emptyTrash();
                            confirmEmptyTrash.close();
                        }
                    }
                }
            }
        }
    }

    // --- permanent delete confirmation -------------------------------------

    Popup {
        id: confirmDelete

        anchors.centerIn: Overlay.overlay
        width: 400
        padding: 22
        modal: true
        focus: true
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside

        background: Rectangle {
            color: Theme.surfaceContainerHigh
            radius: 18
            border.width: 1
            border.color: Theme.outlineVariant
        }
        Overlay.modal: Rectangle { color: Theme.alpha(Theme.scrim, 0.4) }

        Column {
            width: parent.width
            spacing: 14

            Row {
                spacing: 10
                Sym { text: "warning"; size: 24; color: Theme.error }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: qsTr("Delete permanently?")
                    font.family: "Google Sans Flex"
                    font.pixelSize: 18
                    font.weight: Font.DemiBold
                    color: Theme.onSurface
                }
            }

            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                text: FileOps.onCloudMount(root.selectedPaths)
                      ? qsTr("%1 item(s) will be deleted from the cloud drive. They do not go to this computer's trash; the service may keep them in its own trash for a while.")
                            .arg(root.selectedPaths.length)
                      : qsTr("%1 item(s) will be erased without going to the trash. This cannot be undone.")
                            .arg(root.selectedPaths.length)
                font.family: "Google Sans Flex"
                font.pixelSize: 13
                color: Theme.onSurfaceVariant
            }

            Row {
                anchors.right: parent.right
                spacing: 8

                ToolButton {
                    label: qsTr("Cancel")
                    implicitHeight: 38
                    onClicked: confirmDelete.close()
                }

                Rectangle {
                    width: 110
                    height: 38
                    radius: 9
                    color: delMouse.pressed ? Theme.errorContainer : Theme.error

                    Text {
                        anchors.centerIn: parent
                        text: qsTr("Delete")
                        font.family: "Google Sans Flex"
                        font.pixelSize: 13
                        font.weight: Font.Medium
                        color: Theme.onError
                    }

                    MouseArea {
                        id: delMouse
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            FileOps.deletePermanently(root.selectedPaths);
                            confirmDelete.close();
                        }
                    }
                }
            }
        }
    }
}
