// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
#pragma once

#include <QAbstractListModel>
#include <QQmlEngine>
#include <QUrl>
#include <QVector>

/*
 * A persistent staging tray.
 *
 * Ordinary cut/copy holds one batch from one place: the moment you copy
 * something else, the previous batch is gone. The dropzone instead accumulates
 * files across as many folders and as much time as you like — five from
 * Downloads, three from Music, four from root — and then moves or copies the
 * whole pile into one destination in a single action.
 *
 * Contents survive restarts, so a collection can be built up over days. Entries
 * whose file no longer exists are dropped silently on load.
 */
class Dropzone : public QAbstractListModel
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON

    Q_PROPERTY(int count READ rowCount NOTIFY countChanged)
    Q_PROPERTY(bool busy READ busy NOTIFY busyChanged)
    Q_PROPERTY(QString totalSizeText READ totalSizeText NOTIFY countChanged)

public:
    enum Roles {
        NameRole = Qt::UserRole + 1,
        PathRole,
        UrlRole,
        IconNameRole,
        IsDirRole,
        SizeTextRole,
        SourceFolderRole, // shown under the name so identical names stay distinguishable
    };
    Q_ENUM(Roles)

    explicit Dropzone(QObject *parent = nullptr);
    ~Dropzone() override;

    int rowCount(const QModelIndex &parent = QModelIndex()) const override;
    QVariant data(const QModelIndex &index, int role) const override;
    QHash<int, QByteArray> roleNames() const override;

    bool busy() const { return m_busy; }
    QString totalSizeText() const;

    /// Accepts local paths or file:// URLs, in any mix. Duplicates are ignored.
    Q_INVOKABLE int add(const QStringList &paths);
    Q_INVOKABLE int addUrls(const QList<QUrl> &urls);
    /// Like addUrls, but says why nothing was staged: {added, duplicates, unusable}.
    Q_INVOKABLE QVariantMap stage(const QList<QUrl> &urls);
    Q_INVOKABLE void removeAt(int row);
    Q_INVOKABLE void clear();
    Q_INVOKABLE bool contains(const QString &path) const;

    /// Development aid (tools/test.sh): delivers a drag-enter/move/drop of
    /// text/uri-list to the window at (x, y), the way the compositor would, so
    /// the real DropArea handlers run. Returns whether the drop was accepted.
    Q_INVOKABLE bool simulateDrop(QObject *window, double x, double y, const QString &uriList) const;

    /// Both report progress through the busy property and finish with done().
    Q_INVOKABLE void moveAllTo(const QString &destinationFolder);
    Q_INVOKABLE void copyAllTo(const QString &destinationFolder);

Q_SIGNALS:
    void countChanged();
    void busyChanged();
    void done(const QString &destination, bool moved);
    void error(const QString &message);

private:
    struct Entry {
        QUrl url;
        QString name;
        QString path;
        QString icon;
        QString sourceFolder;
        bool isDir = false;
        qint64 size = 0;
    };

    void setBusy(bool on);
    void save() const;
    void load();
    void runJob(const QString &destinationFolder, bool move);
    static Entry describe(const QUrl &url);
    QString storagePath() const;

    QVector<Entry> m_entries;
    bool m_busy = false;
};
