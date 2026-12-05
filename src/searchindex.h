// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
#pragma once

#include <QAbstractListModel>
#include <QElapsedTimer>
#include <QFuture>
#include <QFutureWatcher>
#include <QQmlEngine>
#include <QTimer>
#include <QVector>

#include <atomic>

/*
 * Everything-style search.
 *
 * Everything is fast on Windows because it reads the NTFS master file table
 * once and then keeps the filename list in RAM — the search itself is a plain
 * scan over that list. There is no portable equivalent of the MFT here, but
 * the important half carries over: this home directory holds under 200k
 * entries, so a full in-memory name index costs a few tens of megabytes and a
 * scan over it takes single-digit milliseconds. That is what makes results
 * appear as you type rather than after a walk of the disk.
 *
 * The index is built once on a worker thread and refreshed on demand; the scan
 * also runs off the GUI thread so typing never stutters.
 *
 * Query syntax, kept close to Everything's:
 *   foo bar     all terms must appear (in the name or its path)
 *   ext:png     restrict by extension, repeatable
 *   folder:     only directories
 *   file:       only files
 *   "foo bar"   literal phrase
 */
class SearchIndex : public QAbstractListModel
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON

    Q_PROPERTY(QString query READ query WRITE setQuery NOTIFY queryChanged)
    Q_PROPERTY(QString scope READ scope WRITE setScope NOTIFY scopeChanged)
    Q_PROPERTY(bool indexing READ indexing NOTIFY indexingChanged)
    Q_PROPERTY(bool searching READ searching NOTIFY searchingChanged)
    Q_PROPERTY(int indexedCount READ indexedCount NOTIFY indexedCountChanged)
    Q_PROPERTY(int count READ rowCount NOTIFY countChanged)
    Q_PROPERTY(int totalMatches READ totalMatches NOTIFY countChanged)
    Q_PROPERTY(int lastSearchMs READ lastSearchMs NOTIFY countChanged)

public:
    enum Roles {
        NameRole = Qt::UserRole + 1,
        PathRole,
        FolderRole,
        IsDirRole,
        SizeTextRole,
        ModifiedTextRole,
        IconNameRole,
        IsImageRole,
    };
    Q_ENUM(Roles)

    explicit SearchIndex(QObject *parent = nullptr);
    ~SearchIndex() override;

    int rowCount(const QModelIndex &parent = QModelIndex()) const override;
    QVariant data(const QModelIndex &index, int role) const override;
    QHash<int, QByteArray> roleNames() const override;

    QString query() const { return m_query; }
    void setQuery(const QString &query);

    /// Directory the walk starts from. Defaults to the home directory.
    QString scope() const { return m_scope; }
    void setScope(const QString &scope);

    bool indexing() const { return m_indexing; }
    bool searching() const { return m_searching; }
    int indexedCount() const { return int(m_entries.size()); }
    int totalMatches() const { return m_totalMatches; }
    int lastSearchMs() const { return m_lastSearchMs; }

    /// Rebuilds the index from disk. Safe to call while a search is running.
    Q_INVOKABLE void rebuild();
    Q_INVOKABLE void clear();

Q_SIGNALS:
    void queryChanged();
    void scopeChanged();
    void indexingChanged();
    void searchingChanged();
    void indexedCountChanged();
    void countChanged();

private:
    struct Entry {
        QString path;
        QString name;
        QString lowerName; // precomputed: matching is the hot path, casefolding is not
        qint64 size = 0;
        qint64 modified = 0;
        bool isDir = false;
    };

    struct Hit {
        int entry = 0;
        int score = 0;
    };

    struct Terms {
        QStringList words;      // all must match
        QStringList extensions; // any may match
        bool foldersOnly = false;
        bool filesOnly = false;
        bool valid = false;
    };

    static Terms parse(const QString &query);
    static QVector<Entry> walk(const QString &root, const std::atomic_bool *abort);
    static int score(const Entry &entry, const Terms &terms);

    void startSearch();
    void setIndexing(bool on);
    void setSearching(bool on);

    QVector<Entry> m_entries;
    QVector<Hit> m_hits;

    QString m_query;
    QString m_scope;
    int m_totalMatches = 0;
    int m_lastSearchMs = 0;
    bool m_indexing = false;
    bool m_searching = false;
    // Stale results are handled by QFutureWatcher::setFuture, which detaches
    // from the previous future, so a superseded scan never reports back.
    QElapsedTimer m_searchTimer;

    QTimer m_debounce;
    QFutureWatcher<QVector<Entry>> m_buildWatcher;
    QFutureWatcher<QVector<Hit>> m_searchWatcher;
    // QtConcurrent futures cannot be cancelled mid-run; this flag is what the
    // walker actually polls, so shutdown does not hang behind a full disk walk.
    std::atomic_bool m_abortWalk = false;
};
