// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
#include "searchindex.h"

#include <QFile>

#include <sys/stat.h>

#include <QDir>
#include <QDateTime>
#include <QDirIterator>
#include <QElapsedTimer>
#include <QFileInfo>
#include <QLocale>
#include <QMimeDatabase>
#include <QStandardPaths>
#include <QtConcurrent>

#include <algorithm>

namespace
{
// Directories whose contents are never what someone is looking for, and which
// would otherwise dominate both the index size and the walk time.
bool isNoise(const QString &dirName)
{
    static const QStringList skip = {
        QStringLiteral(".git"),        QStringLiteral("node_modules"),
        QStringLiteral(".cache"),      QStringLiteral("__pycache__"),
        QStringLiteral(".venv"),       QStringLiteral("venv"),
        QStringLiteral(".mozilla"),    QStringLiteral(".steam"),
        QStringLiteral("Trash"),       QStringLiteral(".gradle"),
        QStringLiteral("target"),      QStringLiteral(".rustup"),
        QStringLiteral(".cargo"),      QStringLiteral(".npm"),
    };
    return skip.contains(dirName);
}
}

SearchIndex::SearchIndex(QObject *parent)
    : QAbstractListModel(parent)
    , m_scope(QDir::homePath())
{
    m_debounce.setSingleShot(true);
    m_debounce.setInterval(70); // fast enough to feel live, slow enough to skip keystrokes
    connect(&m_debounce, &QTimer::timeout, this, &SearchIndex::startSearch);

    connect(&m_buildWatcher, &QFutureWatcher<QVector<Entry>>::finished, this, [this]() {
        // m_hits holds indices into m_entries. Swapping the backing store under
        // live hits made every visible row resolve to a different file, so the
        // stale hits are cleared inside the same model reset as the swap.
        beginResetModel();
        m_entries = m_buildWatcher.result();
        m_hits.clear();
        m_totalMatches = 0;
        endResetModel();
        setIndexing(false);
        Q_EMIT indexedCountChanged();
        Q_EMIT countChanged();
        // Anything typed while the walk was running now has something to hit.
        if (!m_query.isEmpty()) {
            startSearch();
        }
    });

    connect(&m_searchWatcher, &QFutureWatcher<QVector<Hit>>::finished, this, [this]() {
        if (m_searchWatcher.isCanceled()) {
            return;
        }
        m_lastSearchMs = int(m_searchTimer.elapsed());
        beginResetModel();
        m_hits = m_searchWatcher.result();
        m_totalMatches = int(m_hits.size());
        endResetModel();
        setSearching(false);
        Q_EMIT countChanged();
    });
}

SearchIndex::~SearchIndex()
{
    // cancel() cannot stop a QtConcurrent::run task; the abort flag is what
    // the walker polls. Without it, closing the window mid-index blocked the
    // GUI thread here until the entire home-directory walk finished.
    m_abortWalk.store(true);
    m_buildWatcher.cancel();
    m_searchWatcher.cancel();
    m_buildWatcher.waitForFinished();
    m_searchWatcher.waitForFinished();
}

void SearchIndex::setIndexing(bool on)
{
    if (m_indexing == on) {
        return;
    }
    m_indexing = on;
    Q_EMIT indexingChanged();
}

void SearchIndex::setSearching(bool on)
{
    if (m_searching == on) {
        return;
    }
    m_searching = on;
    Q_EMIT searchingChanged();
}

void SearchIndex::setScope(const QString &scope)
{
    if (m_scope == scope || scope.isEmpty()) {
        return;
    }
    m_scope = scope;
    Q_EMIT scopeChanged();
    rebuild();
}

void SearchIndex::rebuild()
{
    if (m_indexing) {
        return;
    }
    setIndexing(true);
    m_abortWalk.store(false);
    m_buildWatcher.setFuture(QtConcurrent::run(&SearchIndex::walk, m_scope, &m_abortWalk));
}

QVector<SearchIndex::Entry> SearchIndex::walk(const QString &root, const std::atomic_bool *abort)
{
    QVector<Entry> out;

    // Manual breadth-first descent instead of QDirIterator::Subdirectories:
    // QDirIterator cannot prune, so "skipping" a noise directory still walked
    // its entire contents — .cargo, .npm and friends were being indexed in
    // full, which is exactly the blowup the noise list exists to avoid.
    QVector<QString> pending;
    pending.append(root);

    // Stay on the filesystem the scope lives on, like `find -xdev`: a FUSE or
    // network mount under $HOME (rclone's Google Drive) would otherwise be
    // crawled file by file, and a dead one hangs the walk — and app exit.
    struct stat rootSt {};
    const bool haveRootDev = ::stat(QFile::encodeName(root).constData(), &rootSt) == 0;

    while (!pending.isEmpty()) {
        if (abort && abort->load(std::memory_order_relaxed)) {
            return out;
        }
        const QString dirPath = pending.takeLast();
        QDirIterator it(dirPath,
                        QDir::AllEntries | QDir::NoDotAndDotDot | QDir::Hidden | QDir::System);
        while (it.hasNext()) {
            if (abort && abort->load(std::memory_order_relaxed)) {
                return out;
            }
            it.next();
            const QFileInfo info = it.fileInfo();
            const QString name = info.fileName();
            const bool isDir = info.isDir();

            if (isDir && !info.isSymLink()) {
                if (isNoise(name)) {
                    continue; // recorded nowhere, descended never
                }
                struct stat st {};
                const bool sameDevice = !haveRootDev
                    || (::lstat(QFile::encodeName(info.absoluteFilePath()).constData(), &st) == 0
                        && st.st_dev == rootSt.st_dev);
                if (sameDevice) {
                    pending.append(info.absoluteFilePath());
                }
            }

            Entry e;
            e.path = info.absoluteFilePath();
            e.name = name;
            e.lowerName = name.toLower();
            e.isDir = isDir;
            e.size = isDir ? 0 : info.size();
            e.modified = info.lastModified().toSecsSinceEpoch();
            out.append(std::move(e));
        }
    }

    out.squeeze();
    return out;
}

SearchIndex::Terms SearchIndex::parse(const QString &query)
{
    Terms terms;
    const QString trimmed = query.trimmed();
    if (trimmed.isEmpty()) {
        return terms;
    }

    // Split on spaces, but keep quoted phrases whole.
    QStringList tokens;
    QString current;
    bool inQuotes = false;
    for (const QChar c : trimmed) {
        if (c == QLatin1Char('"')) {
            inQuotes = !inQuotes;
        } else if (c.isSpace() && !inQuotes) {
            if (!current.isEmpty()) {
                tokens.append(current);
                current.clear();
            }
        } else {
            current.append(c);
        }
    }
    if (!current.isEmpty()) {
        tokens.append(current);
    }

    for (const QString &token : std::as_const(tokens)) {
        if (token.startsWith(QLatin1String("ext:"), Qt::CaseInsensitive)) {
            const QString ext = token.mid(4).toLower();
            if (!ext.isEmpty()) {
                terms.extensions.append(ext);
            }
        } else if (!token.compare(QLatin1String("folder:"), Qt::CaseInsensitive)
                   || !token.compare(QLatin1String("folders:"), Qt::CaseInsensitive)) {
            terms.foldersOnly = true;
        } else if (!token.compare(QLatin1String("file:"), Qt::CaseInsensitive)
                   || !token.compare(QLatin1String("files:"), Qt::CaseInsensitive)) {
            terms.filesOnly = true;
        } else {
            terms.words.append(token.toLower());
        }
    }

    terms.valid = !terms.words.isEmpty() || !terms.extensions.isEmpty()
        || terms.foldersOnly || terms.filesOnly;
    return terms;
}

int SearchIndex::score(const Entry &entry, const Terms &terms)
{
    if (terms.foldersOnly && !entry.isDir) {
        return -1;
    }
    if (terms.filesOnly && entry.isDir) {
        return -1;
    }

    if (!terms.extensions.isEmpty()) {
        const int dot = entry.lowerName.lastIndexOf(QLatin1Char('.'));
        if (dot < 0) {
            return -1;
        }
        const QStringView ext = QStringView(entry.lowerName).mid(dot + 1);
        bool matched = false;
        for (const QString &wanted : terms.extensions) {
            if (ext == wanted) {
                matched = true;
                break;
            }
        }
        if (!matched) {
            return -1;
        }
    }

    int total = 0;
    for (const QString &word : terms.words) {
        const int at = entry.lowerName.indexOf(word);
        if (at >= 0) {
            // Rank by how much of the name the term explains and where it lands:
            // an exact name beats a prefix, which beats a match in the middle.
            if (entry.lowerName.size() == word.size()) {
                total += 1000;
            } else if (at == 0) {
                total += 500;
            } else if (entry.lowerName.at(at - 1).isLetterOrNumber() == false) {
                total += 300; // start of a word inside the name
            } else {
                total += 100;
            }
            continue;
        }
        // Falling back to the path keeps "projects notes" style queries working,
        // but scores far lower than a real name match.
        if (entry.path.contains(word, Qt::CaseInsensitive)) {
            total += 20;
            continue;
        }
        return -1; // every term must match somewhere
    }

    // Shallower results first: they are almost always the intended one.
    total -= entry.path.count(QLatin1Char('/'));
    if (entry.isDir) {
        total += 10;
    }
    return total;
}

void SearchIndex::setQuery(const QString &query)
{
    if (m_query == query) {
        return;
    }
    m_query = query;
    Q_EMIT queryChanged();

    if (query.trimmed().isEmpty()) {
        m_debounce.stop();
        clear();
        return;
    }

    // Build lazily: nobody pays for the walk until they actually search.
    if (m_entries.isEmpty() && !m_indexing) {
        rebuild();
    }
    m_debounce.start();
}

void SearchIndex::startSearch()
{
    const Terms terms = parse(m_query);
    if (!terms.valid || m_entries.isEmpty()) {
        clear();
        return;
    }

    m_searchWatcher.cancel();
    setSearching(true);

    // Copied by value into the worker: the index may be replaced by a rebuild
    // while this scan is in flight, and QVector is implicitly shared, so this
    // costs a refcount rather than a copy of the data.
    const QVector<Entry> entries = m_entries;

    // Timed from this thread only. The worker must not touch members — the GUI
    // thread reads them, and a concurrent write would be a data race.
    m_searchTimer.start();

    m_searchWatcher.setFuture(QtConcurrent::run([entries, terms]() {
        QVector<Hit> hits;
        hits.reserve(4096);

        for (int i = 0; i < entries.size(); ++i) {
            const int s = score(entries.at(i), terms);
            if (s >= 0) {
                hits.append({i, s});
            }
        }

        std::sort(hits.begin(), hits.end(), [&entries](const Hit &a, const Hit &b) {
            if (a.score != b.score) {
                return a.score > b.score;
            }
            return entries.at(a.entry).name.size() < entries.at(b.entry).name.size();
        });

        // The list view only ever shows a few screens' worth; capping keeps a
        // three-character query from producing a hundred thousand delegates.
        if (hits.size() > 2000) {
            hits.resize(2000);
        }

        return hits;
    }));
}

void SearchIndex::clear()
{
    if (m_hits.isEmpty()) {
        return;
    }
    beginResetModel();
    m_hits.clear();
    m_totalMatches = 0;
    endResetModel();
    setSearching(false);
    Q_EMIT countChanged();
}

int SearchIndex::rowCount(const QModelIndex &parent) const
{
    return parent.isValid() ? 0 : int(m_hits.size());
}

QVariant SearchIndex::data(const QModelIndex &index, int role) const
{
    if (!index.isValid() || index.row() < 0 || index.row() >= m_hits.size()) {
        return {};
    }
    const int at = m_hits.at(index.row()).entry;
    if (at < 0 || at >= m_entries.size()) {
        return {};
    }
    const Entry &e = m_entries.at(at);

    switch (role) {
    case NameRole:
        return e.name;
    case PathRole:
        return e.path;
    case FolderRole: {
        QString folder = e.path.left(e.path.lastIndexOf(QLatin1Char('/')));
        const QString home = QDir::homePath();
        if (folder.startsWith(home)) {
            folder = QLatin1Char('~') + folder.mid(home.size());
        }
        return folder.isEmpty() ? QStringLiteral("/") : folder;
    }
    case IsDirRole:
        return e.isDir;
    case SizeTextRole:
        return e.isDir ? QString()
                       : QLocale().formattedDataSize(e.size, 1, QLocale::DataSizeTraditionalFormat);
    case ModifiedTextRole:
        return QLocale().toString(QDateTime::fromSecsSinceEpoch(e.modified), QLocale::ShortFormat);
    case IconNameRole: {
        if (e.isDir) {
            return QStringLiteral("folder");
        }
        static QMimeDatabase db;
        return db.mimeTypeForFile(e.path, QMimeDatabase::MatchExtension).iconName();
    }
    case IsImageRole: {
        static QMimeDatabase db;
        const QString type = db.mimeTypeForFile(e.path, QMimeDatabase::MatchExtension).name();
        return type.startsWith(QLatin1String("image/")) || type.startsWith(QLatin1String("video/"));
    }
    default:
        return {};
    }
}

QHash<int, QByteArray> SearchIndex::roleNames() const
{
    return {
        {NameRole, "name"},
        {PathRole, "path"},
        {FolderRole, "folder"},
        {IsDirRole, "isDir"},
        {SizeTextRole, "sizeText"},
        {ModifiedTextRole, "modifiedText"},
        {IconNameRole, "iconName"},
        {IsImageRole, "isImage"},
    };
}
