// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
import QtQuick
import QtQuick.Shapes
import FileManager

/*
 * Copy, move, compress and extract progress as one floating bubble.
 *
 * At rest it is a small circle in the corner with a progress ring around the
 * operation's icon. It grows into a card with one row per operation — what
 * is being copied where, the file in flight, bytes, speed, time left and a
 * cancel button — and the errors that operations ran into. It opens by itself
 * when something starts or fails, folds back after a moment, and goes away
 * once everything is done and every error has been read.
 */
Item {
    id: bubble

    // --- what is going on ----------------------------------------------------

    readonly property var transfers: FileOps.transfers
    readonly property bool archiving: Archiver.busy
    readonly property int runningCount: bubble.transfers.filter(t => !t.done).length + (bubble.archiving ? 1 : 0)
    readonly property int rowCount: bubble.transfers.length + (bubble.archiving ? 1 : 0) + finishedArchives.count
    readonly property bool hasErrors: errors.count > 0
    readonly property bool active: bubble.rowCount > 0 || bubble.hasErrors

    // 0..1 across everything still running; -1 when nothing reports a figure.
    readonly property real overall: {
        let sum = 0, n = 0;
        for (const t of bubble.transfers) if (!t.done) { sum += t.percent; ++n; }
        if (bubble.archiving && Archiver.progress >= 0) { sum += Archiver.progress; ++n; }
        if (n === 0) return bubble.runningCount > 0 ? -1 : 1;
        return sum / n / 100;
    }

    readonly property string mainSymbol: {
        if (bubble.runningCount === 0) return bubble.hasErrors ? "error" : "check";
        if (bubble.archiving && bubble.transfers.filter(t => !t.done).length === 0)
            return Archiver.extracting ? "unarchive" : "folder_zip";
        const t = bubble.transfers.find(x => !x.done);
        return t && t.move ? "drive_file_move" : "content_copy";
    }

    property bool expanded: false
    // Folded automatically a few seconds after opening by itself, unless the
    // pointer is on it or an error is waiting to be read.
    property bool autoOpened: false

    ListModel { id: errors }

    // Finished compress/extract jobs linger as "Done" rows, like transfers do.
    ListModel { id: finishedArchives }
    Timer {
        id: archiveLinger
        interval: 3500
        onTriggered: finishedArchives.clear()
    }

    function format(bytes) {
        return Qt.locale().formattedDataSize(bytes, 1, Locale.DataSizeTraditionalFormat);
    }

    function timeLeft(t) {
        if (!t.speed || !t.total || t.processed >= t.total) return "";
        const s = Math.round((t.total - t.processed) / t.speed);
        if (s < 60) return qsTr("%1 s left").arg(s);
        if (s < 3600) return qsTr("%1 min left").arg(Math.round(s / 60));
        return qsTr("%1 h %2 min left").arg(Math.floor(s / 3600)).arg(Math.round((s % 3600) / 60));
    }

    function popOpen() {
        bubble.expanded = true;
        bubble.autoOpened = true;
        foldTimer.restart();
    }

    onRunningCountChanged: if (bubble.runningCount > 0 && !bubble.expanded) bubble.popOpen()
    onActiveChanged: if (!bubble.active) bubble.expanded = false

    Timer {
        id: foldTimer
        interval: 3200
        onTriggered: {
            if (bubble.autoOpened && !hover.hovered && !bubble.hasErrors) bubble.expanded = false;
            bubble.autoOpened = false;
        }
    }

    Connections {
        target: FileOps
        function onTransferFailed(title, message) {
            errors.append({ title: title !== "" ? title : qsTr("Transfer"), message: message });
            bubble.expanded = true;
        }
    }
    Connections {
        target: Archiver
        function onFinished(resultPath, wasExtraction) {
            finishedArchives.append({
                label: (wasExtraction ? qsTr("Extracted to %1") : qsTr("Created %1")).arg(resultPath.split("/").pop()),
                extraction: wasExtraction
            });
            archiveLinger.restart();
        }
        function onFailed(title, message) {
            errors.append({ title: title, message: message });
            bubble.expanded = true;
        }
    }

    // --- shape -------------------------------------------------------------

    width: card.width
    height: card.height
    visible: bubble.active || card.opacity > 0

    HoverHandler { id: hover }

    Rectangle {
        id: card
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        width: bubble.expanded ? 372 : 56
        height: bubble.expanded ? Math.min(contentColumn.implicitHeight + 24, 460) : 56
        radius: bubble.expanded ? 20 : 28
        color: Theme.surfaceContainerHigh
        border.width: 1
        border.color: bubble.hasErrors && !bubble.expanded ? Theme.error : Theme.outlineVariant
        opacity: bubble.active ? 1 : 0
        scale: bubble.active ? 1 : 0.5
        clip: true

        Behavior on width { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }
        Behavior on height { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }
        Behavior on radius { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }
        Behavior on opacity { NumberAnimation { duration: 180 } }
        Behavior on scale { NumberAnimation { duration: 220; easing.type: Easing.OutBack } }

        // Soft elevation, as on the menus.
        Rectangle {
            anchors.fill: parent
            anchors.margins: -1
            radius: parent.radius + 1
            color: "transparent"
            border.width: 1
            border.color: Theme.alpha(Theme.shadow, 0.08)
            z: -1
        }

        // --- collapsed: icon inside a progress ring ---
        Item {
            id: dot
            width: 56
            height: 56
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            opacity: bubble.expanded ? 0 : 1
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: 140 } }

            ProgressRing {
                anchors.centerIn: parent
                size: 44
                value: bubble.overall
                color: bubble.hasErrors && bubble.runningCount === 0 ? Theme.error : Theme.primary
            }

            Sym {
                anchors.centerIn: parent
                text: bubble.mainSymbol
                size: 20
                color: bubble.hasErrors && bubble.runningCount === 0 ? Theme.error : Theme.primary
            }

            // How many things are going on, when more than one.
            Rectangle {
                visible: bubble.runningCount + errors.count > 1
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 3
                width: Math.max(18, badgeText.implicitWidth + 8)
                height: 18
                radius: 9
                color: bubble.hasErrors ? Theme.error : Theme.primary

                Text {
                    id: badgeText
                    anchors.centerIn: parent
                    text: bubble.runningCount + errors.count
                    font.family: "Google Sans Flex"
                    font.pixelSize: 10
                    font.weight: Font.DemiBold
                    color: bubble.hasErrors ? Theme.onError : Theme.onPrimary
                }
            }

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: { bubble.autoOpened = false; bubble.expanded = true; }
            }
        }

        // --- expanded: the card ---
        Flickable {
            anchors.fill: parent
            anchors.margins: 12
            contentHeight: contentColumn.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            opacity: bubble.expanded ? 1 : 0
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: 180 } }

            Column {
                id: contentColumn
                width: 348
                spacing: 10

                Item {
                    width: parent.width
                    height: 30

                    Text {
                        anchors.left: parent.left
                        anchors.leftMargin: 4
                        anchors.verticalCenter: parent.verticalCenter
                        text: bubble.runningCount > 0 ? qsTr("Operations in progress (%1)").arg(bubble.runningCount)
                            : bubble.hasErrors ? qsTr("Problems") : qsTr("Done")
                        font.family: "Google Sans Flex"
                        font.pixelSize: 14
                        font.weight: Font.DemiBold
                        color: Theme.onSurface
                    }

                    ToolButton {
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        symbol: "expand_more"
                        symbolSize: 18
                        implicitWidth: 30
                        implicitHeight: 30
                        tip: qsTr("Minimize")
                        onClicked: { bubble.autoOpened = false; bubble.expanded = false; }
                    }
                }

                // One row per copy/move.
                Repeater {
                    model: bubble.transfers
                    delegate: OperationRow {
                        required property var modelData
                        symbol: modelData.done ? "check" : (modelData.move ? "drive_file_move" : "content_copy")
                        title: modelData.done ? (modelData.move ? qsTr("Moved") : qsTr("Copied")) + " → " + modelData.destination
                                              : modelData.text
                        detail: modelData.done ? "" : "→ " + modelData.destination
                                + (modelData.current !== "" ? " · " + modelData.current : "")
                        progress: modelData.done ? 1 : (modelData.percent > 0 ? modelData.percent / 100 : -1)
                        stats: {
                            if (modelData.done) return qsTr("Finished");
                            const bits = [];
                            if (modelData.percent > 0) bits.push(modelData.percent + "%");
                            if (modelData.total > 0)
                                bits.push(qsTr("%1 of %2").arg(bubble.format(modelData.processed)).arg(bubble.format(modelData.total)));
                            if (modelData.speed > 0) bits.push(bubble.format(modelData.speed) + "/s");
                            const left = bubble.timeLeft(modelData);
                            if (left !== "") bits.push(left);
                            return bits.length > 0 ? bits.join(" · ") : qsTr("Preparing…");
                        }
                        done: modelData.done
                        onCancelRequested: FileOps.cancelTransferId(modelData.id)
                    }
                }

                // The archive job, if one runs.
                OperationRow {
                    visible: bubble.archiving
                    symbol: Archiver.extracting ? "unarchive" : "folder_zip"
                    title: (Archiver.extracting ? qsTr("Extracting to “%1”") : qsTr("Compressing “%1”")).arg(Archiver.subject)
                    detail: Archiver.currentFile
                    progress: Archiver.progress >= 0 ? Archiver.progress / 100 : -1
                    stats: Archiver.progress >= 0 ? Archiver.progress + "%" : qsTr("Working…")
                    onCancelRequested: Archiver.cancel()
                }

                Repeater {
                    model: finishedArchives
                    delegate: OperationRow {
                        required property string label
                        symbol: "check"
                        title: label
                        detail: ""
                        progress: 1
                        stats: qsTr("Finished")
                        done: true
                    }
                }

                // Errors, kept until read.
                Repeater {
                    model: errors
                    delegate: Rectangle {
                        id: errRow
                        required property int index
                        required property string title
                        required property string message
                        width: contentColumn.width
                        height: errColumn.implicitHeight + 18
                        radius: 12
                        color: Theme.alpha(Theme.error, 0.10)
                        border.width: 1
                        border.color: Theme.alpha(Theme.error, 0.35)

                        Sym {
                            id: errIcon
                            anchors.left: parent.left
                            anchors.leftMargin: 11
                            anchors.top: parent.top
                            anchors.topMargin: 10
                            text: "error"
                            size: 18
                            color: Theme.error
                        }

                        Column {
                            id: errColumn
                            anchors.left: errIcon.right
                            anchors.leftMargin: 10
                            anchors.right: dismiss.left
                            anchors.rightMargin: 4
                            anchors.top: parent.top
                            anchors.topMargin: 9
                            spacing: 2

                            Text {
                                width: parent.width
                                text: errRow.title
                                elide: Text.ElideRight
                                font.family: "Google Sans Flex"
                                font.pixelSize: 12
                                font.weight: Font.DemiBold
                                color: Theme.error
                            }
                            Text {
                                width: parent.width
                                text: errRow.message
                                wrapMode: Text.Wrap
                                font.family: "Google Sans Flex"
                                font.pixelSize: 12
                                color: Theme.onSurface
                            }
                        }

                        ToolButton {
                            id: dismiss
                            anchors.right: parent.right
                            anchors.rightMargin: 4
                            anchors.top: parent.top
                            anchors.topMargin: 4
                            symbol: "close"
                            symbolSize: 15
                            implicitWidth: 28
                            implicitHeight: 28
                            tip: qsTr("Dismiss")
                            onClicked: errors.remove(errRow.index)
                        }
                    }
                }

                ToolButton {
                    visible: errors.count > 1
                    anchors.right: parent.right
                    label: qsTr("Clear all")
                    symbol: "delete_sweep"
                    onClicked: errors.clear()
                }
            }
        }
    }

    // --- pieces ----------------------------------------------------------------

    // A ring; value 0..1, or -1 for "working, no figure yet" (a spinning arc).
    component ProgressRing: Item {
        id: ring
        property real size: 44
        property real value: 0
        property color color: Theme.primary
        width: size
        height: size

        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
                strokeColor: Theme.alpha(ring.color, 0.18)
                strokeWidth: 3.5
                fillColor: "transparent"
                PathAngleArc {
                    centerX: ring.size / 2; centerY: ring.size / 2
                    radiusX: ring.size / 2 - 2; radiusY: ring.size / 2 - 2
                    startAngle: 0; sweepAngle: 360
                }
            }
            ShapePath {
                strokeColor: ring.color
                strokeWidth: 3.5
                fillColor: "transparent"
                capStyle: ShapePath.RoundCap
                PathAngleArc {
                    centerX: ring.size / 2; centerY: ring.size / 2
                    radiusX: ring.size / 2 - 2; radiusY: ring.size / 2 - 2
                    startAngle: -90
                    sweepAngle: ring.value < 0 ? 90 : 360 * Math.max(0.02, Math.min(1, ring.value))
                    Behavior on sweepAngle { NumberAnimation { duration: 240 } }
                }
            }
            RotationAnimation on rotation {
                running: ring.value < 0 && ring.visible
                from: 0; to: 360; duration: 1100
                loops: Animation.Infinite
            }
        }
    }

    component OperationRow: Rectangle {
        id: row
        property string symbol: "content_copy"
        property string title: ""
        property string detail: ""
        property string stats: ""
        property real progress: -1
        property bool done: false
        signal cancelRequested()

        width: contentColumn.width
        height: 74
        radius: 12
        color: Theme.surfaceContainer

        Rectangle {
            id: rowIcon
            anchors.left: parent.left
            anchors.leftMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            width: 36
            height: 36
            radius: 18
            color: row.done ? Theme.alpha(Theme.primary, 0.16) : Theme.secondaryContainer

            Sym {
                anchors.centerIn: parent
                text: row.symbol
                size: 18
                color: Theme.primary
            }
        }

        Column {
            anchors.left: rowIcon.right
            anchors.leftMargin: 11
            anchors.right: cancel.visible ? cancel.left : parent.right
            anchors.rightMargin: 8
            anchors.verticalCenter: parent.verticalCenter
            spacing: 4

            Text {
                width: parent.width
                text: row.title
                elide: Text.ElideRight
                font.family: "Google Sans Flex"
                font.pixelSize: 12
                font.weight: Font.DemiBold
                color: Theme.onSurface
            }
            Text {
                width: parent.width
                visible: row.detail !== ""
                text: row.detail
                elide: Text.ElideMiddle
                font.family: "Google Sans Flex"
                font.pixelSize: 11
                color: Theme.onSurfaceVariant
            }

            // Bar, or a sliding segment while there is no percentage yet.
            Rectangle {
                width: parent.width
                height: 5
                radius: 3
                clip: true
                color: Theme.alpha(Theme.onSurface, 0.10)

                Rectangle {
                    visible: row.progress >= 0
                    width: parent.width * Math.max(0, Math.min(1, row.progress))
                    height: parent.height
                    radius: 3
                    color: Theme.primary
                    Behavior on width { NumberAnimation { duration: 220 } }
                }
                Rectangle {
                    id: slider
                    visible: row.progress < 0
                    width: parent.width * 0.3
                    height: parent.height
                    radius: 3
                    color: Theme.primary
                    NumberAnimation on x {
                        running: slider.visible
                        from: -slider.width; to: slider.parent.width
                        duration: 1200
                        loops: Animation.Infinite
                    }
                }
            }

            Text {
                width: parent.width
                text: row.stats
                elide: Text.ElideRight
                font.family: "Google Sans Flex"
                font.pixelSize: 11
                color: Theme.onSurfaceVariant
                font.features: { "tnum": 1 }
            }
        }

        ToolButton {
            id: cancel
            visible: !row.done
            anchors.right: parent.right
            anchors.rightMargin: 6
            anchors.verticalCenter: parent.verticalCenter
            symbol: "close"
            symbolSize: 16
            implicitWidth: 30
            implicitHeight: 30
            tip: qsTr("Cancel")
            onClicked: row.cancelRequested()
        }
    }
}
