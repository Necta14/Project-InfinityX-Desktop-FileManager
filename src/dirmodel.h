// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
#pragma once

#include <QAbstractListModel>
#include <QSet>
#include <QTimer>
#include <QStringList>
#include <QRegularExpression>
#include <QHash>
#include <QDateTime>
#include <QQmlEngine>
#include <QVector>

#include <KFileItem>

class KCoreDirLister;

/*
 * The directory listing itself, backed by KCoreDirLister so that listing is
 * asynchronous (a slow or huge directory never blocks the UI) and stays live —
 * files created or deleted by other programs appear and disappear on their own.
 *
 * m_all holds everything the lister reported; m_rows is the filtered and sorted
 * view actually shown. Additions and removals are applied incrementally so the
 * selection and scroll position survive background changes.
 */
class DirModel : public QAbstractListModel
{
    Q_OBJECT
    QML_ELEMENT

    Q_PROPERTY(QString folder READ folder WRITE setFolder NOTIFY folderChanged)
    Q_PROPERTY(QString folderName READ folderName NOTIFY folderChanged)
    Q_PROPERTY(bool loading READ loading NOTIFY loadingChanged)
    Q_PROPERTY(int count READ rowCount NOTIFY countChanged)
    Q_PROPERTY(int totalCount READ totalCount NOTIFY countChanged)
    Q_PROPERTY(bool showHidden READ showHidden WRITE setShowHidden NOTIFY showHiddenChanged)
    Q_PROPERTY(QString filterText READ filterText WRITE setFilterText NOTIFY filterTextChanged)
    // File-type filter of the Open/Save dialog: glob patterns ("*.png") and
    // "mime:" entries ("mime:image/*"). Empty shows everything; folders always show.
    Q_PROPERTY(QStringList typeFilter READ typeFilter WRITE setTypeFilter NOTIFY typeFilterChanged)
    Q_PROPERTY(SortKey sortKey READ sortKey WRITE setSortKey NOTIFY sortChanged)
    Q_PROPERTY(bool sortAscending READ sortAscending WRITE setSortAscending NOTIFY sortChanged)
    Q_PROPERTY(bool foldersFirst READ foldersFirst WRITE setFoldersFirst NOTIFY sortChanged)
    // Items are kept together by group (and carry a "groupTitle" role); sorting applies inside each.
    Q_PROPERTY(GroupKey groupKey READ groupKey WRITE setGroupKey NOTIFY sortChanged)
    Q_PROPERTY(QString errorString READ errorString NOTIFY errorStringChanged)
    Q_PROPERTY(bool isTrash READ isTrash NOTIFY folderChanged)
    // The view's selection, mirrored here so each row carries a "selected" role:
    // a change repaints only the rows that flipped, not every visible delegate.
    Q_PROPERTY(QStringList selectedPaths READ selectedPaths WRITE setSelectedPaths NOTIFY selectedPathsChanged)

public:
    // New keys go at the end: the value is stored in the settings.
    enum SortKey { SortByName, SortBySize, SortByModified, SortByType, SortByCreated, SortByAccessed, SortByExtension };
    Q_ENUM(SortKey)

    enum GroupKey { GroupNone, GroupByDate, GroupByType, GroupBySize, GroupByName };
    Q_ENUM(GroupKey)

    enum Roles {
        NameRole = Qt::UserRole + 1,
        UrlRole,
        PathRole,
        IsDirRole,
        IsLinkRole,
        IsHiddenRole,
        SizeRole,
        SizeTextRole,
        ModifiedRole,
        ModifiedTextRole,
        IconNameRole,
        MimeTypeRole,
        TypeTextRole,
        IsImageRole,
        SelectedRole,
        GroupTitleRole,
    };
    Q_ENUM(Roles)

    explicit DirModel(QObject *parent = nullptr);
    ~DirModel() override;

    int rowCount(const QModelIndex &parent = QModelIndex()) const override;
    QVariant data(const QModelIndex &index, int role) const override;
    QHash<int, QByteArray> roleNames() const override;

    QString folder() const { return m_folder; }
    void setFolder(const QString &path);
    QString folderName() const;
    bool isTrash() const { return m_folder.startsWith(QLatin1String("trash:")); }

    bool loading() const { return m_loading; }
    int totalCount() const { return int(m_all.size()); }

    bool showHidden() const { return m_showHidden; }
    void setShowHidden(bool on);

    QString filterText() const { return m_filter; }
    void setFilterText(const QString &text);

    QStringList typeFilter() const { return m_typeFilter; }
    void setTypeFilter(const QStringList &filter);

    SortKey sortKey() const { return m_sortKey; }
    void setSortKey(SortKey key);

    bool sortAscending() const { return m_sortAscending; }
    void setSortAscending(bool on);

    bool foldersFirst() const { return m_foldersFirst; }
    void setFoldersFirst(bool on);

    GroupKey groupKey() const { return m_groupKey; }
    void setGroupKey(GroupKey key);
    /// Group heading of a row; empty when not grouped.
    Q_INVOKABLE QString groupTitleAt(int row) const { return row >= 0 && row < m_titles.size() ? m_titles.at(row) : QString(); }

    QString errorString() const { return m_error; }

    Q_INVOKABLE void reload();
    /// True when an installed KIO thumbnailer can render this type.
    static bool hasPreview(const QString &mime);
    /// Row index of a file by name, or -1. Used to reveal a freshly created item.
    Q_INVOKABLE int indexOfName(const QString &name) const;
    Q_INVOKABLE int indexOfPath(const QString &path) const;

    QStringList selectedPaths() const { return m_selectedPaths; }
    void setSelectedPaths(const QStringList &paths);
    Q_INVOKABLE bool isSelected(const QString &path) const { return m_selected.contains(path); }
    /// All fields of one row as a plain object, for the details pane.
    Q_INVOKABLE QVariantMap itemAt(int row) const;

Q_SIGNALS:
    void folderChanged();
    void loadingChanged();
    void countChanged();
    void showHiddenChanged();
    void filterTextChanged();
    void typeFilterChanged();
    void sortChanged();
    void errorStringChanged();
    void selectedPathsChanged();

private:
    bool accepts(const KFileItem &item) const;
    bool typeMatches(const KFileItem &item) const;
    bool lessThan(const KFileItem &a, const KFileItem &b) const;
    void rebuildRows();
    struct Group { int order = 0; QString title; };
    Group groupOf(const KFileItem &item) const;
    void setLoading(bool on);
    QUrl folderUrl() const;

    KCoreDirLister *m_lister = nullptr;
    QVector<KFileItem> m_all;
    QVector<KFileItem> m_rows;
    QTimer m_rebuildTimer; // batches of a listing in progress
    QVector<QString> m_titles; // parallel to m_rows while grouped, else empty
    mutable QHash<QString, int> m_pathIndex;
    mutable bool m_pathIndexDirty = true;
    QStringList m_selectedPaths;
    QSet<QString> m_selected;

    QString m_folder;
    QString m_filter;
    QStringList m_typeFilter;
    QList<QRegularExpression> m_typeGlobs;
    QStringList m_typeMimes;
    QString m_error;
    SortKey m_sortKey = SortByName;
    GroupKey m_groupKey = GroupNone;
    bool m_sortAscending = true;
    bool m_foldersFirst = true;
    bool m_showHidden = false;
    bool m_loading = false;
};
