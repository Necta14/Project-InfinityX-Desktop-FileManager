// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
import QtQuick

// Holds a dialog / viewer that is only built the first time it is needed.
// Main.qml used to create the media viewer (QtMultimedia + Quick3D), the
// compress, batch-rename and properties dialogs for every window at startup.
Loader {
    id: lazy

    /// File name next to this one, e.g. "MediaViewer.qml".
    property string file

    active: false

    function openFor() {
        if (!lazy.item) {
            lazy.setSource(Qt.resolvedUrl(lazy.file));
            lazy.active = true;
        }
        if (lazy.item) lazy.item.openFor.apply(lazy.item, arguments);
    }
}
