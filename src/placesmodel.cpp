// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
#include "placesmodel.h"

#include "showcase.h"

#include <QDir>
#include <QFileInfo>
#include <QSettings>
#include <QStandardPaths>

PlacesModel::PlacesModel(QObject *parent)
    : QAbstractListModel(parent)
{
    m_pinned = loadPinned();
    rebuild();
}

QStringList PlacesModel::loadPinned() const
{
    QSettings s;
    return s.value(QStringLiteral("places/pinned")).toStringList();
}

void PlacesModel::savePinned() const
{
    QSettings s;
    s.setValue(QStringLiteral("places/pinned"), m_pinned);
}

void PlacesModel::rebuild()
{
    beginResetModel();
    m_places.clear();

    const QString quick = tr("Quick Access");

    struct Builtin {
        QStandardPaths::StandardLocation loc;
        const char *icon;
        const char *showcaseName; // the folder of the demo home (showcase mode)
    };
    // Home first, then the rest in the order Explorer lists them.
    const Builtin builtins[] = {
        {QStandardPaths::HomeLocation, "user-home", ""},
        {QStandardPaths::DesktopLocation, "user-desktop", "Desktop"},
        {QStandardPaths::DownloadLocation, "folder-download", "Downloads"},
        {QStandardPaths::DocumentsLocation, "folder-documents", "Documents"},
        {QStandardPaths::PicturesLocation, "folder-pictures", "Pictures"},
        {QStandardPaths::MusicLocation, "folder-music", "Music"},
        {QStandardPaths::MoviesLocation, "folder-videos", "Videos"},
    };

    for (const Builtin &b : builtins) {
        // The user's own folder names (user-dirs.dirs) are personal too: the demo home has fixed ones.
        const QString path = (Showcase::enabled() && b.loc != QStandardPaths::HomeLocation)
            ? QDir::homePath() + QLatin1Char('/') + QLatin1String(b.showcaseName)
            : QStandardPaths::writableLocation(b.loc);
        if (path.isEmpty() || !QFileInfo::exists(path)) {
            continue;
        }
        // XDG_DESKTOP_DIR=$HOME (common on tiling setups) would list the home
        // folder twice, the second time under the user's login name.
        if (b.loc != QStandardPaths::HomeLocation && path == QDir::homePath()) {
            continue;
        }
        Place p;
        p.path = path;
        p.icon = QString::fromLatin1(b.icon);
        p.section = quick;
        p.name = (b.loc == QStandardPaths::HomeLocation) ? tr("Home")
                                                         : path.section(QLatin1Char('/'), -1);
        m_places.append(p);
    }

    // No exists() check on pins: a pin on a network or FUSE mount would stat
    // a possibly dead server on the GUI thread. A stale pin just fails to open.
    for (const QString &path : std::as_const(m_pinned)) {
        Place p;
        p.path = path;
        p.icon = QStringLiteral("folder");
        p.section = tr("Pinned");
        p.name = path == QLatin1String("/") ? QStringLiteral("/") : path.section(QLatin1Char('/'), -1);
        p.pinned = true;
        m_places.append(p);
    }

    endResetModel();
    Q_EMIT countChanged();
}

bool PlacesModel::isPinned(const QString &path) const
{
    return m_pinned.contains(path);
}

void PlacesModel::pin(const QString &path)
{
    if (path.isEmpty() || m_pinned.contains(path)) {
        return;
    }
    // No point pinning something that is already a built-in shortcut.
    for (const Place &p : std::as_const(m_places)) {
        if (!p.pinned && p.path == path) {
            return;
        }
    }
    m_pinned.append(path);
    savePinned();
    rebuild();
}

void PlacesModel::unpin(const QString &path)
{
    if (m_pinned.removeAll(path) > 0) {
        savePinned();
        rebuild();
    }
}

int PlacesModel::rowCount(const QModelIndex &parent) const
{
    return parent.isValid() ? 0 : int(m_places.size());
}

QVariant PlacesModel::data(const QModelIndex &index, int role) const
{
    if (!index.isValid() || index.row() < 0 || index.row() >= m_places.size()) {
        return {};
    }
    const Place &p = m_places.at(index.row());
    switch (role) {
    case NameRole:
        return p.name;
    case IconRole:
        return p.icon;
    case PathRole:
        return p.path;
    case SectionRole:
        return p.section;
    case PinnedRole:
        return p.pinned;
    default:
        return {};
    }
}

QHash<int, QByteArray> PlacesModel::roleNames() const
{
    return {
        {NameRole, "name"},
        {IconRole, "icon"},
        {PathRole, "path"},
        {SectionRole, "section"},
        {PinnedRole, "pinned"},
    };
}
