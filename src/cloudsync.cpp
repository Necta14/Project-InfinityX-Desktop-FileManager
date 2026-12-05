// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
#include "cloudsync.h"

#include <QDir>
#include <QDirIterator>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QStandardPaths>

CloudSync::CloudSync(QObject *parent)
    : QObject(parent)
{
}

QList<CloudSync::Mount> CloudSync::rcloneMounts() const
{
    QList<Mount> out;
    QFile mounts(QStringLiteral("/proc/self/mounts"));
    if (!mounts.open(QIODevice::ReadOnly)) {
        return out;
    }
    for (const QByteArray &line : mounts.readAll().split('\n')) {
        const QList<QByteArray> f = line.split(' ');
        if (f.size() < 3 || f.at(2) != "fuse.rclone") {
            continue;
        }
        // Source is "gdrive:" or "gdrive:sub/folder"; the cache is keyed by
        // the remote name (and the sub path, which is appended below it).
        QString source = QString::fromUtf8(f.at(0));
        QString remote = source.section(QLatin1Char(':'), 0, 0);
        const QString sub = source.section(QLatin1Char(':'), 1);
        if (!sub.isEmpty()) {
            remote += QLatin1Char('/') + sub;
        }
        out.append({QString::fromUtf8(f.at(1)).replace(QStringLiteral("\\040"), QStringLiteral(" ")), remote});
    }
    return out;
}

bool CloudSync::dirtyBelow(const QString &metaPath)
{
    QDirIterator it(metaPath, QDir::Files | QDir::Hidden, QDirIterator::Subdirectories);
    while (it.hasNext()) {
        QFile meta(it.next());
        if (meta.open(QIODevice::ReadOnly)
            && QJsonDocument::fromJson(meta.read(64 * 1024)).object().value(QStringLiteral("Dirty")).toBool()) {
            return true;
        }
    }
    return false;
}

bool CloudSync::isRcloneFolder(const QString &folder) const
{
    for (const Mount &m : rcloneMounts()) {
        if (folder == m.point || folder.startsWith(m.point + QLatin1Char('/'))) {
            return true;
        }
    }
    return false;
}

QVariantMap CloudSync::statesFor(const QString &folder) const
{
    QVariantMap out;
    for (const Mount &m : rcloneMounts()) {
        if (folder != m.point && !folder.startsWith(m.point + QLatin1Char('/'))) {
            continue;
        }
        const QString rel = folder.mid(m.point.size()); // "" or "/Sub/Dir"
        const QString cache = QStandardPaths::writableLocation(QStandardPaths::GenericCacheLocation)
                              + QStringLiteral("/rclone");
        const QString dataDir = cache + QStringLiteral("/vfs/") + m.remote + rel;
        const QString metaDir = cache + QStringLiteral("/vfsMeta/") + m.remote + rel;

        // Only the cache is read; anything it does not mention is online-only
        // (the caller treats a missing entry as "cloud").
        const QFileInfoList cached = QDir(dataDir).entryInfoList(QDir::AllEntries | QDir::NoDotAndDotDot | QDir::Hidden);
        for (const QFileInfo &c : cached) {
            const QString key = folder + QLatin1Char('/') + c.fileName();
            // A cached folder only means something under it was opened; files
            // are what Explorer marks "available on this device".
            if (c.isFile()) {
                out.insert(key, QStringLiteral("local"));
            }
        }
        const QFileInfoList metas = QDir(metaDir).entryInfoList(QDir::AllEntries | QDir::NoDotAndDotDot | QDir::Hidden);
        for (const QFileInfo &meta : metas) {
            const QString key = folder + QLatin1Char('/') + meta.fileName();
            bool dirty = false;
            if (meta.isDir()) {
                dirty = dirtyBelow(meta.absoluteFilePath());
            } else {
                QFile f(meta.absoluteFilePath());
                dirty = f.open(QIODevice::ReadOnly)
                        && QJsonDocument::fromJson(f.read(64 * 1024)).object().value(QStringLiteral("Dirty")).toBool();
            }
            if (dirty) {
                out.insert(key, QStringLiteral("syncing"));
            }
        }
        break;
    }
    return out;
}
