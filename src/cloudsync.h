// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
#pragma once

#include <QObject>
#include <QQmlEngine>
#include <QVariantMap>

/*
 * OneDrive-style sync state for files on rclone mounts (Google Drive here).
 *
 * rclone's VFS cache already records everything needed, so no rc API or
 * extra flags are involved:
 *   <cache>/vfs/<remote>/<path>      the file's contents are on this PC
 *   <cache>/vfsMeta/<remote>/<path>  JSON with "Dirty": true while the local
 *                                    copy still has to be uploaded
 * Reading those two local directories never touches the (possibly slow)
 * mount itself.
 */
class CloudSync : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON

public:
    explicit CloudSync(QObject *parent = nullptr);

    /// Entries of `folder` the cache knows about: full path -> "syncing"
    /// (waiting to upload) or "local" (kept on this PC). Anything absent is
    /// online-only. Empty when `folder` is not on an rclone mount.
    Q_INVOKABLE QVariantMap statesFor(const QString &folder) const;
    /// Whether `folder` is on an rclone mount at all (badges are shown there).
    Q_INVOKABLE bool isRcloneFolder(const QString &folder) const;

private:
    struct Mount {
        QString point;  // /home/user/GoogleDrive
        QString remote; // gdrive
    };
    QList<Mount> rcloneMounts() const;
    static bool dirtyBelow(const QString &metaPath);
};
