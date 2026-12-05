// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
import QtQuick
import QtQuick.Controls
import FileManager

/*
 * The landing page: drives as Windows lays them out, with a capacity bar that
 * turns amber then red as a volume fills up.
 *
 * C: is the system disk and opens at / so the whole tree is reachable; every
 * other volume is lettered from D: and named from its own filesystem label.
 */
Flickable {
    id: root

    readonly property int driveCount: drives.count

    signal navigate(string path)
    signal notify(string message, bool isError)
    signal requestPin(string path)
    signal requestProperties(string path)

    contentHeight: layout.implicitHeight + 40
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

    readonly property DrivesModel drives: Drives.model

    // Cloud drives (rclone FUSE mounts) and their capacity, which arrives
    // asynchronously: statfs on a remote can take a while or hang.
    property var cloud: FileOps.cloudMounts()
    property var cloudUsage: ({})

    function refreshCloud() {
        root.cloud = FileOps.cloudMounts();
        for (const m of root.cloud) FileOps.requestUsage(m.path);
    }

    function formatSize(bytes) {
        const units = ["B", "KB", "MB", "GB", "TB"];
        let v = bytes, i = 0;
        while (v >= 1024 && i < units.length - 1) { v /= 1024; ++i; }
        return Number(v).toLocaleString(Qt.locale(), "f", i > 1 ? 1 : 0) + " " + units[i];
    }

    Connections {
        target: FileOps
        function onUsageReady(path, total, free) {
            const next = Object.assign({}, root.cloudUsage);
            next[path] = { total: total, free: free };
            root.cloudUsage = next;
        }
    }

    onVisibleChanged: if (visible) root.refreshCloud()
    Component.onCompleted: root.refreshCloud()

    // Free space changes while you work; the list itself does not.
    Timer {
        // Disk usage only matters while the page is on screen; this used to
        // statfs every mount every 10 s for the whole session.
        interval: 10000
        running: root.visible
        repeat: true
        onTriggered: {
            drives.refreshUsage();
            root.refreshCloud();
        }
    }

    Connections {
        target: drives

        function onMountFinished(path) {
            if (root.pendingAfterMount) {
                const then = root.pendingAfterMount;
                root.pendingAfterMount = null;
                then(path);
            } else {
                root.navigate(path);
            }
        }

        function onError(message) {
            // A failed mount must not leave its follow-up armed for the next one.
            root.pendingAfterMount = null;
            root.notify(message, true);
        }

        // Row indexes in the snapshot are only valid for the list they came from.
        function onModelReset() {
            driveMenu.dismiss();
            letterDialog.close();
        }
    }

    // --- context menus, Windows 11 style -----------------------------------

    property var menuDrive: null
    property string menuFolder: ""

    // A snapshot, not the delegate: a delegate dies when the list rebuilds
    // (drive plugged/unplugged) and the menu would then dereference nothing.
    function openDriveMenu(tile) {
        root.menuDrive = {
            index: tile.index, name: tile.name, letter: tile.letter, path: tile.path,
            mounted: tile.mounted, isSystem: tile.isSystem, isRemovable: tile.isRemovable
        };
        driveMenu.popup();
    }

    function openFolderMenu(path) {
        root.menuFolder = path;
        folderMenu.popup();
    }

    // Opens a drive, mounting it first if it has to; the path only exists
    // once mounted, so the follow-up runs from onMountFinished.
    function withDrive(then) {
        const d = root.menuDrive;
        if (d.mounted && d.path !== "") then(d.path);
        else {
            root.pendingAfterMount = then;
            drives.activate(d.index);
        }
    }
    property var pendingAfterMount: null

    Menu {
        id: driveMenu
        background: MenuSurface {}

        readonly property var d: root.menuDrive

        MenuQuickRow {
            menu: driveMenu
            actions: [
                { symbol: "content_copy", tip: qsTr("Copy as path"),
                  enabled: driveMenu.d !== null && driveMenu.d.mounted,
                  run: () => { FileOps.copyTextToClipboard(driveMenu.d.path); root.notify(qsTr("Path copied"), false); } },
                { symbol: "info", tip: qsTr("Properties (Alt+Enter)"),
                  enabled: driveMenu.d !== null && driveMenu.d.mounted,
                  run: () => root.requestProperties(driveMenu.d.path) }
            ]
        }

        MenuEntry {
            text: qsTr("Open")
            symbol: "open_in_new"
            shortcutHint: qsTr("Enter")
            onTriggered: drives.activate(driveMenu.d.index)
        }
        MenuEntry {
            text: qsTr("Open in new window")
            symbol: "open_in_browser"
            onTriggered: root.withDrive(path => FileOps.openInNewWindow(path))
        }
        MenuEntry {
            text: qsTr("Open in Terminal")
            symbol: "terminal"
            onTriggered: root.withDrive(path => FileOps.openTerminalAt(path))
        }
        MenuEntry {
            text: qsTr("Pin to Quick access")
            symbol: "keep"
            enabled: driveMenu.d !== null && driveMenu.d.mounted
            onTriggered: root.requestPin(driveMenu.d.path)
        }

        MenuSeparator { contentItem: Rule {} }

        MenuEntry {
            text: qsTr("Change drive letter…")
            symbol: "sort_by_alpha"
            visible: driveMenu.d !== null && !driveMenu.d.isSystem
            height: visible ? implicitHeight : 0
            onTriggered: letterDialog.openFor(drives, driveMenu.d.index, driveMenu.d.name, driveMenu.d.letter)
        }
        MenuEntry {
            text: qsTr("Format…")
            symbol: "cleaning_services"
            visible: driveMenu.d !== null && !driveMenu.d.isSystem
            height: visible ? implicitHeight : 0
            onTriggered: drives.format(driveMenu.d.index)
        }
        MenuEntry {
            text: qsTr("Eject")
            symbol: "eject"
            visible: driveMenu.d !== null && driveMenu.d.isRemovable && driveMenu.d.mounted
            height: visible ? implicitHeight : 0
            onTriggered: drives.unmount(driveMenu.d.index)
        }

        MenuSeparator { contentItem: Rule {} }

        MenuEntry {
            text: qsTr("Properties")
            symbol: "info"
            shortcutHint: "Alt+Enter"
            enabled: driveMenu.d !== null && driveMenu.d.mounted
            onTriggered: root.requestProperties(driveMenu.d.path)
        }
    }

    Menu {
        id: folderMenu
        background: MenuSurface {}

        MenuQuickRow {
            menu: folderMenu
            actions: [
                { symbol: "content_copy", tip: qsTr("Copy (Ctrl+C)"),
                  run: () => FileOps.copyToClipboard([root.menuFolder]) },
                { symbol: "info", tip: qsTr("Properties (Alt+Enter)"),
                  run: () => root.requestProperties(root.menuFolder) }
            ]
        }

        MenuEntry {
            text: qsTr("Open")
            symbol: "open_in_new"
            shortcutHint: qsTr("Enter")
            onTriggered: root.navigate(root.menuFolder)
        }
        MenuEntry {
            text: qsTr("Open in new window")
            symbol: "open_in_browser"
            onTriggered: FileOps.openInNewWindow(root.menuFolder)
        }
        MenuEntry {
            text: qsTr("Open in Terminal")
            symbol: "terminal"
            onTriggered: FileOps.openTerminalAt(root.menuFolder)
        }
        MenuEntry {
            text: qsTr("Pin to Quick access")
            symbol: "keep"
            onTriggered: root.requestPin(root.menuFolder)
        }

        MenuSeparator { contentItem: Rule {} }

        MenuEntry {
            text: qsTr("Copy as path")
            symbol: "link"
            onTriggered: {
                FileOps.copyTextToClipboard(root.menuFolder);
                root.notify(qsTr("Path copied"), false);
            }
        }
        MenuEntry {
            text: qsTr("Properties")
            symbol: "info"
            shortcutHint: "Alt+Enter"
            onTriggered: root.requestProperties(root.menuFolder)
        }
    }

    LetterDialog { id: letterDialog }

    component Rule: Rectangle {
        implicitHeight: 1
        color: Theme.outlineVariant
        opacity: 0.55
    }

    Column {
        id: layout
        x: 24
        y: 20
        width: root.width - 48
        spacing: 14

        Text {
            text: qsTr("Folders")
            font.family: "Google Sans Flex"
            font.pixelSize: 20
            font.weight: Font.DemiBold
            color: Theme.onSurface
        }

        Flow {
            width: parent.width
            spacing: 10

            PlacesModel { id: quickPlaces }

            Repeater {
                model: quickPlaces

                delegate: Rectangle {
                    required property string name
                    required property string icon
                    required property string path

                    width: 172
                    height: 54
                    radius: 12
                    color: folderMouse.containsMouse ? Theme.surfaceContainerHigh : Theme.surfaceContainer
                    border.width: 1
                    border.color: Theme.outlineVariant

                    Behavior on color { ColorAnimation { duration: 130 } }

                    MuiIcon {
                        id: folderIcon
                        anchors.left: parent.left
                        anchors.leftMargin: 13
                        anchors.verticalCenter: parent.verticalCenter
                        width: 27
                        height: 27
                        name: parent.icon.includes("download") ? "download"
                            : parent.icon.includes("desktop") ? "desktop_windows"
                            : parent.icon.includes("music") ? "music_note"
                            : parent.icon.includes("video") ? "video_library"
                            : parent.icon.includes("image") || parent.icon.includes("picture") ? "image"
                            : parent.icon.includes("document") ? "description"
                            : parent.name === "Home" ? "home" : "folder"
                        color: Theme.primary
                    }

                    Text {
                        anchors.left: folderIcon.right
                        anchors.leftMargin: 11
                        anchors.right: parent.right
                        anchors.rightMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        text: parent.name
                        elide: Text.ElideRight
                        font.family: "Google Sans Flex"
                        font.pixelSize: 13
                        color: Theme.onSurface
                    }

                    MouseArea {
                        id: folderMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        onClicked: mouse => {
                            if (mouse.button === Qt.RightButton) root.openFolderMenu(parent.path);
                            else root.navigate(parent.path);
                        }
                    }
                }
            }
        }
        Item { width: 1; height: 6 }

        Text {
            text: qsTr("Devices and drives")
            font.family: "Google Sans Flex"
            font.pixelSize: 20
            font.weight: Font.DemiBold
            color: Theme.onSurface
        }

        Flow {
            width: parent.width
            spacing: 14

            Repeater {
                model: drives

                delegate: Rectangle {
                    id: tile

                    required property int index
                    required property string displayName
                    required property string icon
                    required property string path
                    required property bool mounted
                    required property bool isSystem
                    required property bool isRemovable
                    required property string fsType
                    required property real usedRatio
                    required property string capacityText
                    required property string name
                    required property string letter

                    Accessible.role: Accessible.Button
                    Accessible.name: tile.displayName + ", " + tile.capacityText
                    Accessible.onPressAction: drives.activate(tile.index)

                    width: 268
                    height: 108
                    radius: 14
                    color: tileHover.hovered ? Theme.surfaceContainerHigh : Theme.surfaceContainer
                    border.width: 1
                    border.color: dropTarget.containsDrag ? Theme.primary : Theme.outlineVariant

                    Behavior on color { ColorAnimation { duration: 130 } }

                    MuiIcon {
                        id: driveIcon
                        anchors.left: parent.left
                        anchors.leftMargin: 16
                        anchors.top: parent.top
                        anchors.topMargin: 16
                        width: 40
                        height: 40
                        name: tile.isRemovable ? "usb" : "storage"
                        color: tile.isSystem ? Theme.primary : Theme.onSurfaceVariant
                        iconOpacity: tile.mounted ? 1 : 0.5
                    }

                    Text {
                        id: driveName
                        anchors.left: driveIcon.right
                        anchors.leftMargin: 13
                        anchors.right: ejectButton.visible ? ejectButton.left : parent.right
                        anchors.rightMargin: 12
                        anchors.top: parent.top
                        anchors.topMargin: 17
                        text: tile.displayName
                        elide: Text.ElideRight
                        font.family: "Google Sans Flex"
                        font.pixelSize: 14
                        font.weight: Font.DemiBold
                        color: Theme.onSurface
                    }

                    Text {
                        anchors.left: driveIcon.right
                        anchors.leftMargin: 13
                        anchors.right: parent.right
                        anchors.rightMargin: 12
                        anchors.top: driveName.bottom
                        anchors.topMargin: 2
                        text: {
                            const bits = [];
                            if (tile.isSystem) bits.push(qsTr("System"));
                            if (tile.isRemovable) bits.push(qsTr("Removable"));
                            if (tile.fsType) bits.push(tile.fsType);
                            return bits.join(" · ");
                        }
                        elide: Text.ElideRight
                        font.family: "Google Sans Flex"
                        font.pixelSize: 11
                        color: Theme.onSurfaceVariant
                        opacity: 0.75
                    }

                    ToolButton {
                        id: ejectButton
                        z: 2
                        anchors.right: parent.right
                        anchors.rightMargin: 8
                        anchors.top: parent.top
                        anchors.topMargin: 10
                        visible: tile.isRemovable && tile.mounted && tileHover.hovered
                        symbol: "eject"
                        symbolSize: 16
                        implicitWidth: 28
                        implicitHeight: 28
                        tip: qsTr("Eject")
                        onClicked: drives.unmount(tile.index)
                    }

                    // --- capacity ---
                    Rectangle {
                        id: bar
                        anchors.left: parent.left
                        anchors.leftMargin: 16
                        anchors.right: parent.right
                        anchors.rightMargin: 16
                        anchors.bottom: capacityLabel.top
                        anchors.bottomMargin: 6
                        visible: tile.mounted && tile.usedRatio > 0
                        height: 6
                        radius: 3
                        color: Theme.alpha(Theme.onSurface, 0.11)

                        Rectangle {
                            width: parent.width * Math.min(tile.usedRatio, 1)
                            height: parent.height
                            radius: parent.radius
                            // Amber past 80%, red past 92% — the same warning
                            // Explorer gives, in this palette's terms.
                            color: tile.usedRatio > 0.92 ? Theme.error
                                 : tile.usedRatio > 0.8 ? Theme.tertiary
                                 : Theme.primary

                            Behavior on width { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
                        }
                    }

                    Text {
                        id: capacityLabel
                        anchors.left: parent.left
                        anchors.leftMargin: 16
                        anchors.right: parent.right
                        anchors.rightMargin: 16
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 12
                        text: tile.capacityText
                        elide: Text.ElideRight
                        font.family: "Google Sans Flex"
                        font.pixelSize: 11
                        color: tile.usedRatio > 0.92 ? Theme.error : Theme.onSurfaceVariant
                    }

                    // Hover from a handler, not the MouseArea: the hover buttons sit on
                    // top of it, and hovering them must not hide them.
                    HoverHandler { id: tileHover }

                    MouseArea {
                        id: tileMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        // Single click, not double: these are tiles, not icons.
                        onClicked: mouse => {
                            if (mouse.button === Qt.RightButton) root.openDriveMenu(tile);
                            else drives.activate(tile.index);
                        }
                    }

                    // Dropping onto a drive moves the files to its root (Ctrl
                    // copies), matching what a drop on a drive means everywhere.
                    DropArea {
                        id: dropTarget
                        anchors.fill: parent
                        keys: ["text/uri-list"]
                        enabled: tile.mounted && tile.path !== ""
                        onDropped: drop => {
                            if (!drop.hasUrls) return;
                            const urls = drop.urls.map(u => u.toString());
                            FileOps.dropInto(urls, tile.path, drop.proposedAction);
                            drop.acceptProposedAction();
                        }
                    }
                }
            }
        }

        Item { width: 1; height: 6; visible: root.cloud.length > 0 }

        // --- Network: cloud drives (rclone FUSE mounts), as Explorer lists
        // mapped network drives under "Network locations". ---
        Text {
            visible: root.cloud.length > 0
            text: qsTr("Network")
            font.family: "Google Sans Flex"
            font.pixelSize: 20
            font.weight: Font.DemiBold
            color: Theme.onSurface
        }

        Flow {
            width: parent.width
            spacing: 14
            visible: root.cloud.length > 0

            Repeater {
                model: root.cloud

                delegate: Rectangle {
                    id: cloudTile
                    required property var modelData
                    readonly property var usage: root.cloudUsage[modelData.path]
                    readonly property real usedRatio: usage && usage.total > 0
                                                      ? (usage.total - usage.free) / usage.total : 0

                    width: 268
                    height: 108
                    radius: 14
                    color: cloudHover.hovered ? Theme.surfaceContainerHigh : Theme.surfaceContainer
                    border.width: 1
                    border.color: Theme.outlineVariant
                    Behavior on color { ColorAnimation { duration: 130 } }

                    Sym {
                        id: cloudIcon
                        anchors.left: parent.left
                        anchors.leftMargin: 16
                        anchors.top: parent.top
                        anchors.topMargin: 16
                        width: 40
                        text: "cloud"
                        size: 38
                        color: Theme.primary
                    }

                    Text {
                        id: cloudName
                        anchors.left: cloudIcon.right
                        anchors.leftMargin: 13
                        anchors.right: parent.right
                        anchors.rightMargin: 12
                        anchors.top: parent.top
                        anchors.topMargin: 17
                        text: cloudTile.modelData.name
                        elide: Text.ElideRight
                        font.family: "Google Sans Flex"
                        font.pixelSize: 14
                        font.weight: Font.DemiBold
                        color: Theme.onSurface
                    }

                    Text {
                        anchors.left: cloudName.left
                        anchors.right: parent.right
                        anchors.rightMargin: 12
                        anchors.top: cloudName.bottom
                        anchors.topMargin: 2
                        text: qsTr("Cloud") + " · " + cloudTile.modelData.type
                        elide: Text.ElideRight
                        font.family: "Google Sans Flex"
                        font.pixelSize: 11
                        color: Theme.onSurfaceVariant
                        opacity: 0.75
                    }

                    Rectangle {
                        anchors.left: parent.left
                        anchors.leftMargin: 16
                        anchors.right: parent.right
                        anchors.rightMargin: 16
                        anchors.bottom: cloudCapacity.top
                        anchors.bottomMargin: 6
                        visible: cloudTile.usedRatio > 0
                        height: 6
                        radius: 3
                        color: Theme.alpha(Theme.onSurface, 0.11)

                        Rectangle {
                            width: parent.width * Math.min(cloudTile.usedRatio, 1)
                            height: parent.height
                            radius: parent.radius
                            color: cloudTile.usedRatio > 0.92 ? Theme.error
                                 : cloudTile.usedRatio > 0.8 ? Theme.tertiary
                                 : Theme.primary
                        }
                    }

                    Text {
                        id: cloudCapacity
                        anchors.left: parent.left
                        anchors.leftMargin: 16
                        anchors.right: parent.right
                        anchors.rightMargin: 16
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 12
                        text: cloudTile.usage && cloudTile.usage.total > 0
                              ? qsTr("%1 free of %2").arg(root.formatSize(cloudTile.usage.free))
                                                     .arg(root.formatSize(cloudTile.usage.total))
                              : qsTr("Connected")
                        elide: Text.ElideRight
                        font.family: "Google Sans Flex"
                        font.pixelSize: 11
                        color: Theme.onSurfaceVariant
                    }

                    HoverHandler { id: cloudHover }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        onClicked: mouse => {
                            if (mouse.button === Qt.RightButton) root.openFolderMenu(cloudTile.modelData.path);
                            else root.navigate(cloudTile.modelData.path);
                        }
                    }
                }
            }
        }

    }
}
