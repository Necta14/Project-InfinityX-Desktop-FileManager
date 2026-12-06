// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import FileManager

/*
 * Back / forward / up, the clickable path trail, and search.
 *
 * The trail doubles as an editable address bar, as in Explorer: clicking any
 * empty part of it swaps the chips for the full path, selected and ready to be
 * copied or replaced. Typing offers directory completions so a deep path does
 * not have to be spelled out in full.
 */
Item {
    id: root

    property string currentPath: ""
    property bool onStartPage: false
    property bool canGoBack: false
    property bool canGoForward: false
    property alias searchText: searchField.text

    property bool editing: false

    function clearSearch() { searchField.text = ""; }
    function focusSearch() { searchField.forceActiveFocus(); searchField.selectAll(); }

    function beginEdit() {
        if (root.onStartPage) return;
        root.editing = true;
        addressField.text = root.currentPath;
        addressField.forceActiveFocus();
        addressField.selectAll();
    }

    function cancelEdit() {
        root.editing = false;
        completions.close();
    }

    function commitEdit() {
        const resolved = FileOps.expandPath(addressField.text, root.currentPath);
        if (resolved === "") {
            root.cancelEdit();
            return;
        }
        if (/^[a-z][a-z0-9+.-]+:/i.test(resolved) && !resolved.startsWith("file:")) {
            // Non-local locations are listed by KIO, not stat()ed here.
            root.cancelEdit();
            root.navigate(resolved);
        } else if (FileOps.isDirectory(resolved)) {
            root.cancelEdit();
            root.navigate(resolved);
        } else if (FileOps.pathExists(resolved)) {
            // A file was typed: open it, and show the folder holding it.
            root.cancelEdit();
            root.navigate(resolved.substring(0, resolved.lastIndexOf("/")) || "/");
            FileOps.openPath(resolved);
        } else {
            root.pathError(resolved);
        }
    }

    function copyAddress() {
        FileOps.copyTextToClipboard(root.currentPath);
        root.addressCopied();
    }

    property bool canGoUp: true

    signal navigate(string path)
    signal back()
    signal forward()
    signal up()
    signal refresh()
    signal addressCopied()
    signal pathError(string path)

    // "/home/user/Downloads" -> [{name, path}, ...], rooted at This PC.
    readonly property var crumbs: {
        const out = [{ name: qsTr("This PC"), path: "" }];
        if (root.onStartPage || root.currentPath === "") return out;

        // Scheme locations (trash:/, smb://host/share…) get one chip for the
        // scheme root and one per segment, never the bogus "/" + "trash:".
        if (PhoneLink.contains(root.currentPath)) {
            out.push({ name: qsTr("Phone"), path: PhoneLink.root + "/" });
            let at = PhoneLink.root;
            for (const part of PhoneLink.displayPath(root.currentPath).split("/").filter(p => p.length > 0)) {
                at += "/" + part;
                out.push({ name: decodeURIComponent(part), path: at });
            }
            return out;
        }

        const scheme = root.currentPath.match(/^([a-z][a-z0-9+.-]*):\/*/i);
        if (scheme && scheme[1] !== "file") {
            const rootUrl = scheme[1] + ":" + (scheme[0].endsWith("//") ? "//" : "/");
            out.push({ name: scheme[1] === "trash" ? qsTr("Trash") : rootUrl, path: rootUrl });
            let acc = rootUrl;
            for (const part of root.currentPath.substring(scheme[0].length).split("/").filter(p => p.length > 0)) {
                acc += (acc.endsWith("/") ? "" : "/") + part;
                out.push({ name: decodeURIComponent(part), path: acc });
            }
            return out;
        }

        // Showcase mode: the demo home is the root, so its real location is not spelled out.
        const demo = Showcase.home;
        if (demo !== "" && (root.currentPath === demo || root.currentPath.startsWith(demo + "/"))) {
            out.push({ name: qsTranslate("PlacesModel", "Home"), path: demo });
            let at = demo;
            for (const part of root.currentPath.substring(demo.length).split("/").filter(p => p.length > 0)) {
                at += "/" + part;
                out.push({ name: part, path: at });
            }
            return out;
        }

        const parts = root.currentPath.split("/").filter(p => p.length > 0);
        let acc = "";
        out.push({ name: "/", path: "/" });
        for (const part of parts) {
            acc += "/" + part;
            out.push({ name: part, path: acc });
        }
        return out;
    }

    implicitHeight: 46

    Row {
        id: navButtons
        anchors.left: parent.left
        anchors.leftMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        spacing: 2

        ToolButton {
            symbol: "arrow_back"
            tip: qsTr("Back  (Alt+Left)")
            enabled: root.canGoBack
            implicitWidth: 32
            onClicked: root.back()
        }
        ToolButton {
            symbol: "arrow_forward"
            tip: qsTr("Forward  (Alt+Right)")
            enabled: root.canGoForward
            implicitWidth: 32
            onClicked: root.forward()
        }
        ToolButton {
            symbol: "arrow_upward"
            tip: qsTr("Up one level  (Alt+Up)")
            enabled: root.canGoUp
            implicitWidth: 32
            onClicked: root.up()
        }
        ToolButton {
            symbol: "refresh"
            tip: qsTr("Refresh  (F5)")
            implicitWidth: 32
            onClicked: root.refresh()
        }
    }

    // --- address bar -------------------------------------------------------

    Rectangle {
        id: pathBar
        anchors.left: navButtons.right
        anchors.leftMargin: 8
        anchors.right: searchBox.left
        anchors.rightMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        height: 32
        radius: 8
        color: Theme.alpha(Theme.onSurface, root.editing ? 0.02 : 0.045)
        border.width: root.editing ? 2 : 0
        border.color: Theme.primary

        // Sits below the chips and catches every click that misses one — that
        // is what turns the trail into an editable field.
        MouseArea {
            anchors.fill: parent
            enabled: !root.editing
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            cursorShape: root.onStartPage ? Qt.ArrowCursor : Qt.IBeamCursor
            onClicked: mouse => {
                if (mouse.button === Qt.RightButton) addressMenu.popup();
                else root.beginEdit();
            }
        }

        // --- chips ---
        ListView {
            id: crumbView
            anchors.left: parent.left
            anchors.leftMargin: 6
            anchors.right: copyButton.left
            anchors.rightMargin: 4
            anchors.verticalCenter: parent.verticalCenter
            height: 26
            orientation: ListView.Horizontal
            clip: true
            visible: !root.editing
            model: root.crumbs
            spacing: 0
            // Not interactive, so a click that misses a chip falls through to
            // the MouseArea underneath instead of being eaten by the flickable.
            interactive: false
            boundsBehavior: Flickable.StopAtBounds

            // A deep path should show its tail, which is the part that matters.
            onCountChanged: Qt.callLater(positionViewAtEnd)
            onWidthChanged: Qt.callLater(positionViewAtEnd)

            WheelHandler {
                onWheel: event => {
                    crumbView.contentX = Math.max(0, Math.min(
                        Math.max(0, crumbView.contentWidth - crumbView.width),
                        crumbView.contentX - event.angleDelta.y));
                }
            }

            delegate: Row {
                id: crumb
                required property var modelData
                required property int index

                readonly property bool last: crumb.index === root.crumbs.length - 1

                anchors.verticalCenter: parent ? parent.verticalCenter : undefined
                spacing: 0

                Item {
                    width: crumbLabel.implicitWidth + 16
                    height: 26
                    anchors.verticalCenter: parent.verticalCenter

                    Rectangle {
                        anchors.fill: parent
                        radius: 6
                        color: Theme.alpha(Theme.onSurface, crumbMouse.containsMouse ? 0.08 : 0)
                    }

                    Text {
                        id: crumbLabel
                        anchors.centerIn: parent
                        text: crumb.modelData.name
                        font.family: "Google Sans Flex"
                        font.pixelSize: 13
                        font.weight: crumb.last ? Font.DemiBold : Font.Normal
                        color: crumb.last ? Theme.onSurface : Theme.onSurfaceVariant
                    }

                    MouseArea {
                        id: crumbMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        cursorShape: Qt.PointingHandCursor
                        onClicked: mouse => {
                            if (mouse.button === Qt.RightButton) addressMenu.popup();
                            else root.navigate(crumb.modelData.path);
                        }
                    }
                }

                Sym {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: !crumb.last
                    text: "chevron_right"
                    size: 15
                    color: Theme.onSurfaceVariant
                    opacity: 0.55
                }
            }
        }

        // --- editable path ---
        TextField {
            id: addressField
            anchors.left: parent.left
            anchors.leftMargin: 10
            anchors.right: copyButton.left
            anchors.rightMargin: 4
            anchors.verticalCenter: parent.verticalCenter
            visible: root.editing
            font.family: "Google Sans Flex"
            font.pixelSize: 13
            color: Theme.onSurface
            background: null
            selectByMouse: true
            selectionColor: Theme.primary
            selectedTextColor: Theme.onPrimary

            onTextEdited: completions.refresh()

            Keys.onEscapePressed: root.cancelEdit()

            Keys.onReturnPressed: {
                // Enter takes the highlighted suggestion if one is picked,
                // otherwise it navigates to whatever was typed.
                if (completions.visible && completionList.currentIndex >= 0) {
                    addressField.text = completionList.currentPath();
                    completions.refresh();
                } else {
                    root.commitEdit();
                }
            }

            Keys.onTabPressed: {
                if (completions.visible && completionList.count > 0) {
                    if (completionList.currentIndex < 0) completionList.currentIndex = 0;
                    addressField.text = completionList.currentPath();
                    completions.refresh();
                }
            }

            Keys.onDownPressed: {
                if (completions.visible && completionList.count > 0)
                    completionList.currentIndex = Math.min(completionList.currentIndex + 1,
                                                           completionList.count - 1);
            }
            Keys.onUpPressed: {
                if (completions.visible)
                    completionList.currentIndex = Math.max(completionList.currentIndex - 1, -1);
            }

            onActiveFocusChanged: {
                // Losing focus abandons the edit, unless the click went into the
                // suggestion list.
                if (!activeFocus && !completions.activeFocus) root.cancelEdit();
            }
        }

        ToolButton {
            id: copyButton
            anchors.right: parent.right
            anchors.rightMargin: 2
            anchors.verticalCenter: parent.verticalCenter
            visible: !root.onStartPage
            symbol: "content_copy"
            symbolSize: 15
            tip: qsTr("Copy this location")
            implicitWidth: 28
            implicitHeight: 26
            onClicked: root.copyAddress()
        }

        // --- completion list ---
        Popup {
            id: completions

            function refresh() {
                // Completions resolve against the folder being viewed — the
                // same base Enter navigates against — not against $HOME.
                const list = FileOps.completePath(addressField.text, 12, root.currentPath);
                completionList.model = list;
                completionList.currentIndex = -1;
            }

            y: pathBar.height + 4
            width: pathBar.width
            padding: 5
            closePolicy: Popup.NoAutoClose
            // The one open/close mechanism: driving this with imperative
            // open()/close() as well made the binding fight the calls.
            visible: root.editing && completionList.count > 0

            background: MenuSurface {}

            contentItem: ListView {
                id: completionList

                function currentPath() {
                    return completionList.currentIndex >= 0
                        ? completionList.model[completionList.currentIndex] + "/"
                        : addressField.text;
                }

                implicitHeight: Math.min(contentHeight, 240)
                clip: true
                model: []
                currentIndex: -1
                boundsBehavior: Flickable.StopAtBounds
                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                delegate: Item {
                    id: suggestion
                    required property string modelData
                    required property int index

                    width: completionList.width
                    height: 30

                    Rectangle {
                        anchors.fill: parent
                        anchors.margins: 1
                        radius: 7
                        color: completionList.currentIndex === suggestion.index
                               ? Theme.secondaryContainer
                               : Theme.alpha(Theme.onSurface, suggestionMouse.containsMouse ? 0.07 : 0)
                    }

                    Sym {
                        id: suggestionIcon
                        anchors.left: parent.left
                        anchors.leftMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        text: "folder"
                        size: 16
                        color: Theme.onSurfaceVariant
                    }

                    Text {
                        anchors.left: suggestionIcon.right
                        anchors.leftMargin: 9
                        anchors.right: parent.right
                        anchors.rightMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        text: suggestion.modelData
                        elide: Text.ElideLeft
                        font.family: "Google Sans Flex"
                        font.pixelSize: 12
                        color: Theme.onSurface
                    }

                    MouseArea {
                        id: suggestionMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            root.cancelEdit();
                            root.navigate(suggestion.modelData);
                        }
                    }
                }
            }
        }
    }

    Menu {
        id: addressMenu
        background: MenuSurface { implicitWidth: 230 }

        MenuEntry {
            text: qsTr("Copy address")
            symbol: "content_copy"
            enabled: !root.onStartPage
            onTriggered: root.copyAddress()
        }
        MenuEntry {
            text: qsTr("Edit address")
            symbol: "edit"
            shortcutHint: "Ctrl+L"
            enabled: !root.onStartPage
            onTriggered: root.beginEdit()
        }
        MenuEntry {
            text: qsTr("Paste and go")
            symbol: "content_paste_go"
            onTriggered: {
                root.beginEdit();
                addressField.selectAll();
                addressField.paste();
                root.commitEdit();
            }
        }

        MenuSeparator {
            contentItem: Rectangle { implicitHeight: 1; color: Theme.outlineVariant; opacity: 0.55 }
        }

        MenuEntry {
            text: qsTr("Open terminal here")
            symbol: "terminal"
            enabled: !root.onStartPage
            onTriggered: FileOps.openTerminalAt(root.currentPath)
        }
    }

    // --- search ------------------------------------------------------------

    Rectangle {
        id: searchBox
        anchors.right: parent.right
        anchors.rightMargin: 10
        anchors.verticalCenter: parent.verticalCenter
        width: 250
        height: 32
        radius: 8
        color: Theme.alpha(Theme.onSurface, 0.045)
        border.width: searchField.activeFocus ? 2 : 0
        border.color: Theme.primary

        Sym {
            id: searchIcon
            anchors.left: parent.left
            anchors.leftMargin: 8
            anchors.verticalCenter: parent.verticalCenter
            text: "search"
            size: 17
            color: Theme.onSurfaceVariant
        }

        TextField {
            id: searchField
            anchors.left: searchIcon.right
            anchors.leftMargin: 6
            anchors.right: clearButton.visible ? clearButton.left : parent.right
            anchors.rightMargin: 6
            anchors.verticalCenter: parent.verticalCenter
            placeholderText: qsTr("Search everything  (Ctrl+F)")
            placeholderTextColor: Theme.alpha(Theme.onSurfaceVariant, 0.7)
            font.family: "Google Sans Flex"
            font.pixelSize: 13
            color: Theme.onSurface
            background: null
            selectByMouse: true
            selectionColor: Theme.primary
            selectedTextColor: Theme.onPrimary

            Keys.onEscapePressed: {
                text = "";
                focus = false;
            }
        }

        ToolButton {
            id: clearButton
            anchors.right: parent.right
            anchors.rightMargin: 3
            anchors.verticalCenter: parent.verticalCenter
            visible: searchField.text !== ""
            symbol: "close"
            symbolSize: 15
            implicitWidth: 26
            implicitHeight: 26
            onClicked: searchField.text = ""
        }
    }
}
