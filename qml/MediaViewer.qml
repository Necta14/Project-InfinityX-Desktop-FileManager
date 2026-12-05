// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Window
import QtMultimedia
import QtQuick3D
import QtQuick3D.AssetUtils
import QtQuick3D.Helpers
import FileManager

Popup {
    id: viewer

    property var paths: []
    property int currentIndex: 0
    property real imageZoom: 1
    property real imageRotation: 0
    property real panX: 0
    property real panY: 0
    property bool controlsVisible: true
    property bool controlsPinned: false
    property bool viewerOwnsFullscreen: false
    property int savedWindowVisibility: Window.Windowed
    readonly property var hostWindow: viewer.Window.window
    readonly property string currentPath: paths.length > 0 && currentIndex >= 0 ? paths[currentIndex] : ""
    readonly property string kind: FileOps.mediaKind(currentPath)
    readonly property bool isVideo: kind === "video"
    readonly property bool isModel: kind === "model"
    readonly property bool isImage: !isVideo && !isModel
    property bool modelAutoRotate: true
    readonly property bool playing: player.playbackState === MediaPlayer.PlayingState
    readonly property bool ended: player.mediaStatus === MediaPlayer.EndOfMedia

    // Deliberately dark viewer chrome, derived from the active theme palette.
    // In dark mode the app surfaces are already dark, so use them directly;
    // in light mode derive dark chrome from the inverse surface / scrim.
    readonly property color chromeBg: Theme.darkMode
        ? Theme.surfaceContainerHigh
        : Theme.mix(Theme.inverseSurface, Theme.scrim, 0.25)
    readonly property color chromeFg: Theme.darkMode ? Theme.onSurface : Theme.inverseOnSurface
    readonly property color chromeSubtle: Theme.alpha(chromeFg, 0.75)
    readonly property color accent: Theme.darkMode ? Theme.primary : Theme.inversePrimary

    function fileUrl(path) {
        if (path === "") return "";
        return "file://" + path.split("/").map(encodeURIComponent).join("/");
    }

    function openFor(path, availablePaths) {
        paths = availablePaths && availablePaths.length ? availablePaths : [path];
        currentIndex = Math.max(0, paths.indexOf(path));
        imageZoom = 1;
        imageRotation = 0;
        panX = 0;
        panY = 0;
        controlsVisible = true;
        open();
        forceActiveFocus();
        if (isVideo) player.play();
    }

    function step(delta) {
        if (paths.length < 2) return;
        player.stop();
        currentIndex = (currentIndex + delta + paths.length) % paths.length;
        imageZoom = 1;
        imageRotation = 0;
        panX = 0;
        panY = 0;
        showControls();
        if (isVideo) player.play();
    }

    onImageZoomChanged: {
        if (imageZoom <= 1) {
            panX = 0;
            panY = 0;
        }
    }

    function showControls() {
        controlsVisible = true;
        if (isVideo && playing) hideControlsTimer.restart();
    }

    function togglePlayback() {
        if (!isVideo) return;
        if (ended) player.setPosition(0);
        playing ? player.pause() : player.play();
        showControls();
    }

    function seekBy(milliseconds) {
        if (!isVideo || !player.seekable) return;
        player.setPosition(Math.max(0, Math.min(player.duration, player.position + milliseconds)));
        showControls();
    }

    function restoreWindowMode() {
        if (!viewerOwnsFullscreen || !hostWindow) return;
        viewerOwnsFullscreen = false;
        if (savedWindowVisibility === Window.Maximized) hostWindow.showMaximized();
        else if (savedWindowVisibility === Window.Minimized) hostWindow.showMinimized();
        else hostWindow.showNormal();
    }

    function toggleFullscreen() {
        if (!hostWindow) return;
        if (viewerOwnsFullscreen) {
            restoreWindowMode();
        } else {
            savedWindowVisibility = hostWindow.visibility;
            viewerOwnsFullscreen = true;
            hostWindow.showFullScreen();
        }
        showControls();
    }

    function formatTime(ms) {
        const total = Math.max(0, Math.floor(ms / 1000));
        const hours = Math.floor(total / 3600);
        const minutes = Math.floor((total % 3600) / 60);
        const seconds = total % 60;
        const mm = hours > 0 && minutes < 10 ? "0" + minutes : String(minutes);
        return (hours > 0 ? hours + ":" : "") + mm + ":" + (seconds < 10 ? "0" : "") + seconds;
    }

    parent: Overlay.overlay
    anchors.centerIn: parent
    width: parent ? parent.width - 28 : 1000
    height: parent ? parent.height - 28 : 700
    modal: true
    focus: true
    padding: 0
    closePolicy: Popup.CloseOnEscape

    onOpened: showControls()
    onClosed: {
        player.stop();
        restoreWindowMode();
    }

    Keys.onPressed: event => {
        if (event.key === Qt.Key_Escape) {
            viewer.close();
            event.accepted = true;
            return;
        }
        if (!viewer.isVideo) {
            switch (event.key) {
            case Qt.Key_Left:
                viewer.step(-1); break;
            case Qt.Key_Right:
                viewer.step(1); break;
            case Qt.Key_Plus:
            case Qt.Key_Equal:
                viewer.imageZoom = Math.min(8, viewer.imageZoom * 1.2); break;
            case Qt.Key_Minus:
                viewer.imageZoom = Math.max(0.25, viewer.imageZoom / 1.2); break;
            case Qt.Key_0:
                viewer.imageZoom = 1; break;
            case Qt.Key_Space:
                // Quick look: the key that opened it closes it.
                viewer.close(); break;
            default:
                return;
            }
            event.accepted = true;
            return;
        }
        switch (event.key) {
        case Qt.Key_Space:
        case Qt.Key_K:
            viewer.togglePlayback(); break;
        case Qt.Key_Left:
            viewer.seekBy(-10000); break;
        case Qt.Key_Right:
            viewer.seekBy(10000); break;
        case Qt.Key_J:
            viewer.seekBy(-10000); break;
        case Qt.Key_L:
            viewer.seekBy(10000); break;
        case Qt.Key_Up:
            volumeSlider.value = Math.min(1, volumeSlider.value + 0.05); break;
        case Qt.Key_Down:
            volumeSlider.value = Math.max(0, volumeSlider.value - 0.05); break;
        case Qt.Key_M:
            audio.muted = !audio.muted; break;
        case Qt.Key_F:
            viewer.toggleFullscreen(); break;
        case Qt.Key_Home:
            player.setPosition(0); break;
        case Qt.Key_End:
            player.setPosition(player.duration); break;
        default:
            return;
        }
        viewer.showControls();
        event.accepted = true;
    }

    enter: Transition {
        ParallelAnimation {
            NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 170; easing.type: Easing.OutCubic }
            NumberAnimation { property: "scale"; from: 0.97; to: 1; duration: 190; easing.type: Easing.OutCubic }
        }
    }
    exit: Transition {
        ParallelAnimation {
            NumberAnimation { property: "opacity"; to: 0; duration: 120 }
            NumberAnimation { property: "scale"; to: 0.985; duration: 120 }
        }
    }

    background: Rectangle {
        color: Theme.alpha(Theme.mix(Theme.scrim, Theme.surface, 0.12), 0.95)
        radius: viewer.viewerOwnsFullscreen ? 0 : 18
        border.width: viewer.viewerOwnsFullscreen ? 0 : 1
        border.color: Theme.alpha(viewer.chromeFg, 0.16)
        Behavior on radius { NumberAnimation { duration: 140 } }
    }
    Overlay.modal: Rectangle { color: Theme.alpha(Theme.scrim, 0.6) }

    Timer {
        id: hideControlsTimer
        interval: 2600
        onTriggered: {
            if (viewer.isVideo && viewer.playing && !viewer.controlsPinned)
                viewer.controlsVisible = false;
        }
    }

    MediaPlayer {
        id: player
        source: viewer.isVideo ? viewer.fileUrl(viewer.currentPath) : ""
        audioOutput: AudioOutput { id: audio; volume: volumeSlider.value }
        videoOutput: videoOutput
        onPlaybackStateChanged: {
            if (playbackState === MediaPlayer.PlayingState) hideControlsTimer.restart();
            else viewer.controlsVisible = true;
        }
        onMediaStatusChanged: {
            if (mediaStatus === MediaPlayer.EndOfMedia || mediaStatus === MediaPlayer.InvalidMedia)
                viewer.controlsVisible = true;
        }
    }

    Item {
        anchors.fill: parent

        Item {
            id: stage
            anchors.fill: parent
            clip: true

            Image {
                id: fullImage
                anchors.centerIn: parent
                anchors.horizontalCenterOffset: viewer.panX
                anchors.verticalCenterOffset: viewer.panY
                // Quarter turns swap the box's sides, so a portrait-rotated
                // landscape photo fits the stage instead of being clipped.
                readonly property bool sideways: Math.abs(Math.round(viewer.imageRotation / 90)) % 2 === 1
                width: sideways ? parent.height - 96 : parent.width - 40
                height: sideways ? parent.width - 40 : parent.height - 96
                visible: viewer.isImage
                source: viewer.isImage ? viewer.fileUrl(viewer.currentPath) : ""
                sourceSize.width: Math.round(Screen.width * 2)
                sourceSize.height: Math.round(Screen.height * 2)
                fillMode: Image.PreserveAspectFit
                asynchronous: true
                smooth: true
                mipmap: true
                scale: viewer.imageZoom
                rotation: viewer.imageRotation
                transformOrigin: Item.Center
                Behavior on scale { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                Behavior on rotation { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }

                WheelHandler {
                    onWheel: event => {
                        viewer.imageZoom = Math.max(0.25, Math.min(8,
                            viewer.imageZoom * (event.angleDelta.y > 0 ? 1.12 : 0.89)));
                    }
                }

                DragHandler {
                    target: null
                    enabled: viewer.isImage && viewer.imageZoom > 1
                    onTranslationChanged: delta => {
                        const maxPanX = Math.max(0, (fullImage.width * viewer.imageZoom - stage.width) / 2 + 48);
                        const maxPanY = Math.max(0, (fullImage.height * viewer.imageZoom - stage.height) / 2 + 48);
                        viewer.panX = Math.max(-maxPanX, Math.min(maxPanX, viewer.panX + delta.x));
                        viewer.panY = Math.max(-maxPanY, Math.min(maxPanY, viewer.panY + delta.y));
                    }
                }
            }

            // --- 3D model stage -------------------------------------------
            // glTF goes through Quick3D's RuntimeLoader; OBJ and STL through
            // our own MeshGeometry parser. Orbit with the left mouse button,
            // pan with the right, zoom with the wheel (OrbitCameraController).
            Loader {
                id: modelStage
                anchors.fill: parent
                active: viewer.isModel && viewer.opened
                visible: active

                sourceComponent: Item {
                    id: modelRoot
                    readonly property bool useRuntimeLoader: {
                        const lower = viewer.currentPath.toLowerCase();
                        return lower.endsWith(".glb") || lower.endsWith(".gltf");
                    }
                    readonly property int triangleCount: meshGeo.valid ? meshGeo.triangleCount : 0
                    readonly property bool meshFailed: !useRuntimeLoader && !meshGeo.valid && viewer.currentPath !== ""

                    MeshGeometry {
                        id: meshGeo
                        source: (!modelRoot.useRuntimeLoader && viewer.isModel)
                                ? viewer.fileUrl(viewer.currentPath) : ""
                    }

                    View3D {
                        id: view3d
                        anchors.fill: parent

                        environment: SceneEnvironment {
                            clearColor: viewer.chromeBg
                            backgroundMode: SceneEnvironment.Color
                            antialiasingMode: SceneEnvironment.MSAA
                            antialiasingQuality: SceneEnvironment.High
                        }

                        DirectionalLight {
                            eulerRotation.x: -35
                            eulerRotation.y: -30
                            brightness: 1.1
                        }
                        DirectionalLight {
                            eulerRotation.x: 25
                            eulerRotation.y: 140
                            brightness: 0.45
                        }

                        Node {
                            id: orbitOrigin

                            Node {
                                id: modelSpinner

                                NumberAnimation on eulerRotation.y {
                                    running: viewer.modelAutoRotate && viewer.isModel
                                    loops: Animation.Infinite
                                    from: 0
                                    to: 360
                                    duration: 24000
                                }

                                RuntimeLoader {
                                    id: gltfLoader
                                    source: modelRoot.useRuntimeLoader && viewer.currentPath !== ""
                                            ? viewer.fileUrl(viewer.currentPath) : ""
                                }

                                Model {
                                    visible: !modelRoot.useRuntimeLoader && meshGeo.valid
                                    geometry: meshGeo
                                    materials: PrincipledMaterial {
                                        baseColor: Theme.mix(Theme.primaryContainer, "#888890", 0.45)
                                        metalness: 0.05
                                        roughness: 0.55
                                    }
                                }
                            }
                        }

                        PerspectiveCamera {
                            id: orbitCamera
                            position: Qt.vector3d(0, 40, 220)
                            clipNear: 1
                            clipFar: 5000
                        }
                    }

                    OrbitCameraController {
                        anchors.fill: parent
                        origin: orbitOrigin
                        camera: orbitCamera
                    }

                    // Status chip: triangle count for our parser, error if unreadable.
                    Rectangle {
                        anchors.top: parent.top
                        anchors.right: parent.right
                        anchors.margins: 14
                        radius: 8
                        color: Theme.alpha(viewer.chromeBg, 0.85)
                        visible: !modelRoot.useRuntimeLoader
                        width: statusText.implicitWidth + 20
                        height: statusText.implicitHeight + 10

                        Text {
                            id: statusText
                            anchors.centerIn: parent
                            text: modelRoot.meshFailed
                                  ? (meshGeo.errorString || qsTr("Could not read the mesh"))
                                  : qsTr("%1 triangles").arg(Number(modelRoot.triangleCount).toLocaleString(Qt.locale(), 'f', 0))
                            font.family: "Google Sans Flex"
                            font.pixelSize: 11
                            color: modelRoot.meshFailed ? Theme.error : viewer.chromeSubtle
                        }
                    }
                }
            }

            VideoOutput {
                id: videoOutput
                anchors.fill: parent
                anchors.margins: viewer.viewerOwnsFullscreen ? 0 : 8
                visible: viewer.isVideo
                fillMode: VideoOutput.PreserveAspectFit
            }

            MouseArea {
                anchors.fill: parent
                enabled: viewer.isVideo
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton
                onPositionChanged: viewer.showControls()
                onClicked: viewer.togglePlayback()
                onDoubleClicked: viewer.toggleFullscreen()
            }

            BusyIndicator {
                anchors.centerIn: parent
                running: (!viewer.isVideo && fullImage.status === Image.Loading)
                      || (viewer.isVideo && (player.mediaStatus === MediaPlayer.LoadingMedia
                                          || player.mediaStatus === MediaPlayer.BufferingMedia))
                visible: running
                palette.light: viewer.chromeFg
            }

            Column {
                anchors.centerIn: parent
                spacing: 12
                visible: viewer.isVideo && player.error !== MediaPlayer.NoError
                width: Math.min(520, parent.width - 64)

                MuiIcon {
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: 46
                    height: 46
                    name: "error"
                    color: Theme.darkMode ? Theme.error : Theme.errorContainer
                }
                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.Wrap
                    text: player.errorString || qsTr("This video could not be played")
                    color: viewer.chromeFg
                    font.family: "Google Sans Flex"
                    font.pixelSize: 13
                }
            }
        }

        Rectangle {
            id: topScrim
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            height: 86
            opacity: !viewer.isVideo || viewer.controlsVisible ? 1 : 0
            visible: opacity > 0
            color: "transparent"
            gradient: Gradient {
                GradientStop { position: 0; color: Theme.alpha(Theme.scrim, 0.85) }
                GradientStop { position: 1; color: Theme.alpha(Theme.scrim, 0) }
            }
            Behavior on opacity { NumberAnimation { duration: 180 } }

            Row {
                anchors.left: parent.left
                anchors.leftMargin: 18
                anchors.verticalCenter: parent.verticalCenter
                spacing: 4

                ViewerButton { icon: "skip_previous"; tip: qsTr("Previous file"); enabled: viewer.paths.length > 1; onClicked: viewer.step(-1) }
                ViewerButton { icon: "skip_next"; tip: qsTr("Next file"); enabled: viewer.paths.length > 1; onClicked: viewer.step(1) }
            }

            Column {
                anchors.centerIn: parent
                width: Math.min(620, parent.width - 480)
                spacing: 2

                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    text: viewer.currentPath.split("/").pop()
                    elide: Text.ElideMiddle
                    color: viewer.chromeFg
                    font.family: "Google Sans Flex"
                    font.pixelSize: 14
                    font.weight: Font.DemiBold
                }
                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    visible: viewer.paths.length > 1
                    text: qsTr("%1 of %2").arg(viewer.currentIndex + 1).arg(viewer.paths.length)
                    color: viewer.chromeSubtle
                    font.family: "Google Sans Flex"
                    font.pixelSize: 10
                }
            }

            Row {
                anchors.right: parent.right
                anchors.rightMargin: 18
                anchors.verticalCenter: parent.verticalCenter
                spacing: 4

                ViewerButton { visible: !viewer.isVideo; icon: "zoom_out"; tip: qsTr("Zoom out (-)"); onClicked: viewer.imageZoom = Math.max(0.25, viewer.imageZoom / 1.2) }
                Text {
                    visible: !viewer.isVideo
                    anchors.verticalCenter: parent.verticalCenter
                    width: 46
                    horizontalAlignment: Text.AlignHCenter
                    text: Math.round(viewer.imageZoom * 100) + "%"
                    color: viewer.chromeSubtle
                    font.family: "Google Sans Flex"
                    font.pixelSize: 11
                }
                ViewerButton { visible: !viewer.isVideo; icon: "zoom_in"; tip: qsTr("Zoom in (+)"); onClicked: viewer.imageZoom = Math.min(8, viewer.imageZoom * 1.2) }
                ViewerButton { visible: !viewer.isVideo; icon: "rotate_left"; tip: qsTr("Rotate left"); onClicked: viewer.imageRotation -= 90 }
                ViewerButton { visible: !viewer.isVideo; icon: "rotate_right"; tip: qsTr("Rotate right"); onClicked: viewer.imageRotation += 90 }
                ViewerButton { icon: "open_in_new"; tip: qsTr("Open with default app"); onClicked: FileOps.openPath(viewer.currentPath) }
                ViewerButton { icon: "close"; tip: qsTr("Close"); onClicked: viewer.close() }
            }
        }

        ViewerButton {
            id: centerPlay
            anchors.centerIn: parent
            visible: viewer.isVideo && !viewer.playing && player.error === MediaPlayer.NoError
            width: 70
            height: 70
            radius: 35
            iconSize: 36
            prominent: true
            icon: viewer.ended ? "replay" : "play_arrow"
            tip: viewer.ended ? qsTr("Replay") : qsTr("Play")
            onClicked: viewer.togglePlayback()
        }

        Rectangle {
            id: bottomScrim
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: 190
            visible: viewer.isVideo && opacity > 0
            opacity: viewer.controlsVisible ? 1 : 0
            color: "transparent"
            gradient: Gradient {
                GradientStop { position: 0; color: Theme.alpha(Theme.scrim, 0) }
                GradientStop { position: 1; color: Theme.alpha(Theme.scrim, 0.9) }
            }
            Behavior on opacity { NumberAnimation { duration: 180 } }

            Rectangle {
                id: controlSurface
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.leftMargin: 22
                anchors.rightMargin: 22
                anchors.bottomMargin: 16
                height: 104
                radius: 22
                color: Theme.alpha(viewer.chromeBg, 0.91)
                border.width: 1
                border.color: Theme.alpha(viewer.chromeFg, 0.21)

                ColumnLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 16
                    anchors.rightMargin: 16
                    anchors.topMargin: 8
                    anchors.bottomMargin: 8
                    spacing: 2

                    PlayerSlider {
                        id: seek
                        Layout.fillWidth: true
                        Layout.preferredHeight: 24
                        from: 0
                        to: Math.max(1, player.duration)
                        value: player.position
                        enabled: player.seekable
                        activeColor: viewer.accent
                        onMoved: player.setPosition(value)
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        spacing: 6

                        ViewerButton {
                            icon: "skip_previous"
                            tip: qsTr("Previous file")
                            enabled: viewer.paths.length > 1
                            onClicked: viewer.step(-1)
                        }
                        ViewerButton { icon: "replay_10"; tip: qsTr("Back 10 seconds (Left/J)"); onClicked: viewer.seekBy(-10000) }
                        ViewerButton {
                            prominent: true
                            iconSize: 25
                            icon: viewer.playing ? "pause" : (viewer.ended ? "replay" : "play_arrow")
                            tip: viewer.playing ? qsTr("Pause (Space)") : qsTr("Play (Space)")
                            onClicked: viewer.togglePlayback()
                        }
                        ViewerButton { icon: "forward_10"; tip: qsTr("Forward 10 seconds (Right/L)"); onClicked: viewer.seekBy(10000) }
                        ViewerButton {
                            icon: "skip_next"
                            tip: qsTr("Next file")
                            enabled: viewer.paths.length > 1
                            onClicked: viewer.step(1)
                        }

                        Text {
                            Layout.leftMargin: 6
                            text: viewer.formatTime(player.position) + "  /  " + viewer.formatTime(player.duration)
                            color: viewer.chromeFg
                            font.family: "JetBrains Mono NF"
                            font.pixelSize: 10
                        }

                        Item { Layout.fillWidth: true }

                        SpeedChip {
                            rate: player.playbackRate
                            onRateSelected: value => {
                                player.playbackRate = value;
                                viewer.showControls();
                            }
                        }

                        ViewerButton {
                            icon: audio.muted || volumeSlider.value === 0 ? "volume_off" : "volume_up"
                            tip: audio.muted ? qsTr("Unmute (M)") : qsTr("Mute (M)")
                            onClicked: {
                                audio.muted = !audio.muted;
                                viewer.showControls();
                            }
                        }

                        PlayerSlider {
                            id: volumeSlider
                            Layout.preferredWidth: 92
                            Layout.preferredHeight: 24
                            from: 0
                            to: 1
                            value: 0.85
                            activeColor: viewer.chromeFg
                            onMoved: {
                                if (value > 0) audio.muted = false;
                                viewer.showControls();
                            }
                        }

                        ViewerButton {
                            icon: viewer.viewerOwnsFullscreen ? "fullscreen_exit" : "fullscreen"
                            tip: viewer.viewerOwnsFullscreen ? qsTr("Exit fullscreen (F)") : qsTr("Fullscreen (F)")
                            onClicked: viewer.toggleFullscreen()
                        }
                        ViewerButton { icon: "open_in_new"; tip: qsTr("Open with default app"); onClicked: FileOps.openPath(viewer.currentPath) }
                    }
                }
            }
        }
    }

    component ViewerButton: Rectangle {
        id: button
        property string icon: ""
        property string tip: ""
        property int iconSize: 21
        property bool prominent: false
        signal clicked()

        width: 40
        height: 40
        radius: 13
        opacity: enabled ? 1 : 0.32
        color: button.prominent
            ? (buttonMouse.pressed ? Theme.mix(viewer.accent, viewer.chromeBg, 0.3) : viewer.accent)
            : buttonMouse.pressed ? Theme.alpha(viewer.chromeFg, 0.21)
            : buttonMouse.containsMouse ? Theme.alpha(viewer.chromeFg, 0.15)
            : Theme.alpha(viewer.chromeFg, 0.07)
        border.width: button.prominent ? 0 : 1
        border.color: Theme.alpha(viewer.chromeFg, 0.09)
        scale: buttonMouse.pressed ? 0.94 : 1
        Behavior on color { ColorAnimation { duration: 110 } }
        Behavior on scale { NumberAnimation { duration: 90; easing.type: Easing.OutCubic } }

        MuiIcon {
            anchors.centerIn: parent
            width: button.iconSize
            height: button.iconSize
            name: button.icon
            color: button.prominent
                ? (Theme.darkMode ? Theme.onPrimary : Theme.onPrimaryContainer)
                : viewer.chromeFg
        }

        MouseArea {
            id: buttonMouse
            anchors.fill: parent
            enabled: button.enabled
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onEntered: viewer.showControls()
            onClicked: button.clicked()
        }

        ToolTip {
            visible: buttonMouse.containsMouse && button.tip !== ""
            text: button.tip
            delay: 450
        }
    }

    component PlayerSlider: Slider {
        id: slider
        property color activeColor: viewer.accent
        live: true

        background: Rectangle {
            x: slider.leftPadding
            y: slider.topPadding + slider.availableHeight / 2 - height / 2
            width: slider.availableWidth
            height: slider.hovered || slider.pressed ? 5 : 4
            radius: height / 2
            color: Theme.alpha(viewer.chromeFg, 0.22)
            Behavior on height { NumberAnimation { duration: 100 } }

            Rectangle {
                width: parent.width * slider.visualPosition
                height: parent.height
                radius: parent.radius
                color: slider.activeColor
            }
        }

        handle: Rectangle {
            x: slider.leftPadding + slider.visualPosition * (slider.availableWidth - width)
            y: slider.topPadding + slider.availableHeight / 2 - height / 2
            width: slider.pressed ? 17 : 15
            height: width
            radius: width / 2
            color: viewer.chromeFg
            border.width: 1
            border.color: Theme.alpha(Theme.scrim, 0.2)
            Behavior on width { NumberAnimation { duration: 90 } }
        }
    }

    component SpeedChip: Rectangle {
        id: speedChip
        property real rate: 1
        signal rateSelected(real value)

        width: 70
        height: 40
        radius: 13
        color: speedMouse.pressed ? Theme.alpha(viewer.chromeFg, 0.21)
            : speedMouse.containsMouse ? Theme.alpha(viewer.chromeFg, 0.15)
            : Theme.alpha(viewer.chromeFg, 0.07)
        border.width: 1
        border.color: Theme.alpha(viewer.chromeFg, 0.09)

        Row {
            anchors.centerIn: parent
            spacing: 5
            MuiIcon { width: 18; height: 18; name: "speed"; color: viewer.chromeFg }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: Number(speedChip.rate).toLocaleString(Qt.locale(), "f", speedChip.rate % 1 === 0 ? 0 : 2) + "×"
                color: viewer.chromeFg
                font.family: "Google Sans Flex"
                font.pixelSize: 11
                font.weight: Font.DemiBold
            }
        }

        MouseArea {
            id: speedMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: speedPopup.open()
            onEntered: viewer.showControls()
        }

        Popup {
            id: speedPopup
            parent: speedChip
            onOpened: {
                viewer.controlsPinned = true;
                hideControlsTimer.stop();
                viewer.controlsVisible = true;
            }
            onClosed: {
                viewer.controlsPinned = false;
                viewer.showControls();
            }
            x: speedChip.width - width
            y: -height - 8
            width: 154
            height: speedColumn.implicitHeight + 12
            padding: 6
            modal: false
            closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside

            background: Rectangle {
                radius: 16
                color: Theme.alpha(Theme.mix(viewer.chromeBg, viewer.chromeFg, 0.05), 0.95)
                border.width: 1
                border.color: Theme.alpha(viewer.chromeFg, 0.21)
            }

            contentItem: Column {
                id: speedColumn
                Repeater {
                    model: [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]
                    delegate: Rectangle {
                        id: speedRow
                        required property real modelData
                        width: speedColumn.width
                        height: 38
                        radius: 10
                        color: speedRow.modelData === speedChip.rate
                            ? Theme.alpha(viewer.accent, 0.3)
                            : speedRowMouse.containsMouse ? Theme.alpha(viewer.chromeFg, 0.09) : "transparent"

                        Text {
                            anchors.left: parent.left
                            anchors.leftMargin: 12
                            anchors.verticalCenter: parent.verticalCenter
                            text: speedRow.modelData + "×"
                            color: viewer.chromeFg
                            font.family: "Google Sans Flex"
                            font.pixelSize: 12
                            font.weight: speedRow.modelData === speedChip.rate ? Font.DemiBold : Font.Normal
                        }
                        MuiIcon {
                            anchors.right: parent.right
                            anchors.rightMargin: 10
                            anchors.verticalCenter: parent.verticalCenter
                            visible: speedRow.modelData === speedChip.rate
                            width: 17
                            height: 17
                            name: "check"
                            color: viewer.accent
                        }
                        MouseArea {
                            id: speedRowMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                speedChip.rateSelected(speedRow.modelData);
                                speedPopup.close();
                            }
                        }
                    }
                }
            }
        }
    }
}
