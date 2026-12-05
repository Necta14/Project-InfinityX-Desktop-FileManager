// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
#include "dropzone.h"

#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QSaveFile>
#include <QLocale>
#include <QMimeDatabase>
#include <QStandardPaths>
#include <QDropEvent>
#include <QMimeData>
#include <QQuickWindow>
#include <memory>

#include <KIO/CopyJob>
#include <KIO/Global>

Dropzone::Dropzone(QObject *parent)
    : QAbstractListModel(parent)
{
    load();
}

Dropzone::~Dropzone()
{
    save();
}

QString Dropzone::storagePath() const
{
    const QString dir = QStandardPaths::writableLocation(QStandardPaths::AppDataLocation);
    QDir().mkpath(dir);
    return dir + QStringLiteral("/dropzone.json");
}

Dropzone::Entry Dropzone::describe(const QUrl &url)
{
    Entry e;
    e.url = url;
    if (!url.isLocalFile()) {
        // A place KIO can reach (the phone, ftp, smb): nothing to stat without a
        // round trip, so name and type come from the URL alone.
        e.path = url.toString();
        e.name = url.fileName();
        e.sourceFolder = url.adjusted(QUrl::RemoveFilename | QUrl::StripTrailingSlash).toString();
        static QMimeDatabase remoteDb;
        e.icon = remoteDb.mimeTypeForFile(e.name, QMimeDatabase::MatchExtension).iconName();
        return e;
    }
    e.path = url.toLocalFile();

    const QFileInfo info(e.path);
    e.name = info.fileName();
    e.isDir = info.isDir();
    e.size = info.isFile() ? info.size() : 0;
    e.sourceFolder = info.absolutePath();

    if (e.isDir) {
        e.icon = QStringLiteral("folder");
    } else {
        static QMimeDatabase db;
        const QMimeType type = db.mimeTypeForFile(info);
        e.icon = type.iconName();
    }
    return e;
}

int Dropzone::add(const QStringList &paths)
{
    QList<QUrl> urls;
    urls.reserve(paths.size());
    for (const QString &p : paths) {
        urls.append(p.startsWith(QLatin1Char('/')) ? QUrl::fromLocalFile(p)
                    : (p.contains(QLatin1String("://")) || p.contains(QLatin1Char(':'))) ? QUrl(p)
                    : QUrl::fromLocalFile(p));
    }
    return addUrls(urls);
}

int Dropzone::addUrls(const QList<QUrl> &urls)
{
    return stage(urls).value(QStringLiteral("added")).toInt();
}

QVariantMap Dropzone::stage(const QList<QUrl> &urls)
{
    QVector<Entry> fresh;
    int duplicates = 0;
    int unusable = 0;
    for (const QUrl &url : urls) {
        const bool local = url.isLocalFile();
        // Local files must exist; anything else must at least be a URL KIO can
        // address (a lone "ftp:" or an empty value is not).
        const QString path = local ? url.toLocalFile() : url.toString();
        if (path.isEmpty() || (local && !QFileInfo::exists(path))
            || (!local && (!url.isValid() || url.scheme().isEmpty() || url.fileName().isEmpty()))) {
            ++unusable;
            continue;
        }
        const bool dupInBatch = std::any_of(fresh.cbegin(), fresh.cend(),
                                            [&path](const Entry &e) { return e.path == path; });
        if (contains(path) || dupInBatch) {
            ++duplicates;
            continue;
        }
        fresh.append(describe(url));
    }

    const QVariantMap result = [&](int added) {
        return QVariantMap{{QStringLiteral("added"), added},
                           {QStringLiteral("duplicates"), duplicates},
                           {QStringLiteral("unusable"), unusable}};
    }(int(fresh.size()));
    if (fresh.isEmpty()) {
        return result;
    }

    const int first = int(m_entries.size());
    beginInsertRows(QModelIndex(), first, first + int(fresh.size()) - 1);
    m_entries += fresh;
    endInsertRows();

    save();
    Q_EMIT countChanged();
    return result;
}

bool Dropzone::contains(const QString &path) const
{
    return std::any_of(m_entries.cbegin(), m_entries.cend(),
                       [&path](const Entry &e) { return e.path == path; });
}

void Dropzone::removeAt(int row)
{
    if (row < 0 || row >= m_entries.size()) {
        return;
    }
    beginRemoveRows(QModelIndex(), row, row);
    m_entries.remove(row);
    endRemoveRows();
    save();
    Q_EMIT countChanged();
}

void Dropzone::clear()
{
    if (m_entries.isEmpty()) {
        return;
    }
    beginResetModel();
    m_entries.clear();
    endResetModel();
    save();
    Q_EMIT countChanged();
}

void Dropzone::setBusy(bool on)
{
    if (m_busy == on) {
        return;
    }
    m_busy = on;
    Q_EMIT busyChanged();
}

void Dropzone::moveAllTo(const QString &destinationFolder)
{
    runJob(destinationFolder, true);
}

void Dropzone::copyAllTo(const QString &destinationFolder)
{
    runJob(destinationFolder, false);
}

void Dropzone::runJob(const QString &destinationFolder, bool move)
{
    if (m_entries.isEmpty()) {
        return;
    }
    if (m_busy) {
        Q_EMIT error(tr("Another transfer is still running."));
        return;
    }

    QString dest = destinationFolder;
    if (dest.startsWith(QLatin1String("file://"))) {
        dest = QUrl(dest).toLocalFile();
    }
    const QFileInfo destInfo(dest);
    if (!destInfo.isDir()) {
        Q_EMIT error(tr("The destination is not a folder."));
        return;
    }
    if (!destInfo.isWritable()) {
        Q_EMIT error(tr("You do not have permission to write to this folder."));
        return;
    }

    QList<QUrl> sources;
    sources.reserve(m_entries.size());
    for (const Entry &e : std::as_const(m_entries)) {
        if (!e.url.isLocalFile() || QFileInfo::exists(e.path)) {
            sources.append(e.url);
        }
    }
    if (sources.isEmpty()) {
        Q_EMIT error(tr("None of the staged files still exist."));
        clear();
        return;
    }

    const QUrl destUrl = QUrl::fromLocalFile(dest);
    // We deliberately don't link KIOWidgets, so there is no ui delegate to
    // handle conflicts. setAutoRename keeps a name clash from silently
    // overwriting: the incoming file becomes "name (1)" instead.
    KIO::CopyJob *job = move ? KIO::move(sources, destUrl, KIO::HideProgressInfo)
                             : KIO::copy(sources, destUrl, KIO::HideProgressInfo);
    job->setAutoRename(true);

    setBusy(true);
    connect(job, &KJob::result, this, [this, dest, move](KJob *j) {
        setBusy(false);
        if (j->error()) {
            // A user-cancelled overwrite prompt is not worth an error banner.
            if (j->error() != KIO::ERR_USER_CANCELED) {
                Q_EMIT error(j->errorString());
            }
            return;
        }
        // A move empties the tray; a copy leaves it intact so the same batch can
        // be dropped into several places.
        if (move) {
            clear();
        }
        Q_EMIT done(dest, move);
    });
}

QString Dropzone::totalSizeText() const
{
    qint64 total = 0;
    bool hasFolder = false;
    for (const Entry &e : m_entries) {
        total += e.size;
        hasFolder = hasFolder || e.isDir;
    }
    if (total == 0 && !hasFolder) {
        return QString();
    }
    const QString formatted = QLocale().formattedDataSize(total, 1, QLocale::DataSizeTraditionalFormat);
    // Folder sizes would need a recursive walk, so mark the figure as a floor.
    return hasFolder ? QStringLiteral("~%1").arg(formatted) : formatted;
}

void Dropzone::save() const
{
    QJsonArray arr;
    for (const Entry &e : m_entries) {
        arr.append(e.url.toString());
    }
    // QSaveFile writes to a temp file and renames: a crash or full disk mid-
    // write must not destroy a tray the user built up over days.
    QSaveFile f(storagePath());
    if (f.open(QIODevice::WriteOnly)) {
        f.write(QJsonDocument(arr).toJson(QJsonDocument::Compact));
        f.commit();
    }
}

void Dropzone::load()
{
    QFile f(storagePath());
    if (!f.open(QIODevice::ReadOnly)) {
        return;
    }
    const QJsonDocument doc = QJsonDocument::fromJson(f.readAll());
    if (!doc.isArray()) {
        return;
    }

    bool dropped = false;
    for (const QJsonValue &v : doc.array()) {
        const QUrl url(v.toString());
        if (!url.isLocalFile()) {
            if (url.isValid() && !url.scheme().isEmpty()) {
                m_entries.append(describe(url)); // phone, ftp…: cannot be checked offline
            }
            continue;
        }
        if (!QFileInfo::exists(url.toLocalFile())) {
            dropped = true; // deleted or moved since last run
            continue;
        }
        m_entries.append(describe(url));
    }

    if (dropped) {
        save();
    }
}

int Dropzone::rowCount(const QModelIndex &parent) const
{
    return parent.isValid() ? 0 : int(m_entries.size());
}

QVariant Dropzone::data(const QModelIndex &index, int role) const
{
    if (!index.isValid() || index.row() < 0 || index.row() >= m_entries.size()) {
        return {};
    }
    const Entry &e = m_entries.at(index.row());

    switch (role) {
    case NameRole:
        return e.name;
    case PathRole:
        return e.path;
    case UrlRole:
        return e.url.toString();
    case IconNameRole:
        return e.icon;
    case IsDirRole:
        return e.isDir;
    case SizeTextRole:
        return e.isDir ? QString()
                       : QLocale().formattedDataSize(e.size, 1, QLocale::DataSizeTraditionalFormat);
    case SourceFolderRole: {
        QString folder = e.sourceFolder;
        const QString home = QDir::homePath();
        if (folder.startsWith(home)) {
            folder = QLatin1Char('~') + folder.mid(home.size());
        }
        return folder;
    }
    default:
        return {};
    }
}

QHash<int, QByteArray> Dropzone::roleNames() const
{
    return {
        {NameRole, "name"},
        {PathRole, "path"},
        {UrlRole, "url"},
        {IconNameRole, "iconName"},
        {IsDirRole, "isDir"},
        {SizeTextRole, "sizeText"},
        {SourceFolderRole, "sourceFolder"},
    };
}

bool Dropzone::simulateDrop(QObject *target, double x, double y, const QString &uriList) const
{
    auto *window = qobject_cast<QQuickWindow *>(target);
    if (!window) {
        return false;
    }
    QMimeData data;
    data.setData(QStringLiteral("text/uri-list"), uriList.toUtf8());
    const QPointF pos(x, y);
    const Qt::DropActions actions = Qt::CopyAction | Qt::MoveAction | Qt::LinkAction;
    QDragEnterEvent enter(pos.toPoint(), actions, &data, Qt::LeftButton, Qt::NoModifier);
    QCoreApplication::sendEvent(window, &enter);
    QDragMoveEvent move(pos.toPoint(), actions, &data, Qt::LeftButton, Qt::NoModifier);
    QCoreApplication::sendEvent(window, &move);
    QDropEvent drop(pos, actions, &data, Qt::LeftButton, Qt::NoModifier);
    QCoreApplication::sendEvent(window, &drop);
    return drop.isAccepted();
}
