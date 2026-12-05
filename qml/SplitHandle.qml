// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
import QtQuick
import FileManager

/*
 * Draggable divider between panes.
 *
 * The visible rule stays hairline-thin, but the grab area is deliberately wider
 * than it looks — a one-pixel target is miserable to hit, so the handle reaches
 * a few pixels into both panes without appearing to.
 */
Item {
    id: handle

    property int minimum: 160
    property int maximum: 520
    property int value: 240
    // -1 when dragging right shrinks the pane (a divider on the pane's right),
    // +1 when it grows it (a divider on the pane's left).
    property int direction: -1

    implicitWidth: 1
    width: 1

    Rectangle {
        anchors.fill: parent
        color: Theme.outlineVariant
        opacity: 0.5
    }

    Rectangle {
        anchors.centerIn: parent
        width: 2
        height: parent.height
        color: Theme.primary
        opacity: drag.drag.active ? 0.9 : (drag.containsMouse ? 0.45 : 0)
        Behavior on opacity { NumberAnimation { duration: 120 } }
    }

    MouseArea {
        id: drag
        anchors.verticalCenter: parent.verticalCenter
        anchors.horizontalCenter: parent.horizontalCenter
        width: 9
        height: parent.height
        hoverEnabled: true
        cursorShape: Qt.SplitHCursor

        property int startValue: 0
        property real startX: 0

        onPressed: mouse => {
            drag.startValue = handle.value;
            drag.startX = mapToItem(null, mouse.x, 0).x;
        }

        onPositionChanged: mouse => {
            if (!pressed) return;
            const nowX = mapToItem(null, mouse.x, 0).x;
            const delta = (nowX - drag.startX) * (handle.direction === -1 ? 1 : -1);
            handle.value = Math.max(handle.minimum,
                                    Math.min(handle.maximum, drag.startValue + delta));
        }

        // Double-click restores the default width, as in most split views.
        onDoubleClicked: handle.value = Math.round((handle.minimum + handle.maximum) / 3)
    }
}
