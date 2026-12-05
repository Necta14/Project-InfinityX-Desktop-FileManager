// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
#include "fileops.h"
#include "urlutil.h"

#include <QCoreApplication>

#include "documenttemplates.h"

#include <QClipboard>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QGuiApplication>
#include <QMimeData>
#include <QProcess>
#include <QRegularExpression>

#include <sys/stat.h>
#include <unistd.h>
#include <cerrno>
#include <cstring>
#include <QStandardPaths>
#include <QDirIterator>
#include <QFutureWatcher>
#include <QLocale>
#include <QMimeDatabase>
#include <QVariantMap>
#include <QStorageInfo>
#include <QTimer>
#include <QtConcurrent>
#include <QUrl>

#include <KIO/CopyJob>
#include <KIO/Global>
#include <KIO/DeleteJob>
#include <KIO/EmptyTrashJob>
#include <KIO/RestoreJob>
#include <KIO/FileUndoManager>
#include <KIO/JobUiDelegate>
#include <KIO/JobUiDelegateFactory>
#include <KIO/MkdirJob>
#include <KIO/MkpathJob>
#include <KIO/OpenUrlJob>
#include <KIO/SimpleJob>
#include <KApplicationTrader>
#include <KIO/ApplicationLauncherJob>
#include <KProtocolInfo>
#include <KRecentDocument>
#include <KService>
#include <KUrlMimeData>

namespace
{
// The two clipboard conventions in use on Linux. We write both so a cut here is
// understood by KDE apps and by GTK/GNOME ones alike.
constexpr auto kdeCutMime = "application/x-kde-cutselection";
constexpr auto gnomeMime = "x-special/gnome-copied-files";
}

FileOps::FileOps(QObject *parent)
    : QObject(parent)
{
    connect(QGuiApplication::clipboard(), &QClipboard::dataChanged, this,
            &FileOps::refreshClipboardCache);
    refreshClipboardCache();

    auto *undoManager = KIO::FileUndoManager::self();
    connect(undoManager, &KIO::FileUndoManager::undoAvailable, this, &FileOps::undoChanged);
    connect(undoManager, &KIO::FileUndoManager::undoTextChanged, this, &FileOps::undoChanged);
    // Something newer was recorded: Ctrl+Z belongs to it now, not to the batch rename.
    connect(undoManager, &KIO::FileUndoManager::jobRecordingFinished, this, [this]() {
        if (!m_batchUndo.isEmpty()) {
            m_batchUndo.clear();
            Q_EMIT undoChanged();
        }
    });
}

void FileOps::refreshClipboardCache()
{
    const QMimeData *mime = QGuiApplication::clipboard()->mimeData();

    bool canPasteNow = false;
    int count = 0;
    bool isCut = false;

    if (mime) {
        canPasteNow = mime->hasUrls();
        if (canPasteNow) {
            count = int(KUrlMimeData::urlsFromMimeData(mime).size());
        }
        if (mime->hasFormat(QLatin1String(kdeCutMime))) {
            isCut = mime->data(QLatin1String(kdeCutMime)) == QByteArrayLiteral("1");
        } else if (mime->hasFormat(QLatin1String(gnomeMime))) {
            isCut = mime->data(QLatin1String(gnomeMime)).startsWith("cut");
        }
    }

    if (canPasteNow == m_canPaste && count == m_clipboardCount && isCut == m_clipboardIsCut) {
        return;
    }
    m_canPaste = canPasteNow;
    m_clipboardCount = count;
    m_clipboardIsCut = isCut;
    Q_EMIT clipboardChanged();
}

bool FileOps::canUndo() const
{
    return !m_batchUndo.isEmpty() || KIO::FileUndoManager::self()->isUndoAvailable();
}

QString FileOps::undoText() const
{
    if (!m_batchUndo.isEmpty()) {
        return tr("Undo rename of %1 item(s)").arg(m_batchUndo.size());
    }
    return KIO::FileUndoManager::self()->undoText();
}

void FileOps::undo()
{
    if (!m_batchUndo.isEmpty()) {
        // Back through temporary names, as on the way in: old and new names may overlap.
        const auto batch = m_batchUndo;
        m_batchUndo.clear();
        QStringList parked;
        int failed = 0;
        for (int i = 0; i < batch.size(); ++i) {
            const QFileInfo info(batch.at(i).first);
            const QString tmp = info.absolutePath()
                + QStringLiteral("/.filemanager-rename-%1-%2").arg(QCoreApplication::applicationPid()).arg(i);
            parked << (QFile::rename(batch.at(i).first, tmp) ? tmp : QString());
        }
        for (int i = 0; i < batch.size(); ++i) {
            if (parked.at(i).isEmpty() || !QFile::rename(parked.at(i), batch.at(i).second)) {
                ++failed;
                if (!parked.at(i).isEmpty()) {
                    QFile::rename(parked.at(i), batch.at(i).first); // leave it under its current name
                }
            }
        }
        Q_EMIT undoChanged();
        if (failed > 0) {
            Q_EMIT error(tr("%1 item(s) could not be renamed back.").arg(failed));
        } else {
            Q_EMIT succeeded(tr("Rename undone for %1 item(s)").arg(batch.size()));
        }
        return;
    }
    if (canUndo()) {
        KIO::FileUndoManager::self()->undo();
    }
}

bool FileOps::transferActive() const
{
    for (const Transfer &t : m_transfers) {
        if (!t.done) {
            return true;
        }
    }
    return false;
}

QVariantList FileOps::transfers() const
{
    QVariantList out;
    for (const Transfer &t : m_transfers) {
        out.append(QVariantMap{
            {QStringLiteral("id"), t.id},
            {QStringLiteral("move"), t.move},
            {QStringLiteral("text"), t.text},
            {QStringLiteral("destination"), t.destination},
            {QStringLiteral("current"), t.current},
            {QStringLiteral("percent"), t.percent},
            {QStringLiteral("processed"), double(t.processed)},
            {QStringLiteral("total"), double(t.total)},
            {QStringLiteral("speed"), double(t.speed)},
            {QStringLiteral("files"), double(t.files)},
            {QStringLiteral("filesDone"), double(t.filesDone)},
            {QStringLiteral("done"), t.done},
        });
    }
    return out;
}

FileOps::Transfer *FileOps::transferFor(KJob *job)
{
    for (Transfer &t : m_transfers) {
        if (t.job == job) {
            return &t;
        }
    }
    return nullptr;
}

void FileOps::cancelTransferId(int id)
{
    for (const Transfer &t : std::as_const(m_transfers)) {
        if (t.id == id && !t.done && t.job) {
            t.job->kill(KJob::EmitResult);
            return;
        }
    }
}

void FileOps::cancelTransfer()
{
    // kill() emits result synchronously, which edits m_transfers; iterate a copy.
    QList<KJob *> running;
    for (const Transfer &t : std::as_const(m_transfers)) {
        if (!t.done && t.job) {
            running << t.job;
        }
    }
    for (KJob *job : running) {
        job->kill(KJob::EmitResult);
    }
}

int FileOps::transferPercent() const
{
    int sum = 0, n = 0;
    for (const Transfer &t : m_transfers) {
        if (!t.done) {
            sum += t.percent;
            ++n;
        }
    }
    return n > 0 ? sum / n : 0;
}

QString FileOps::transferText() const
{
    int n = 0;
    QString only;
    for (const Transfer &t : m_transfers) {
        if (!t.done) {
            ++n;
            only = t.text;
        }
    }
    if (n <= 1) {
        return only;
    }
    return tr("%1 transfers running…").arg(n);
}

QList<QUrl> FileOps::toUrls(const QStringList &paths)
{
    QList<QUrl> urls;
    urls.reserve(paths.size());
    for (const QString &p : paths) {
        if (p.isEmpty()) {
            continue;
        }
        // Scheme-qualified strings (file://, trash:/) are already URLs.
        if (p.startsWith(QLatin1String("file://")) || isSchemeLocation(p)) {
            urls.append(QUrl(p));
        } else {
            urls.append(QUrl::fromLocalFile(p));
        }
    }
    return urls;
}

bool FileOps::canPaste() const
{
    return m_canPaste;
}

int FileOps::clipboardCount() const
{
    return m_clipboardCount;
}

bool FileOps::clipboardIsCut() const
{
    return m_clipboardIsCut;
}

void FileOps::writeClipboard(const QStringList &paths, bool cut)
{
    const QList<QUrl> urls = toUrls(paths);
    if (urls.isEmpty()) {
        return;
    }

    auto *mime = new QMimeData;
    KUrlMimeData::setUrls(urls, {}, mime);
    mime->setData(QLatin1String(kdeCutMime), cut ? QByteArrayLiteral("1") : QByteArrayLiteral("0"));

    QByteArray gnome = cut ? QByteArrayLiteral("cut") : QByteArrayLiteral("copy");
    for (const QUrl &u : urls) {
        gnome += '\n' + u.toEncoded();
    }
    mime->setData(QLatin1String(gnomeMime), gnome);

    QGuiApplication::clipboard()->setMimeData(mime);
    refreshClipboardCache();
}

void FileOps::copyToClipboard(const QStringList &paths)
{
    writeClipboard(paths, false);
}

void FileOps::cutToClipboard(const QStringList &paths)
{
    writeClipboard(paths, true);
}

void FileOps::paste(const QString &destinationFolder)
{
    const QMimeData *mime = QGuiApplication::clipboard()->mimeData();
    if (!mime) {
        return;
    }
    const QList<QUrl> urls = KUrlMimeData::urlsFromMimeData(mime);
    if (urls.isEmpty()) {
        return;
    }

    QStringList paths;
    paths.reserve(urls.size());
    for (const QUrl &u : urls) {
        paths.append(u.toString());
    }
    const bool cut = clipboardIsCut();
    // A cut is consumed by its paste — but only once the move actually
    // succeeded. Clearing up front would eat the clipboard on a failed paste.
    transfer(paths, destinationFolder, cut, cut);
}

void FileOps::copyTo(const QStringList &paths, const QString &destinationFolder)
{
    transfer(paths, destinationFolder, false);
}

void FileOps::moveTo(const QStringList &paths, const QString &destinationFolder)
{
    transfer(paths, destinationFolder, true);
}

void FileOps::dropInto(const QStringList &paths, const QString &destinationFolder, int proposedAction)
{
    if (proposedAction == Qt::LinkAction) { // Ctrl+Shift
        createLinks(paths, destinationFolder);
        return;
    }
    if (proposedAction == Qt::CopyAction) { // Ctrl, or a source that only copies
        transfer(paths, destinationFolder, false);
        return;
    }
    // Explorer's rule for a plain drag: within one drive it moves, onto
    // another drive (USB stick, cloud mount) it copies, so dragging a file to
    // a stick never makes it vanish from the laptop.
    bool sameDevice = true;
    struct stat dst {};
    if (::stat(QFile::encodeName(destinationFolder).constData(), &dst) == 0) {
        for (const QUrl &url : toUrls(paths)) {
            struct stat src {};
            if (!url.isLocalFile() || ::lstat(QFile::encodeName(url.toLocalFile()).constData(), &src) != 0
                || src.st_dev != dst.st_dev) {
                sameDevice = false;
                break;
            }
        }
    }
    transfer(paths, destinationFolder, sameDevice);
}

void FileOps::createLinks(const QStringList &paths, const QString &destinationFolder)
{
    // One symlink per item, named like Explorer's shortcuts ("Report - Shortcut")
    // and never over an existing name.
    for (const QUrl &target : toUrls(paths)) {
        const QString base = target.fileName().isEmpty() ? QStringLiteral("link") : target.fileName();
        const QString name = uniqueName(destinationFolder, tr("%1 - Shortcut").arg(base));
        const QUrl link = QUrl::fromLocalFile(destinationFolder + QLatin1Char('/') + name);
        KIO::SimpleJob *job = KIO::symlink(target.isLocalFile() ? target.toLocalFile() : target.toString(),
                                           link, KIO::HideProgressInfo);
        KIO::FileUndoManager::self()->recordJob(KIO::FileUndoManager::Link, {target}, link, job);
        connect(job, &KJob::result, this, [this](KJob *j) {
            if (j->error()) {
                Q_EMIT error(j->errorString());
            }
        });
    }
}

void FileOps::transfer(const QStringList &paths, const QString &destinationFolder, bool move,
                       bool clearClipboardAfterMove)
{
    const QList<QUrl> sources = toUrls(paths);
    if (sources.isEmpty()) {
        return;
    }

    QString dest = destinationFolder;
    if (dest.startsWith(QLatin1String("file://"))) {
        dest = QUrl(dest).toLocalFile();
    }
    // A remote destination (the phone, ftp, smb): no local checks apply, KIO
    // reports what goes wrong.
    const bool remoteDest = isSchemeLocation(dest);
    if (!remoteDest && !QFileInfo(dest).isDir()) {
        Q_EMIT error(tr("The destination is not a folder."));
        return;
    }
    // Say so up front, in the progress bubble: KIO would otherwise stop and
    // wait on a "skip / cancel" box for the very first file.
    if (!remoteDest && !QFileInfo(dest).isWritable()) {
        const QString where = QFileInfo(dest).fileName().isEmpty() ? dest : QFileInfo(dest).fileName();
        Q_EMIT transferFailed(move ? tr("Could not move to “%1”").arg(where) : tr("Could not copy to “%1”").arg(where),
                              tr("You do not have permission to write to this folder."));
        return;
    }

    // Moving a folder into itself would destroy it; KIO catches this, but the
    // error it produces is far less clear than saying so up front.
    for (const QUrl &src : sources) {
        const QString srcPath = src.toLocalFile();
        if (!srcPath.isEmpty() && (dest == srcPath || dest.startsWith(srcPath + QLatin1Char('/')))) {
            Q_EMIT error(tr("You cannot move a folder into itself."));
            return;
        }
    }

    const QUrl destUrl = remoteDest ? QUrl(dest) : QUrl::fromLocalFile(dest);
    // HideProgressInfo suppresses only the desktop-wide job tracker — progress
    // still arrives via the signals below and feeds our own progress card.
    KIO::CopyJob *job = move ? KIO::move(sources, destUrl, KIO::HideProgressInfo)
                             : KIO::copy(sources, destUrl, KIO::HideProgressInfo);
    // The standard KIO conflict dialog (overwrite / skip / rename) instead of
    // silently auto-renaming every collision into "name (1)".
    // Errors go to the progress bubble rather than a modal box, so only
    // warnings are auto-handled; conflicts still ask (that is separate).
    job->setUiDelegate(KIO::createDefaultJobUiDelegate(KJobUiDelegate::AutoWarningHandlingEnabled, nullptr));
    KIO::FileUndoManager::self()->recordCopyJob(job);

    Transfer entry;
    entry.job = job;
    entry.id = m_nextTransferId++;
    entry.move = move;
    entry.text = move ? tr("Moving %n item(s)…", nullptr, int(sources.size()))
                      : tr("Copying %n item(s)…", nullptr, int(sources.size()));
    entry.destination = QFileInfo(dest).fileName().isEmpty() ? dest : QFileInfo(dest).fileName();
    m_transfers.append(entry);
    Q_EMIT transferChanged();

    connect(job, &KJob::percentChanged, this, [this](KJob *j, unsigned long value) {
        if (Transfer *t = transferFor(j)) {
            t->percent = int(value);
            Q_EMIT transferChanged();
        }
    });
    connect(job, &KJob::processedAmountChanged, this, [this](KJob *j, KJob::Unit unit, qulonglong amount) {
        Transfer *t = transferFor(j);
        if (t && unit == KJob::Bytes) {
            t->processed = amount;
            Q_EMIT transferChanged();
        } else if (t && unit == KJob::Files) {
            t->filesDone = amount;
        }
    });
    connect(job, &KJob::totalAmountChanged, this, [this](KJob *j, KJob::Unit unit, qulonglong amount) {
        Transfer *t = transferFor(j);
        if (t && unit == KJob::Bytes) {
            t->total = amount;
            Q_EMIT transferChanged();
        } else if (t && unit == KJob::Files) {
            // A folder counts as one item until KIO has walked it; then the
            // title can say what Explorer says: "Copying 4,000 items".
            t->files = amount;
            if (amount > 1) {
                t->text = t->move ? tr("Moving %n item(s)…", nullptr, int(amount))
                                  : tr("Copying %n item(s)…", nullptr, int(amount));
            }
            Q_EMIT transferChanged();
        }
    });
    connect(job, &KJob::speed, this, [this](KJob *j, unsigned long bytesPerSecond) {
        if (Transfer *t = transferFor(j)) {
            t->speed = bytesPerSecond;
            Q_EMIT transferChanged();
        }
    });
    const auto onFile = [this](KIO::Job *j, const QUrl &from, const QUrl &) {
        if (Transfer *t = transferFor(j)) {
            t->current = from.fileName();
            Q_EMIT transferChanged();
        }
    };
    connect(job, &KIO::CopyJob::copying, this, onFile);
    connect(job, &KIO::CopyJob::moving, this, onFile);

    connect(job, &KJob::result, this, [this, move, clearClipboardAfterMove](KJob *j) {
        Transfer *t = transferFor(j);
        const QString title = !t ? QString()
                             : t->move ? tr("Could not move to “%1”").arg(t->destination)
                                       : tr("Could not copy to “%1”").arg(t->destination);
        const int id = t ? t->id : 0;
        const bool ok = !j->error();
        if (ok && t) {
            // Linger as "Done" for a moment so the bubble can show the finish.
            t->done = true;
            t->percent = 100;
            t->speed = 0;
            t->job = nullptr;
            QTimer::singleShot(3500, this, [this, id]() {
                m_transfers.removeIf([id](const Transfer &x) { return x.id == id; });
                Q_EMIT transferChanged();
            });
        } else {
            m_transfers.removeIf([j](const Transfer &x) { return x.job == j; });
        }
        Q_EMIT transferChanged();

        if (j->error() && j->error() != KIO::ERR_USER_CANCELED) {
            Q_EMIT transferFailed(title, j->errorString());
            return;
        }
        if (j->error() == KIO::ERR_USER_CANCELED) {
            return;
        }
        if (clearClipboardAfterMove) {
            QGuiApplication::clipboard()->clear();
        }
        // No banner: the progress bubble shows the finished transfer.
        Q_UNUSED(move)
    });
}

namespace {
// Sources of renames in flight, with a count (the same folder can be renamed twice in a row).
QHash<QString, int> &renamesInFlight()
{
    static QHash<QString, int> hash;
    return hash;
}

QString renameKey(QString path)
{
    while (path.size() > 1 && path.endsWith(QLatin1Char('/'))) {
        path.chop(1);
    }
    return path;
}

// Holds `path` until the rename job is done and its D-Bus announcement has had time to come back.
void holdRename(const QString &path, KJob *job)
{
    const QString key = renameKey(path);
    ++renamesInFlight()[key];
    QObject::connect(job, &KJob::result, job, [key]() {
        QTimer::singleShot(1500, qApp, [key]() {
            auto &hash = renamesInFlight();
            const auto it = hash.find(key);
            if (it != hash.end() && --it.value() <= 0) {
                hash.erase(it);
            }
        });
    });
}
}

bool FileOps::isRenaming(const QString &path)
{
    const auto &hash = renamesInFlight();
    if (hash.isEmpty()) {
        return false;
    }
    const QString key = renameKey(path);
    for (auto it = hash.cbegin(); it != hash.cend(); ++it) {
        if (key == it.key() || key.startsWith(it.key() + QLatin1Char('/'))) {
            return true;
        }
    }
    return false;
}

void FileOps::rename(const QString &path, const QString &newName)
{
    const QString trimmed = newName.trimmed();
    if (trimmed.isEmpty()) {
        return;
    }
    if (trimmed.contains(QLatin1Char('/'))) {
        Q_EMIT error(tr("A name cannot contain a slash."));
        return;
    }

    if (isSchemeLocation(path)) {
        // Remote item (the phone, ftp, smb): rename by URL, KIO reports conflicts.
        const QUrl source(path);
        if (trimmed == source.fileName()) {
            return;
        }
        QUrl target = source.adjusted(QUrl::RemoveFilename);
        target.setPath(target.path() + trimmed);
        KIO::SimpleJob *remoteJob = KIO::rename(source, target, KIO::DefaultFlags);
        holdRename(path, remoteJob);
        connect(remoteJob, &KJob::result, this, [this, trimmed](KJob *j) {
            if (j->error()) {
                Q_EMIT error(j->errorString());
                return;
            }
            Q_EMIT renamed(trimmed);
        });
        return;
    }

    const QFileInfo info(path);
    if (trimmed == info.fileName()) {
        return;
    }

    const QString destPath = info.absolutePath() + QLatin1Char('/') + trimmed;
    // "a.txt" -> "A.txt" on exFAT/NTFS/vfat: the "existing" file is the same
    // one, seen case-insensitively. Same inode means let the rename through.
    const bool caseOnly = trimmed.compare(info.fileName(), Qt::CaseInsensitive) == 0
                          && QFileInfo(destPath).canonicalFilePath() == info.canonicalFilePath();
    if (!caseOnly && QFileInfo::exists(destPath)) {
        Q_EMIT error(tr("“%1” already exists here.").arg(trimmed));
        return;
    }

    KIO::SimpleJob *job = KIO::rename(QUrl::fromLocalFile(info.absoluteFilePath()),
                                      QUrl::fromLocalFile(destPath), KIO::DefaultFlags);
    KIO::FileUndoManager::self()->recordJob(KIO::FileUndoManager::Rename,
                                            {QUrl::fromLocalFile(info.absoluteFilePath())},
                                            QUrl::fromLocalFile(destPath), job);
    holdRename(info.absoluteFilePath(), job);
    connect(job, &KJob::result, this, [this, trimmed](KJob *j) {
        if (j->error()) {
            Q_EMIT error(j->errorString());
            return;
        }
        Q_EMIT renamed(trimmed);
    });
}

QStringList FileOps::batchNames(const QStringList &paths, const QString &pattern, int start,
                                bool keepExtension) const
{
    QString tmpl = pattern.trimmed();
    if (tmpl.isEmpty()) {
        return {};
    }
    if (!tmpl.contains(QLatin1Char('#'))) {
        tmpl += QStringLiteral(" (#)");
    }
    // Zero-pad to the widest number so the batch sorts in order: 01 … 12.
    const int width = int(QString::number(start + paths.size() - 1).size());
    static const QMimeDatabase db;
    QStringList out;
    for (int i = 0; i < paths.size(); ++i) {
        const QFileInfo info(paths.at(i));
        QString name = tmpl;
        name.replace(QLatin1Char('#'), QStringLiteral("%1").arg(start + i, width, 10, QLatin1Char('0')));
        if (keepExtension && !info.isDir()) {
            // "archive.tar.gz" keeps ".tar.gz", not just ".gz".
            const QString suffix = db.suffixForFileName(info.fileName());
            const QString ext = suffix.isEmpty() ? info.suffix() : suffix;
            if (!ext.isEmpty()) {
                name += QLatin1Char('.') + ext;
            }
        }
        out << name;
    }
    return out;
}

void FileOps::batchRename(const QStringList &paths, const QString &pattern, int start, bool keepExtension)
{
    const QStringList names = batchNames(paths, pattern, start, keepExtension);
    if (names.isEmpty() || names.size() != paths.size()) {
        return;
    }
    if (pattern.contains(QLatin1Char('/'))) {
        Q_EMIT error(tr("A name cannot contain a slash."));
        return;
    }

    // Refuse up front rather than half-rename: a target may only exist if it
    // is itself one of the files being renamed.
    QSet<QString> sources;
    for (const QString &p : paths) {
        sources.insert(QFileInfo(p).absoluteFilePath());
    }
    QStringList targets;
    bool overlap = false;
    for (int i = 0; i < paths.size(); ++i) {
        const QString target = QFileInfo(paths.at(i)).absolutePath() + QLatin1Char('/') + names.at(i);
        if (QFileInfo::exists(target)) {
            if (!sources.contains(target)) {
                Q_EMIT error(tr("“%1” already exists here.").arg(names.at(i)));
                return;
            }
            overlap = true;
        }
        targets << target;
    }

    // When new names reuse old ones (renaming "a (2)" while "a (1)" is in the
    // batch), go through temporary names first so nothing is overwritten.
    QStringList from = paths;
    if (overlap) {
        for (int i = 0; i < from.size(); ++i) {
            const QFileInfo info(from.at(i));
            const QString tmp = info.absolutePath() + QStringLiteral("/.filemanager-rename-%1-%2").arg(QCoreApplication::applicationPid()).arg(i);
            if (!QFile::rename(info.absoluteFilePath(), tmp)) {
                // Put back what was already moved aside.
                for (int j = 0; j < i; ++j) {
                    QFile::rename(from.at(j), paths.at(j));
                }
                Q_EMIT error(tr("Could not rename “%1”.").arg(info.fileName()));
                return;
            }
            from[i] = tmp;
        }
    }

    int failed = 0;
    QList<QPair<QString, QString>> done;
    for (int i = 0; i < from.size(); ++i) {
        // Plain rename(2): same folder, same filesystem, and synchronous, so
        // the batch either lands in order or reports exactly what failed.
        // Ctrl+Z: remembered in m_batchUndo (KIO's undo stack takes one job at a time).
        if (QFile::rename(from.at(i), targets.at(i))) {
            done.append({targets.at(i), QFileInfo(paths.at(i)).absoluteFilePath()});
        } else {
            ++failed;
            if (overlap) {
                QFile::rename(from.at(i), paths.at(i)); // restore the original name
            }
        }
    }
    m_batchUndo = done;
    Q_EMIT undoChanged();
    if (failed > 0) {
        Q_EMIT error(tr("%1 item(s) could not be renamed.").arg(failed));
    } else {
        Q_EMIT succeeded(tr("Renamed %1 item(s)").arg(paths.size()));
    }
}

void FileOps::moveToTrash(const QStringList &paths)
{
    const QList<QUrl> urls = toUrls(paths);
    if (urls.isEmpty()) {
        return;
    }
    // Last line of defence; the UI already routes these to the delete dialog.
    if (onCloudMount(paths)) {
        Q_EMIT error(tr("Files on a cloud drive cannot go to the local trash. Use Delete permanently."));
        return;
    }
    KIO::Job *job = KIO::trash(urls, KIO::HideProgressInfo);
    KIO::FileUndoManager::self()->recordJob(KIO::FileUndoManager::Trash, urls,
                                            QUrl(QStringLiteral("trash:/")), job);
    connect(job, &KJob::result, this, [this, n = urls.size()](KJob *j) {
        if (j->error()) {
            Q_EMIT error(j->errorString());
            return;
        }
        Q_EMIT succeeded(tr("Moved %n item(s) to the trash", nullptr, int(n)));
    });
}

void FileOps::restoreFromTrash(const QStringList &paths)
{
    const QList<QUrl> urls = toUrls(paths);
    if (urls.isEmpty()) {
        return;
    }
    KIO::RestoreJob *job = KIO::restoreFromTrash(urls, KIO::HideProgressInfo);
    connect(job, &KJob::result, this, [this, n = urls.size()](KJob *j) {
        if (j->error()) {
            Q_EMIT error(j->errorString());
            return;
        }
        Q_EMIT succeeded(tr("Restored %n item(s)", nullptr, int(n)));
    });
}

void FileOps::emptyTrash()
{
    KIO::Job *job = KIO::emptyTrash();
    connect(job, &KJob::result, this, [this](KJob *j) {
        if (j->error()) {
            Q_EMIT error(j->errorString());
            return;
        }
        Q_EMIT succeeded(tr("Trash emptied"));
    });
}

void FileOps::deletePermanently(const QStringList &paths)
{
    const QList<QUrl> urls = toUrls(paths);
    if (urls.isEmpty()) {
        return;
    }
    KIO::Job *job = KIO::del(urls, KIO::HideProgressInfo);
    connect(job, &KJob::result, this, [this, n = urls.size()](KJob *j) {
        if (j->error()) {
            Q_EMIT error(j->errorString());
            return;
        }
        Q_EMIT succeeded(tr("Deleted %n item(s)", nullptr, int(n)));
    });
}

void FileOps::createFolder(const QString &parentFolder, const QString &name)
{
    const QString trimmed = name.trimmed();
    if (trimmed.isEmpty() || trimmed.contains(QLatin1Char('/'))) {
        Q_EMIT error(tr("Enter a name without slashes."));
        return;
    }
    const QString path = parentFolder + (parentFolder.endsWith(QLatin1Char('/')) ? QString() : QStringLiteral("/")) + trimmed;
    const bool remote = isSchemeLocation(parentFolder);
    if (!remote && QFileInfo::exists(path)) {
        Q_EMIT error(tr("“%1” already exists here.").arg(trimmed));
        return;
    }

    KIO::Job *job = remote ? static_cast<KIO::Job *>(KIO::mkdir(QUrl(path)))
                           : static_cast<KIO::Job *>(KIO::mkpath(QUrl::fromLocalFile(path), QUrl(), KIO::HideProgressInfo));
    connect(job, &KJob::result, this, [this, trimmed](KJob *j) {
        if (j->error()) {
            Q_EMIT error(j->errorString());
            return;
        }
        Q_EMIT created(trimmed);
    });
}

void FileOps::createFile(const QString &parentFolder, const QString &name)
{
    const QString trimmed = name.trimmed();
    if (trimmed.isEmpty() || trimmed.contains(QLatin1Char('/'))) {
        Q_EMIT error(tr("Enter a name without slashes."));
        return;
    }
    const QString path = parentFolder + QLatin1Char('/') + trimmed;
    if (QFileInfo::exists(path)) {
        Q_EMIT error(tr("“%1” already exists here.").arg(trimmed));
        return;
    }

    QFile f(path);
    // NewOnly makes creation atomic: if the file appears between our existence
    // check and this open (a sync client, another app), we fail instead of
    // truncating someone else's data.
    if (!f.open(QIODevice::WriteOnly | QIODevice::NewOnly)) {
        Q_EMIT error(tr("Could not create “%1”.").arg(trimmed));
        return;
    }
    f.close();
    Q_EMIT created(trimmed);
}

QVariantList FileOps::documentKinds() const
{
    int count = 0;
    const DocumentTemplates::Kind *list = DocumentTemplates::kinds(&count);

    QVariantList out;
    out.reserve(count);
    for (int i = 0; i < count; ++i) {
        out.append(QVariantMap{
            {QStringLiteral("id"), QString::fromLatin1(list[i].id)},
            {QStringLiteral("label"), tr(list[i].label)},
            {QStringLiteral("suffix"), QString::fromLatin1(list[i].suffix)},
            {QStringLiteral("icon"), QString::fromLatin1(list[i].icon)},
        });
    }
    return out;
}

bool FileOps::exists(const QString &path) const
{
    const QFileInfo info(path);
    return info.exists() || info.isSymLink();
}

QString FileOps::uniqueName(const QString &parentFolder, const QString &name) const
{
    if (!QFileInfo::exists(parentFolder + QLatin1Char('/') + name)) {
        return name;
    }

    // Split before the extension so the counter lands on the stem:
    // "notes.txt" becomes "notes (2).txt", not "notes.txt (2)".
    const int dot = name.lastIndexOf(QLatin1Char('.'));
    const QString stem = dot > 0 ? name.left(dot) : name;
    const QString suffix = dot > 0 ? name.mid(dot) : QString();

    for (int i = 2; i < 1000; ++i) {
        const QString candidate = QStringLiteral("%1 (%2)%3").arg(stem).arg(i).arg(suffix);
        if (!QFileInfo::exists(parentFolder + QLatin1Char('/') + candidate)) {
            return candidate;
        }
    }
    return name;
}

void FileOps::createDocument(const QString &parentFolder, const QString &name,
                             const QString &kindId)
{
    const QString trimmed = name.trimmed();
    if (trimmed.isEmpty() || trimmed.contains(QLatin1Char('/'))) {
        Q_EMIT error(tr("Enter a name without slashes."));
        return;
    }

    if (kindId == QLatin1String("folder")) {
        createFolder(parentFolder, trimmed);
        return;
    }

    const QString path = parentFolder + QLatin1Char('/') + trimmed;
    if (QFileInfo::exists(path)) {
        Q_EMIT error(tr("“%1” already exists here.").arg(trimmed));
        return;
    }

    const QString failure = DocumentTemplates::create(kindId, path);
    if (!failure.isEmpty()) {
        Q_EMIT error(failure);
        return;
    }
    Q_EMIT created(trimmed);
}

// Extension-only MIME lookup: mimeTypeForFile(QFileInfo) sniffs file contents,
// and these run on the GUI thread — per file of a folder for the media viewer,
// and on every selection change for the details pane. On a slow or network
// mount that read stalled the window.
static QString kindForMime(const QString &mime);

QString FileOps::previewKind(const QString &path) const
{
    const QFileInfo info(path);
    if (!info.exists() || info.isDir()) return QString();
    static const QMimeDatabase db;
    return kindForMime(db.mimeTypeForFile(path, QMimeDatabase::MatchExtension).name());
}

static QString kindForMime(const QString &mime)
{
    if (mime.startsWith(QStringLiteral("image/"))) return QStringLiteral("image");
    if (mime.startsWith(QStringLiteral("video/"))) return QStringLiteral("video");
    if (mime.startsWith(QStringLiteral("audio/"))) return QStringLiteral("audio");
    if (mime.startsWith(QStringLiteral("text/"))
        || mime.contains(QStringLiteral("json")) || mime.contains(QStringLiteral("xml"))
        || mime.contains(QStringLiteral("javascript")) || mime.contains(QStringLiteral("yaml")))
        return QStringLiteral("text");
    if (mime == QStringLiteral("application/pdf")) return QStringLiteral("pdf");
    if (mime.contains(QStringLiteral("officedocument")) || mime.contains(QStringLiteral("opendocument")))
        return QStringLiteral("document");
    if (mime.contains(QStringLiteral("zip")) || mime.contains(QStringLiteral("archive"))
        || mime.contains(QStringLiteral("compressed"))) return QStringLiteral("archive");
    return QString();
}

QString FileOps::mediaKind(const QString &path) const
{
    const QString lower = path.toLower();
    if (lower.endsWith(QLatin1String(".glb")) || lower.endsWith(QLatin1String(".gltf"))
        || lower.endsWith(QLatin1String(".obj")) || lower.endsWith(QLatin1String(".stl"))) {
        return QStringLiteral("model");
    }
    // No stat at all: the viewer calls this for every file in the folder.
    static const QMimeDatabase db;
    const QString kind = kindForMime(db.mimeTypeForFile(path, QMimeDatabase::MatchExtension).name());
    return (kind == QStringLiteral("image") || kind == QStringLiteral("video")) ? kind : QString();
}

QString FileOps::textPreview(const QString &path, int maxBytes) const
{
    if (previewKind(path) != QStringLiteral("text")) return QString();
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly)) return QString();
    QByteArray data = file.read(qBound(1024, maxBytes, 262144));
    if (data.contains('\0')) return QString();
    QString text = QString::fromUtf8(data);
    if (!file.atEnd()) text += QStringLiteral("\n…");
    return text;
}

void FileOps::openPath(const QString &path)
{
    const QList<QUrl> urls = toUrls({path});
    if (urls.isEmpty()) {
        return;
    }
    auto *job = new KIO::OpenUrlJob(urls.first());
    // A local executable (an AppImage, a binary, a trusted .desktop) starts on
    // double-click, as in Dolphin. Without the execute bit KIO asks what to do
    // (open it, or make it executable and run it) instead of failing. Only
    // local files: nothing is ever run from the phone, ftp or the network.
    const bool local = urls.first().isLocalFile();
    job->setRunExecutables(local);
    job->setShowOpenOrExecuteDialog(local && !QFileInfo(urls.first().toLocalFile()).isExecutable());
    // With a widget delegate, a type with no associated app gets the standard
    // "Open With" chooser instead of an error banner.
    job->setUiDelegate(KIO::createDefaultJobUiDelegate(KJobUiDelegate::AutoHandlingEnabled, nullptr));
    // Shows up in recently-used.xbel: "Recent" in file pickers and launchers.
    KRecentDocument::add(urls.first());
    connect(job, &KJob::result, this, [this](KJob *j) {
        if (j->error()) {
            Q_EMIT error(j->errorString());
        }
    });
    job->start();
}

QVariantList FileOps::applicationsFor(const QString &path) const
{
    QVariantList out;
    const QString mime = QMimeDatabase().mimeTypeForFile(path).name();
    if (mime.isEmpty()) {
        return out;
    }

    const KService::List services = KApplicationTrader::queryByMimeType(mime);
    out.reserve(services.size());
    for (const KService::Ptr &service : services) {
        if (!service || service->noDisplay()) {
            continue;
        }
        out.append(QVariantMap{
            {QStringLiteral("name"), service->name()},
            {QStringLiteral("icon"), service->icon()},
            {QStringLiteral("desktopFile"), service->desktopEntryName()},
        });
    }
    return out;
}

void FileOps::openWith(const QStringList &paths, const QString &desktopFile)
{
    KService::Ptr service = KService::serviceByDesktopName(desktopFile);
    if (!service) {
        Q_EMIT error(tr("That application is no longer installed."));
        return;
    }

    auto *job = new KIO::ApplicationLauncherJob(service, this);
    job->setUrls(toUrls(paths));
    for (const QUrl &url : toUrls(paths)) {
        KRecentDocument::add(url, service->desktopEntryName());
    }
    connect(job, &KJob::result, this, [this](KJob *j) {
        if (j->error()) {
            Q_EMIT error(j->errorString());
        }
    });
    job->start();
}

QVariantList FileOps::cloudMounts() const
{
    // Reading the table never touches the mounts themselves.
    QFile mounts(QStringLiteral("/proc/self/mounts"));
    QVariantList out;
    if (!mounts.open(QIODevice::ReadOnly)) {
        return out;
    }
    const QString home = QDir::homePath() + QLatin1Char('/');
    static const QRegularExpression camel(QStringLiteral("([a-z])([A-Z])"));
    for (const QByteArray &line : mounts.readAll().split('\n')) {
        const QList<QByteArray> f = line.split(' ');
        if (f.size() < 3 || !f.at(2).startsWith("fuse.") || f.at(2) == "fuse.portal"
            || f.at(2) == "fuse.gvfsd-fuse") {
            continue;
        }
        // The table escapes spaces as \040.
        const QString point = QString::fromUtf8(f.at(1)).replace(QStringLiteral("\\040"), QStringLiteral(" "));
        if (!point.startsWith(home)) {
            continue;
        }
        QString name = point.section(QLatin1Char('/'), -1);
        name.replace(camel, QStringLiteral("\\1 \\2")).replace(QLatin1Char('_'), QLatin1Char(' '));
        out.append(QVariantMap{
            {QStringLiteral("path"), point},
            {QStringLiteral("name"), name},
            {QStringLiteral("type"), QString::fromUtf8(f.at(2).mid(5))}, // "rclone", "sshfs"
        });
    }
    return out;
}

bool FileOps::hasProtocol(const QString &scheme) const
{
    return KProtocolInfo::isKnownProtocol(scheme);
}

bool FileOps::onCloudMount(const QStringList &paths) const
{
    const QVariantList mounts = cloudMounts();
    for (const QString &p : paths) {
        for (const QVariant &m : mounts) {
            const QString point = m.toMap().value(QStringLiteral("path")).toString();
            if (p == point || p.startsWith(point + QLatin1Char('/'))) {
                return true;
            }
        }
    }
    return false;
}

void FileOps::chooseApplication(const QStringList &paths)
{
    // No service: KIO shows the "Open With" dialog, whose "Remember
    // application association" box is also how a default app is set.
    auto *job = new KIO::ApplicationLauncherJob(this);
    job->setUrls(toUrls(paths));
    job->setUiDelegate(KIO::createDefaultJobUiDelegate(KJobUiDelegate::AutoHandlingEnabled, nullptr));
    connect(job, &KJob::result, this, [this](KJob *j) {
        if (j->error() && j->error() != KIO::ERR_USER_CANCELED) {
            Q_EMIT error(j->errorString());
        }
    });
    job->start();
}

QVariantMap FileOps::propertiesFor(const QString &path) const
{
    QVariantMap out;
    const QFileInfo info(path);
    if (!info.exists()) {
        return out;
    }

    const QMimeType mime = QMimeDatabase().mimeTypeForFile(info);
    QLocale locale;

    out[QStringLiteral("name")] = info.fileName();
    out[QStringLiteral("path")] = info.absoluteFilePath();
    out[QStringLiteral("location")] = info.absolutePath();
    out[QStringLiteral("isDir")] = info.isDir();
    out[QStringLiteral("isLink")] = info.isSymLink();
    out[QStringLiteral("linkTarget")] = info.symLinkTarget();
    out[QStringLiteral("mimeType")] = mime.name();
    out[QStringLiteral("typeText")] = info.isDir() ? tr("Folder") : mime.comment();
    out[QStringLiteral("iconName")] = info.isDir() ? QStringLiteral("folder") : mime.iconName();
    out[QStringLiteral("sizeBytes")] = qlonglong(info.size());
    out[QStringLiteral("sizeText")] =
        info.isDir() ? QString()
                     : QStringLiteral("%1 (%2 bytes)")
                           .arg(locale.formattedDataSize(info.size(), 1, QLocale::DataSizeTraditionalFormat),
                                locale.toString(qlonglong(info.size())));
    out[QStringLiteral("created")] = locale.toString(info.birthTime(), QLocale::LongFormat);
    out[QStringLiteral("modified")] = locale.toString(info.lastModified(), QLocale::LongFormat);
    out[QStringLiteral("accessed")] = locale.toString(info.lastRead(), QLocale::LongFormat);
    out[QStringLiteral("owner")] = info.owner();
    out[QStringLiteral("group")] = info.group();
    out[QStringLiteral("readable")] = info.isReadable();
    out[QStringLiteral("writable")] = info.isWritable();
    out[QStringLiteral("executable")] = info.isExecutable();

    const QFile::Permissions p = info.permissions();
    auto rwx = [](bool r, bool w, bool x) {
        return QStringLiteral("%1%2%3").arg(r ? QStringLiteral("r") : QStringLiteral("-"),
                                            w ? QStringLiteral("w") : QStringLiteral("-"),
                                            x ? QStringLiteral("x") : QStringLiteral("-"));
    };
    // Unix mode bits for the editable grid, and whether editing is allowed:
    // only the owner may chmod (root aside, which a file manager is not).
    struct stat st {};
    const bool statted = ::lstat(QFile::encodeName(info.absoluteFilePath()).constData(), &st) == 0;
    out[QStringLiteral("mode")] = statted ? int(st.st_mode & 07777) : 0;
    out[QStringLiteral("canChmod")] = statted && !info.isSymLink() && st.st_uid == ::getuid();
    out[QStringLiteral("permissions")] =
        rwx(p & QFile::ReadOwner, p & QFile::WriteOwner, p & QFile::ExeOwner)
        + rwx(p & QFile::ReadGroup, p & QFile::WriteGroup, p & QFile::ExeGroup)
        + rwx(p & QFile::ReadOther, p & QFile::WriteOther, p & QFile::ExeOther);

    return out;
}

void FileOps::requestUsage(const QString &path)
{
    if (path.isEmpty() || m_usageInFlight.contains(path)) {
        return;
    }
    m_usageInFlight.insert(path);
    using Usage = QPair<qint64, qint64>;
    auto *watcher = new QFutureWatcher<Usage>(this);
    connect(watcher, &QFutureWatcher<Usage>::finished, this, [this, watcher, path]() {
        const Usage u = watcher->result();
        watcher->deleteLater();
        m_usageInFlight.remove(path);
        Q_EMIT usageReady(path, u.first, u.second);
    });
    watcher->setFuture(QtConcurrent::run([path]() {
        const QStorageInfo info(path);
        return (info.isValid() && info.isReady()) ? Usage(info.bytesTotal(), info.bytesAvailable()) : Usage(0, 0);
    }));
}

bool FileOps::setMode(const QString &path, int mode)
{
    // chmod(2) directly: one local file, synchronous, and the dialog shows the
    // result straight away. Special bits (setuid/sticky) are kept as they were.
    struct stat st {};
    const QByteArray native = QFile::encodeName(path);
    if (::lstat(native.constData(), &st) != 0 || S_ISLNK(st.st_mode)) {
        Q_EMIT error(tr("Cannot change permissions of “%1”.").arg(QFileInfo(path).fileName()));
        return false;
    }
    const mode_t next = (st.st_mode & 07000) | (mode_t(mode) & 0777);
    if (::chmod(native.constData(), next) != 0) {
        Q_EMIT error(tr("Cannot change permissions: %1").arg(QString::fromLocal8Bit(strerror(errno))));
        return false;
    }
    return true;
}

void FileOps::measureSelection(const QStringList &paths)
{
    // Properties of several items: total size and count, folders walked in
    // full, off the GUI thread like measureFolder.
    using Result = QPair<qlonglong, int>;
    auto *watcher = new QFutureWatcher<Result>(this);
    connect(watcher, &QFutureWatcher<Result>::finished, this, [this, watcher, paths]() {
        const Result r = watcher->result();
        watcher->deleteLater();
        Q_EMIT selectionSizeReady(paths, r.first, r.second);
    });
    watcher->setFuture(QtConcurrent::run([paths]() {
        qlonglong bytes = 0;
        int items = 0;
        for (const QString &p : paths) {
            const QFileInfo info(p);
            ++items;
            if (!info.isDir() || info.isSymLink()) {
                bytes += info.isSymLink() ? 0 : info.size();
                continue;
            }
            QDirIterator it(p, QDir::AllEntries | QDir::NoDotAndDotDot | QDir::Hidden | QDir::System,
                            QDirIterator::Subdirectories);
            while (it.hasNext()) {
                it.next();
                const QFileInfo f = it.fileInfo();
                ++items;
                if (f.isFile() && !f.isSymLink()) {
                    bytes += f.size();
                }
            }
        }
        return Result(bytes, items);
    }));
}

void FileOps::measureFolder(const QString &path)
{
    // Recursive sizing can take seconds on a deep tree, so it never runs on the
    // GUI thread; the dialog fills the figure in when the answer arrives.
    auto *watcher = new QFutureWatcher<QPair<qlonglong, int>>(this);
    connect(watcher, &QFutureWatcher<QPair<qlonglong, int>>::finished, this,
            [this, watcher, path]() {
                const auto result = watcher->result();
                watcher->deleteLater();
                Q_EMIT folderSizeReady(path, result.first, result.second);
            });

    watcher->setFuture(QtConcurrent::run([path]() {
        qlonglong bytes = 0;
        int items = 0;
        QDirIterator it(path, QDir::AllEntries | QDir::NoDotAndDotDot | QDir::Hidden | QDir::System,
                        QDirIterator::Subdirectories);
        while (it.hasNext()) {
            it.next();
            const QFileInfo info = it.fileInfo();
            ++items;
            if (info.isFile() && !info.isSymLink()) {
                bytes += info.size();
            }
        }
        return QPair<qlonglong, int>(bytes, items);
    }));
}

void FileOps::copyTextToClipboard(const QString &text)
{
    QGuiApplication::clipboard()->setText(text);
}

QString FileOps::expandPath(const QString &input, const QString &relativeTo) const
{
    QString text = input.trimmed();
    if (text.isEmpty()) {
        return {};
    }

    if (text.startsWith(QLatin1String("file://"))) {
        text = QUrl(text).toLocalFile();
    }

    // Other scheme-qualified locations (trash:/ and friends) are not paths to
    // resolve — hand them through so the address bar can navigate to them.
    if (isSchemeLocation(text)) {
        return text.endsWith(QLatin1Char(':')) ? text + QLatin1Char('/') : text;
    }

    // "~" and "~/..." — but not "~name", which would be another user's home and
    // is not something we can resolve reliably.
    if (text == QLatin1String("~")) {
        text = QDir::homePath();
    } else if (text.startsWith(QLatin1String("~/"))) {
        text = QDir::homePath() + text.mid(1);
    }

    // $HOME and ${HOME} style references, so a typed path behaves like the
    // shell. Only variables that are actually set get substituted: NTFS/FAT
    // volumes are full of real names like "$RECYCLE.BIN", and eating those
    // silently turns a typed path into a different one. The scan advances past
    // unset references instead of re-matching from the start, so a value that
    // itself contains a "$" cannot loop forever.
    static const QRegularExpression variable(QStringLiteral("\\$\\{?([A-Za-z_][A-Za-z0-9_]*)\\}?"));
    qsizetype offset = 0;
    QRegularExpressionMatch match;
    while ((match = variable.match(text, offset)).hasMatch()) {
        const QByteArray name = match.captured(1).toLocal8Bit();
        if (qEnvironmentVariableIsSet(name.constData())) {
            const QString value = QString::fromLocal8Bit(qgetenv(name.constData()));
            text.replace(match.capturedStart(), match.capturedLength(), value);
            offset = match.capturedStart() + value.size();
        } else {
            offset = match.capturedEnd();
        }
    }

    if (text.isEmpty()) {
        return {};
    }

    if (!text.startsWith(QLatin1Char('/'))) {
        const QString base = relativeTo.isEmpty() ? QDir::homePath() : relativeTo;
        text = base + QLatin1Char('/') + text;
    }

    // cleanPath resolves "." and ".." without touching the disk.
    QString clean = QDir::cleanPath(text);
    if (clean.size() > 1 && clean.endsWith(QLatin1Char('/'))) {
        clean.chop(1);
    }
    return clean;
}

bool FileOps::isDirectory(const QString &path) const
{
    return QFileInfo(path).isDir();
}

bool FileOps::pathExists(const QString &path) const
{
    return QFileInfo::exists(path);
}

QStringList FileOps::completePath(const QString &partial, int max, const QString &relativeTo) const
{
    const QString text = partial.trimmed();
    if (text.isEmpty()) {
        return {};
    }

    // Split into the directory that must already exist and the fragment being
    // typed inside it. A trailing slash means the fragment is empty, so the
    // whole directory is offered. Bare fragments complete against relativeTo —
    // the same base Enter will navigate against — not against $HOME.
    QString directory;
    QString fragment;
    const int slash = text.lastIndexOf(QLatin1Char('/'));
    if (slash < 0) {
        directory = expandPath(QStringLiteral("."), relativeTo);
        fragment = text;
    } else {
        directory = expandPath(text.left(slash + 1), relativeTo);
        fragment = text.mid(slash + 1);
    }

    QDir dir(directory);
    if (!dir.exists()) {
        return {};
    }

    // Hidden directories only surface once the user types the leading dot,
    // which keeps the list short without ever hiding what was asked for.
    QDir::Filters filters = QDir::Dirs | QDir::NoDotAndDotDot;
    if (fragment.startsWith(QLatin1Char('.'))) {
        filters |= QDir::Hidden;
    }

    // Every keystroke in the address bar lands here; within one directory the
    // listing is reused for a few seconds instead of re-read and re-sorted.
    const QString cacheKey = dir.absolutePath() + QLatin1Char('\n') + QString::number(int(filters));
    if (cacheKey != m_completeKey || !m_completeAge.isValid() || m_completeAge.elapsed() > 3000) {
        m_completeKey = cacheKey;
        m_completeNames = dir.entryList(filters, QDir::Name | QDir::LocaleAware);
        m_completeAge.start();
    }
    QStringList out;
    const QStringList &names = m_completeNames;
    for (const QString &name : names) {
        if (!fragment.isEmpty() && !name.startsWith(fragment, Qt::CaseInsensitive)) {
            continue;
        }
        out.append(dir.absoluteFilePath(name));
        if (out.size() >= max) {
            break;
        }
    }
    return out;
}

void FileOps::openInNewWindow(const QString &folder)
{
    QProcess::startDetached(QCoreApplication::applicationFilePath(), {folder});
}

void FileOps::openTerminalAt(const QString &folder)
{
    // The user's choice first: $TERMINAL, then the freedesktop default-terminal
    // launcher, then a list of common terminals.
    const QString chosen = qEnvironmentVariable("TERMINAL");
    if (!chosen.isEmpty() && !QStandardPaths::findExecutable(chosen).isEmpty()) {
        QProcess::startDetached(chosen, {}, folder);
        return;
    }
    if (!QStandardPaths::findExecutable(QStringLiteral("xdg-terminal-exec")).isEmpty()) {
        QProcess::startDetached(QStringLiteral("xdg-terminal-exec"), {}, folder);
        return;
    }
    const QStringList candidates = {QStringLiteral("kitty"), QStringLiteral("foot"),
                                    QStringLiteral("alacritty"), QStringLiteral("konsole"),
                                    QStringLiteral("xterm")};
    for (const QString &term : candidates) {
        if (!QStandardPaths::findExecutable(term).isEmpty()) {
            QProcess::startDetached(term, {}, folder);
            return;
        }
    }
    Q_EMIT error(tr("No terminal emulator found."));
}
