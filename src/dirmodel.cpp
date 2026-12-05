// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
#include "dirmodel.h"
#include "fileops.h"

#include <QElapsedTimer>
#include <QFileInfo>
#include "urlutil.h"

#include <QSet>

#include <QCollator>
#include <QDir>
#include <QLocale>
#include <QMimeDatabase>
#include <QUrl>

#include <KCoreDirLister>
#include <KIO/Job>
#include <KIO/PreviewJob>

#include <algorithm>

namespace
{
// Natural ordering, so "file10" sorts after "file9" the way Explorer does.
const QCollator &collator()
{
    static const QCollator c = [] {
        QCollator col;
        col.setNumericMode(true);
        col.setCaseSensitivity(Qt::CaseInsensitive);
        return col;
    }();
    return c;
}

// Type text for sorting, from the extension only. KFileItem::mimeComment()
// content-sniffs ambiguous files — running that O(n log n) times inside
// std::sort froze the UI on folders full of extension-less files.
QString cheapTypeText(const KFileItem &item)
{
    if (item.isDir()) {
        return QString(); // sorts together, then by name
    }
    // One lookup per extension, not per file: a folder has thousands of files
    // and a handful of extensions.
    static QMimeDatabase db;
    static QHash<QString, QString> byExtension;
    const QString name = item.name();
    const int dot = name.lastIndexOf(QLatin1Char('.'));
    if (dot <= 0) {
        return db.mimeTypeForFile(name, QMimeDatabase::MatchExtension).comment();
    }
    // "tar.gz" style double extensions matter to the MIME database
    const int previous = name.lastIndexOf(QLatin1Char('.'), dot - 1);
    const QString key = name.mid(previous > 0 && dot - previous <= 5 ? previous : dot).toLower();
    const auto hit = byExtension.constFind(key);
    if (hit != byExtension.constEnd()) {
        return *hit;
    }
    const QString text = db.mimeTypeForFile(name, QMimeDatabase::MatchExtension).comment();
    byExtension.insert(key, text);
    return text;
}
}

DirModel::DirModel(QObject *parent)
    : QAbstractListModel(parent)
    , m_lister(new KCoreDirLister(this))
{
    m_lister->setAutoUpdate(true);

    // indexOfPath() is called per selected item from QML; keep a path -> row
    // map, rebuilt lazily after anything moves rows around.
    const auto dirty = [this]() { m_pathIndexDirty = true; };
    connect(this, &QAbstractItemModel::rowsInserted, this, dirty);
    connect(this, &QAbstractItemModel::rowsRemoved, this, dirty);
    connect(this, &QAbstractItemModel::modelReset, this, dirty);
    connect(this, &QAbstractItemModel::layoutChanged, this, dirty);
    m_lister->setShowHiddenFiles(m_showHidden);

    connect(m_lister, &KCoreDirLister::started, this, [this](const QUrl &) {
        m_error.clear();
        Q_EMIT errorStringChanged();
        setLoading(true);
    });

    m_rebuildTimer.setSingleShot(true);
    m_rebuildTimer.setInterval(250);
    connect(&m_rebuildTimer, &QTimer::timeout, this, &DirModel::rebuildRows);
    const auto finished = [this]() {
        if (m_rebuildTimer.isActive()) {
            rebuildRows(); // whatever arrived since the last timed rebuild
        }
        setLoading(false);
    };
    connect(m_lister, &KCoreDirLister::completed, this, finished);
    connect(m_lister, &KCoreDirLister::canceled, this, finished);

    connect(m_lister, &KCoreDirLister::clear, this, [this]() {
        beginResetModel();
        m_all.clear();
        m_rebuildTimer.stop();
        m_rows.clear();
        m_titles.clear();
        endResetModel();
        Q_EMIT countChanged();
    });

    connect(m_lister, &KCoreDirLister::itemsAdded, this,
            [this](const QUrl &, const KFileItemList &items) {
                m_all.reserve(m_all.size() + items.size());

                // The initial listing, and huge batches, go through one
                // wholesale rebuild: per-row insertion costs a model-change
                // round trip through every delegate per file, which is what
                // made 50k-file folders crawl. A moderate batch into a folder
                // already on screen (paste, extract) is inserted in place, so
                // the view does not jump back to the top.
                if (m_rows.isEmpty() || items.size() > 2000 || m_groupKey != GroupNone || m_loading) {
                    for (const KFileItem &item : items) {
                        m_all.append(item);
                    }
                    // A folder still being listed arrives in batches of a few hundred:
                    // show the first one at once, then at most a few rebuilds a second
                    // (one per batch made big folders quadratic).
                    if (!m_loading || m_rows.isEmpty()) {
                        rebuildRows();
                    } else if (!m_rebuildTimer.isActive()) {
                        m_rebuildTimer.start();
                    }
                    return;
                }

                for (const KFileItem &item : items) {
                    m_all.append(item);
                    if (!accepts(item)) {
                        continue;
                    }
                    const auto it = std::lower_bound(
                        m_rows.begin(), m_rows.end(), item,
                        [this](const KFileItem &a, const KFileItem &b) { return lessThan(a, b); });
                    const int row = int(it - m_rows.begin());
                    beginInsertRows(QModelIndex(), row, row);
                    m_rows.insert(it, item);
                    endInsertRows();
                }
                Q_EMIT countChanged();
            });

    connect(m_lister, &KCoreDirLister::itemsDeleted, this, [this](const KFileItemList &items) {
        // One pass over each list, not one per deleted item: trashing 10k
        // files used to cost 10k full scans plus 10k single-row removals.
        QSet<QUrl> gone;
        gone.reserve(items.size());
        for (const KFileItem &item : items) {
            gone.insert(item.url());
        }
        m_all.removeIf([&gone](const KFileItem &x) { return gone.contains(x.url()); });
        if (m_groupKey != GroupNone) {
            rebuildRows();
            return;
        }

        QList<int> rows;
        for (int row = 0; row < m_rows.size(); ++row) {
            if (gone.contains(m_rows.at(row).url())) {
                rows.append(row);
            }
        }
        // Remove contiguous runs from the bottom up so earlier indexes stay valid.
        for (qsizetype i = rows.size() - 1; i >= 0;) {
            const int last = rows.at(i);
            int first = last;
            while (i > 0 && rows.at(i - 1) == first - 1) {
                --i;
                --first;
            }
            --i;
            beginRemoveRows(QModelIndex(), first, last);
            m_rows.remove(first, last - first + 1);
            endRemoveRows();
        }
        Q_EMIT countChanged();
    });

    // Attribute refreshes (size ticking up during a download, dates, perms)
    // update rows in place. Resetting the model here — the old behavior —
    // dropped the selection and scrolled to the top on every size change of
    // any file in the folder, over and over while anything was writing to it.
    // The sort order is allowed to drift until the next explicit re-sort;
    // that is the same tradeoff Dolphin makes.
    connect(m_lister, &KCoreDirLister::refreshItems, this,
            [this](const QList<QPair<KFileItem, KFileItem>> &items) {
                QHash<QUrl, KFileItem> fresh;
                fresh.reserve(items.size());
                for (const auto &pair : items) {
                    fresh.insert(pair.first.url(), pair.second);
                }
                for (KFileItem &x : m_all) {
                    const auto it = fresh.constFind(x.url());
                    if (it != fresh.constEnd()) {
                        x = *it;
                    }
                }
                for (qsizetype row = 0; row < m_rows.size(); ++row) {
                    const auto it = fresh.constFind(m_rows.at(row).url());
                    if (it != fresh.constEnd()) {
                        m_rows[row] = *it;
                        const QModelIndex idx = index(int(row));
                        Q_EMIT dataChanged(idx, idx);
                    }
                }
                // A rename arrives as a refresh with a new URL.
                m_pathIndexDirty = true;
            });

    connect(m_lister, &KCoreDirLister::jobError, this, [this](KIO::Job *job) {
        m_error = job ? job->errorString() : tr("Could not read this folder.");
        Q_EMIT errorStringChanged();
        setLoading(false);
    });
}

DirModel::~DirModel() = default;

bool DirModel::hasPreview(const QString &mime)
{
    // Folders and plain text stay icons, as in Explorer; text "thumbnails"
    // of source files read as noise at icon size.
    if (mime.isEmpty() || mime == QLatin1String("inode/directory") || mime.startsWith(QLatin1String("text/"))) {
        return false;
    }
    static const QStringList supported = KIO::PreviewJob::supportedMimeTypes();
    static QHash<QString, bool> cache;
    const auto hit = cache.constFind(mime);
    if (hit != cache.constEnd()) {
        return *hit;
    }
    const QString group = mime.section(QLatin1Char('/'), 0, 0) + QStringLiteral("/*");
    const bool ok = supported.contains(mime) || supported.contains(group);
    cache.insert(mime, ok);
    return ok;
}

void DirModel::setLoading(bool on)
{
    if (m_loading == on) {
        return;
    }
    m_loading = on;
    Q_EMIT loadingChanged();
}

QUrl DirModel::folderUrl() const
{
    // Non-file schemes (trash:/, and whatever else KIO can list) pass through
    // as URLs; everything else is a local path.
    if (isSchemeLocation(m_folder)) {
        return QUrl(m_folder);
    }
    return QUrl::fromLocalFile(m_folder);
}

void DirModel::setFolder(const QString &path)
{
    QString clean = path;
    if (clean.startsWith(QLatin1String("file://"))) {
        clean = QUrl(clean).toLocalFile();
    }
    if (clean.isEmpty()) {
        return;
    }
    const bool remote = isSchemeLocation(clean);
    if (!remote && clean.size() > 1 && clean.endsWith(QLatin1Char('/'))) {
        clean.chop(1);
    }
    if (clean == m_folder) {
        return;
    }
    // Do not start listing a folder that is just being renamed (Enter twice on
    // the name field, a double-click as it commits): see FileOps::isRenaming.
    if (!remote && FileOps::isRenaming(clean)) {
        return;
    }

    m_folder = clean;
    Q_EMIT folderChanged();

    m_lister->openUrl(folderUrl());
}

QString DirModel::folderName() const
{
    if (m_folder == QLatin1String("/")) {
        return QStringLiteral("/");
    }
    if (m_folder == QDir::homePath()) {
        return tr("Home");
    }
    if (m_folder.startsWith(QLatin1String("trash:"))) {
        return tr("Trash");
    }
    return m_folder.section(QLatin1Char('/'), -1);
}

void DirModel::reload()
{
    if (!m_folder.isEmpty()) {
        m_lister->openUrl(folderUrl(), KCoreDirLister::Reload);
    }
}

void DirModel::setShowHidden(bool on)
{
    if (m_showHidden == on) {
        return;
    }
    m_showHidden = on;
    m_lister->setShowHiddenFiles(on);
    m_lister->emitChanges();
    Q_EMIT showHiddenChanged();
    // emitChanges() feeds new items through itemsAdded/itemsDeleted, but the
    // ones already in m_all still need re-filtering.
    rebuildRows();
}

void DirModel::setFilterText(const QString &text)
{
    if (m_filter == text) {
        return;
    }
    m_filter = text;
    Q_EMIT filterTextChanged();
    rebuildRows();
}

void DirModel::setTypeFilter(const QStringList &filter)
{
    if (m_typeFilter == filter) {
        return;
    }
    m_typeFilter = filter;
    m_typeGlobs.clear();
    m_typeMimes.clear();
    for (const QString &entry : filter) {
        if (entry.startsWith(QLatin1String("mime:"))) {
            m_typeMimes << entry.mid(5);
        } else if (!entry.isEmpty()) {
            m_typeGlobs << QRegularExpression(QRegularExpression::wildcardToRegularExpression(entry),
                                              QRegularExpression::CaseInsensitiveOption);
        }
    }
    Q_EMIT typeFilterChanged();
    rebuildRows();
}

bool DirModel::typeMatches(const KFileItem &item) const
{
    if (m_typeFilter.isEmpty() || item.isDir()) {
        return true;
    }
    for (const QRegularExpression &glob : m_typeGlobs) {
        if (glob.match(item.name()).hasMatch()) {
            return true;
        }
    }
    if (m_typeMimes.isEmpty()) {
        return false;
    }
    const QMimeType mime = item.currentMimeType();
    for (const QString &wanted : m_typeMimes) {
        // "image/*" is what portals send for "all images".
        if (wanted.endsWith(QLatin1String("/*")) ? mime.name().startsWith(wanted.chopped(1))
                                                  : mime.inherits(wanted)) {
            return true;
        }
    }
    return false;
}

void DirModel::setSortKey(SortKey key)
{
    if (m_sortKey == key) {
        return;
    }
    m_sortKey = key;
    Q_EMIT sortChanged();
    rebuildRows();
}

void DirModel::setSortAscending(bool on)
{
    if (m_sortAscending == on) {
        return;
    }
    m_sortAscending = on;
    Q_EMIT sortChanged();
    rebuildRows();
}

void DirModel::setGroupKey(GroupKey key)
{
    if (m_groupKey == key) {
        return;
    }
    m_groupKey = key;
    Q_EMIT sortChanged();
    rebuildRows();
}

DirModel::Group DirModel::groupOf(const KFileItem &item) const
{
    switch (m_groupKey) {
    case GroupByDate: {
        // Day boundaries as plain seconds, worked out once a minute at most.
        static qint64 bounds[5];
        static qint64 computedAt = 0;
        static QString titles[7];
        const qint64 now = QDateTime::currentSecsSinceEpoch();
        if (now - computedAt > 60 || titles[0].isEmpty()) {
            const QDate today = QDate::currentDate();
            const auto start = [](const QDate &d) { return d.startOfDay().toSecsSinceEpoch(); };
            bounds[0] = start(today);
            bounds[1] = start(today.addDays(-1));
            bounds[2] = start(today.addDays(1 - today.dayOfWeek()));
            bounds[3] = start(QDate(today.year(), today.month(), 1));
            bounds[4] = start(QDate(today.year(), 1, 1));
            computedAt = now;
            titles[0] = tr("Today");
            titles[1] = tr("Yesterday");
            titles[2] = tr("Earlier this week");
            titles[3] = tr("Earlier this month");
            titles[4] = tr("Earlier this year");
            titles[5] = tr("A long time ago");
            titles[6] = tr("Unknown date");
        }
        const qint64 t = item.entry().numberValue(KIO::UDSEntry::UDS_MODIFICATION_TIME, -1);
        if (t < 0) return {6, titles[6]};
        for (int i = 0; i < 5; ++i) {
            if (t >= bounds[i]) return {i, titles[i]};
        }
        return {5, titles[5]};
    }
    case GroupByType:
        if (item.isDir()) {
            return {0, tr("Folders")};
        } else {
            QString type = cheapTypeText(item);
            if (!type.isEmpty()) {
                type[0] = type.at(0).toUpper();
            }
            return {1, type};
        }
    case GroupBySize: {
        if (item.isDir()) return {0, tr("Folders")};
        const KIO::filesize_t size = item.size();
        if (size >= (1ULL << 30)) return {1, tr("Huge (over 1 GB)")};
        if (size >= (128ULL << 20)) return {2, tr("Large (128 MB – 1 GB)")};
        if (size >= (1ULL << 20)) return {3, tr("Medium (1 – 128 MB)")};
        if (size >= (16ULL << 10)) return {4, tr("Small (16 kB – 1 MB)")};
        if (size > 0) return {5, tr("Tiny (under 16 kB)")};
        return {6, tr("Empty")};
    }
    case GroupByName: {
        const QString name = item.name();
        const QChar first = name.isEmpty() ? QChar(u'#') : name.at(0).toUpper();
        if (first.isDigit()) return {0, QStringLiteral("0 – 9")};
        if (!first.isLetter()) return {0, QStringLiteral("#")};
        return {1, QString(first)};
    }
    case GroupNone:
        break;
    }
    return {};
}

void DirModel::setFoldersFirst(bool on)
{
    if (m_foldersFirst == on) {
        return;
    }
    m_foldersFirst = on;
    Q_EMIT sortChanged();
    rebuildRows();
}

bool DirModel::accepts(const KFileItem &item) const
{
    if (!m_showHidden && item.isHidden()) {
        return false;
    }
    if (!m_filter.isEmpty() && !item.name().contains(m_filter, Qt::CaseInsensitive)) {
        return false;
    }
    return typeMatches(item);
}

bool DirModel::lessThan(const KFileItem &a, const KFileItem &b) const
{
    if (m_foldersFirst && a.isDir() != b.isDir()) {
        return a.isDir(); // directories always above files, regardless of direction
    }

    int cmp = 0;
    switch (m_sortKey) {
    case SortBySize:
        // Directories have no meaningful size; fall back to name among them.
        if (!a.isDir() && !b.isDir()) {
            cmp = a.size() < b.size() ? -1 : (a.size() > b.size() ? 1 : 0);
        }
        break;
    case SortByModified: {
        const QDateTime ta = a.time(KFileItem::ModificationTime);
        const QDateTime tb = b.time(KFileItem::ModificationTime);
        cmp = ta < tb ? -1 : (ta > tb ? 1 : 0);
        break;
    }
    case SortByCreated:
    case SortByAccessed: {
        const auto which = m_sortKey == SortByCreated ? KFileItem::CreationTime : KFileItem::AccessTime;
        QDateTime ta = a.time(which);
        QDateTime tb = b.time(which);
        // Filesystems without a birth time: fall back to the modification time.
        if (!ta.isValid()) ta = a.time(KFileItem::ModificationTime);
        if (!tb.isValid()) tb = b.time(KFileItem::ModificationTime);
        cmp = ta < tb ? -1 : (ta > tb ? 1 : 0);
        break;
    }
    case SortByExtension: {
        // Folders have none; files without one come first.
        const QString ea = a.isDir() ? QString() : QFileInfo(a.name()).suffix();
        const QString eb = b.isDir() ? QString() : QFileInfo(b.name()).suffix();
        cmp = collator().compare(ea, eb);
        break;
    }
    case SortByType:
        cmp = collator().compare(cheapTypeText(a), cheapTypeText(b));
        break;
    case SortByName:
        break;
    }

    if (cmp == 0) {
        cmp = collator().compare(a.name(), b.name());
    }
    return m_sortAscending ? cmp < 0 : cmp > 0;
}

void DirModel::rebuildRows()
{
    QElapsedTimer timer;
    timer.start();
    m_rebuildTimer.stop();
    beginResetModel();
    m_rows.clear();
    m_titles.clear();

    // Everything the comparison needs is worked out once per item, not once per
    // comparison: collation keys instead of locale-aware string compares, dates
    // as plain numbers. Sorting 50k files by date took seconds without this.
    struct Entry {
        KFileItem item;
        Group group;
        QCollatorSortKey name;
        QCollatorSortKey text;
        qint64 number;
        bool dir;
    };
    const bool grouped = m_groupKey != GroupNone;
    const QCollator &col = collator();
    // Straight from the listing entry (seconds), without building a QDateTime per file.
    const auto stamp = [](const KFileItem &item, uint field) {
        qint64 t = item.entry().numberValue(field, -1);
        if (t < 0) {
            t = item.entry().numberValue(KIO::UDSEntry::UDS_MODIFICATION_TIME, 0); // no birth time here
        }
        return t;
    };
    std::vector<Entry> entries;
    entries.reserve(size_t(m_all.size()));
    for (const KFileItem &item : std::as_const(m_all)) {
        if (!accepts(item)) {
            continue;
        }
        const bool dir = item.isDir();
        qint64 number = 0;
        QString text;
        switch (m_sortKey) {
        case SortBySize: number = dir ? 0 : qint64(item.size()); break;
        case SortByModified: number = stamp(item, KIO::UDSEntry::UDS_MODIFICATION_TIME); break;
        case SortByCreated: number = stamp(item, KIO::UDSEntry::UDS_CREATION_TIME); break;
        case SortByAccessed: number = stamp(item, KIO::UDSEntry::UDS_ACCESS_TIME); break;
        case SortByType: text = cheapTypeText(item); break;
        case SortByExtension: text = dir ? QString() : QFileInfo(item.name()).suffix(); break;
        case SortByName: break;
        }
        entries.push_back({item, grouped ? groupOf(item) : Group(), col.sortKey(item.name()), col.sortKey(text), number, dir});
    }
    if (grouped) {
        // Rank the handful of distinct headings once, so the sort compares numbers.
        QStringList titles;
        QHash<QString, int> rank;
        for (const Entry &entry : entries) {
            if (!rank.contains(entry.group.title)) {
                rank.insert(entry.group.title, 0);
                titles.append(entry.group.title);
            }
        }
        std::sort(titles.begin(), titles.end(), [&col](const QString &a, const QString &b) { return col.compare(a, b) < 0; });
        for (int i = 0; i < titles.size(); ++i) {
            rank[titles.at(i)] = i;
        }
        for (Entry &entry : entries) {
            entry.group.order = entry.group.order * 100000 + rank.value(entry.group.title);
        }
    }
    const qint64 tKeys = timer.elapsed();
    const bool sizeKey = m_sortKey == SortBySize;
    std::sort(entries.begin(), entries.end(), [&](const Entry &a, const Entry &b) {
        if (grouped) {
            // Groups first, in their own fixed order; the chosen sorting inside each.
            if (a.group.order != b.group.order) {
                return a.group.order < b.group.order;
            }
        }
        if (m_foldersFirst && a.dir != b.dir) {
            return a.dir; // directories always above files, regardless of direction
        }
        int cmp = 0;
        // Directories have no meaningful size; fall back to name among them.
        if (!sizeKey || (!a.dir && !b.dir)) {
            cmp = a.number < b.number ? -1 : (a.number > b.number ? 1 : 0);
        }
        if (cmp == 0) {
            cmp = a.text.compare(b.text);
        }
        if (cmp == 0) {
            cmp = a.name.compare(b.name);
        }
        return m_sortAscending ? cmp < 0 : cmp > 0;
    });
    const qint64 tSort = timer.elapsed();
    m_rows.reserve(qsizetype(entries.size()));
    if (grouped) {
        m_titles.reserve(qsizetype(entries.size()));
    }
    for (const Entry &entry : entries) {
        m_rows.append(entry.item);
        if (grouped) {
            m_titles.append(entry.group.title);
        }
    }
    const qint64 tCopy = timer.elapsed();
    endResetModel();
    if (qEnvironmentVariableIsSet("IXFM_TIMING")) {
        qInfo("rebuildRows: %lld rows in %lld ms (keys %lld, sort %lld, copy %lld, views %lld)", qlonglong(m_rows.size()),
              qlonglong(timer.elapsed()), qlonglong(tKeys), qlonglong(tSort - tKeys), qlonglong(tCopy - tSort),
              qlonglong(timer.elapsed() - tCopy));
    }
    Q_EMIT countChanged();
}

int DirModel::indexOfName(const QString &name) const
{
    for (int i = 0; i < m_rows.size(); ++i) {
        if (m_rows.at(i).name() == name) {
            return i;
        }
    }
    return -1;
}

int DirModel::indexOfPath(const QString &path) const
{
    if (m_pathIndexDirty) {
        m_pathIndex.clear();
        m_pathIndex.reserve(m_rows.size());
        for (int i = 0; i < m_rows.size(); ++i) {
            const KFileItem &item = m_rows.at(i);
            const QString local = item.localPath().isEmpty() ? item.url().toLocalFile() : item.localPath();
            // Same key PathRole hands to QML: the URL for non-local items.
            m_pathIndex.insert(local.isEmpty() ? item.url().toString() : local, i);
        }
        m_pathIndexDirty = false;
    }
    return m_pathIndex.value(path, -1);
}

void DirModel::setSelectedPaths(const QStringList &paths)
{
    if (paths == m_selectedPaths) {
        return;
    }
    const QSet<QString> next(paths.cbegin(), paths.cend());
    // Rows whose state flipped: in exactly one of the two sets.
    QList<int> rows;
    const auto collect = [this, &rows](const QSet<QString> &from, const QSet<QString> &other) {
        for (const QString &path : from) {
            if (!other.contains(path)) {
                const int row = indexOfPath(path);
                if (row >= 0) {
                    rows.append(row);
                }
            }
        }
    };
    collect(m_selected, next);
    collect(next, m_selected);
    m_selected = next;
    m_selectedPaths = paths;

    if (!rows.isEmpty()) {
        // Coalesce into contiguous runs: Ctrl+A is one signal, not ten thousand.
        std::sort(rows.begin(), rows.end());
        int first = rows.first(), last = first;
        for (int i = 1; i < rows.size(); ++i) {
            if (rows.at(i) == last + 1) {
                last = rows.at(i);
                continue;
            }
            Q_EMIT dataChanged(index(first), index(last), {SelectedRole});
            first = last = rows.at(i);
        }
        Q_EMIT dataChanged(index(first), index(last), {SelectedRole});
    }
    Q_EMIT selectedPathsChanged();
}

QVariantMap DirModel::itemAt(int row) const
{
    QVariantMap out;
    if (row < 0 || row >= m_rows.size()) {
        return out;
    }
    const QModelIndex idx = index(row);
    const QHash<int, QByteArray> names = roleNames();
    for (auto it = names.cbegin(); it != names.cend(); ++it) {
        out.insert(QString::fromUtf8(it.value()), data(idx, it.key()));
    }
    return out;
}

int DirModel::rowCount(const QModelIndex &parent) const
{
    return parent.isValid() ? 0 : int(m_rows.size());
}

QVariant DirModel::data(const QModelIndex &index, int role) const
{
    if (!index.isValid() || index.row() < 0 || index.row() >= m_rows.size()) {
        return {};
    }
    const KFileItem &item = m_rows.at(index.row());

    switch (role) {
    case NameRole:
        return item.name();
    case UrlRole:
        return item.url().toString();
    case PathRole: {
        // Trash (and other non-local) entries have no local path; hand QML the
        // URL string so operations can still address the item.
        const QString local = item.localPath().isEmpty() ? item.url().toLocalFile() : item.localPath();
        return local.isEmpty() ? item.url().toString() : local;
    }
    case GroupTitleRole:
        return groupTitleAt(index.row());
    case SelectedRole: {
        if (m_selected.isEmpty()) {
            return false;
        }
        const QString local = item.localPath().isEmpty() ? item.url().toLocalFile() : item.localPath();
        return m_selected.contains(local.isEmpty() ? item.url().toString() : local);
    }
    case IsDirRole:
        return item.isDir();
    case IsLinkRole:
        return item.isLink();
    case IsHiddenRole:
        return item.isHidden();
    case SizeRole:
        return qlonglong(item.size());
    case SizeTextRole: {
        if (item.isDir()) {
            return QString();
        }
        return QLocale().formattedDataSize(qint64(item.size()), 1, QLocale::DataSizeTraditionalFormat);
    }
    case ModifiedRole:
        return item.time(KFileItem::ModificationTime);
    case ModifiedTextRole: {
        const QDateTime t = item.time(KFileItem::ModificationTime);
        if (!t.isValid()) {
            return QString();
        }
        return QLocale().toString(t, QLocale::ShortFormat);
    }
    case IconNameRole:
        return item.iconName();
    case MimeTypeRole:
        return item.mimetype();
    case TypeTextRole:
        return item.isDir() ? tr("Folder") : item.mimeComment();
    case IsImageRole:
        // "Has a content preview": whatever the installed thumbnailers can
        // render (images, video with ffmpegthumbs, PDFs, ebooks, ODF, fonts…),
        // like Dolphin — not just images.
        return hasPreview(item.mimetype());
    default:
        return {};
    }
}

QHash<int, QByteArray> DirModel::roleNames() const
{
    return {
        {NameRole, "name"},
        {UrlRole, "url"},
        {PathRole, "path"},
        {SelectedRole, "selected"},
        {IsDirRole, "isDir"},
        {IsLinkRole, "isLink"},
        {IsHiddenRole, "isHidden"},
        {SizeRole, "size"},
        {SizeTextRole, "sizeText"},
        {ModifiedRole, "modified"},
        {ModifiedTextRole, "modifiedText"},
        {IconNameRole, "iconName"},
        {MimeTypeRole, "mimeType"},
        {TypeTextRole, "typeText"},
        {IsImageRole, "isImage"},
        {GroupTitleRole, "groupTitle"},
    };
}
