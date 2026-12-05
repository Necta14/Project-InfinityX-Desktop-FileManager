// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
import QtQuick
import FileManager

// Transient status message. Errors persist longer than confirmations, since a
// failure is the one you actually need time to read.
Rectangle {
    id: root

    property bool isError: false
    property string message: ""

    function show(text, error) {
        root.message = text;
        root.isError = error === true;
        root.opacity = 1;
        hideTimer.interval = root.isError ? 6000 : 2600;
        hideTimer.restart();
    }

    visible: opacity > 0
    opacity: 0
    radius: 10
    clip: true
    color: root.isError ? Theme.errorContainer : Theme.secondaryContainer
    implicitWidth: Math.min(bannerIcon.width + bannerText.implicitWidth + 9 + 32,
                            parent ? parent.width - 48 : 480)
    implicitHeight: 44

    Behavior on opacity {
        NumberAnimation { duration: 180; easing.type: Easing.OutQuad }
    }

    Timer {
        id: hideTimer
        onTriggered: root.opacity = 0
    }

    // Anchored, not centred: elide only fires on a Text with a bounded width,
    // so long KIO error strings used to hang outside the pill on both sides.
    Sym {
        id: bannerIcon
        anchors.left: parent.left
        anchors.leftMargin: 16
        anchors.verticalCenter: parent.verticalCenter
        text: root.isError ? "error" : "check_circle"
        size: 19
        color: root.isError ? Theme.onErrorContainer : Theme.onSecondaryContainer
    }

    Text {
        id: bannerText
        anchors.left: bannerIcon.right
        anchors.leftMargin: 9
        anchors.right: parent.right
        anchors.rightMargin: 16
        anchors.verticalCenter: parent.verticalCenter
        text: root.message
        elide: Text.ElideRight
        font.family: "Google Sans Flex"
        font.pixelSize: 13
        color: root.isError ? Theme.onErrorContainer : Theme.onSecondaryContainer
    }

    MouseArea {
        anchors.fill: parent
        onClicked: root.opacity = 0
    }
}
