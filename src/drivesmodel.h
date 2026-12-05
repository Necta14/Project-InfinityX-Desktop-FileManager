// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
#pragma once

#include <QAbstractListModel>
#include <QSet>
#include <QQmlEngine>
#include <QHash>
#include <QPair>
#include <QString>
#include <QThreadPool>
#include <QVector>

/*
 * Backs the "This PC" landing page: the system disk as C:, then every real
 * storage volume Solid knows about, lettered D: onwards, Windows-style.
 *
 * Volume names come from the filesystem's volume label (the "Date" on the SD
 * card here) — that is the same metadata Windows shows and writes when you
 * rename a drive. A mounted volume can additionally override it via the
 * label= key in an autorun.inf at its root, which is the file Windows actually
 * drops on some drives.
 */
class DrivesModel : public QAbstractListModel
{
    Q_OBJECT
    QML_ELEMENT

    Q_PROPERTY(int count READ rowCount NOTIFY countChanged)

public:
    enum Roles {
        NameRole = Qt::UserRole + 1,
        LetterRole,      // "C", "D", ...
        DisplayNameRole, // "CachyOS (C:)"
        IconRole,
        PathRole,        // where a double-click navigates to
        MountedRole,
        IsSystemRole,
        IsRemovableRole,
        IsOpticalRole,
        FsTypeRole,
        TotalBytesRole,
        FreeBytesRole,
        UsedRatioRole,
        CapacityTextRole, // "112 GB liberi din 238 GB"
        UdiRole,
        DeviceRole,       // block device node, for Format…
    };
    Q_ENUM(Roles)

    explicit DrivesModel(QObject *parent = nullptr);

    int rowCount(const QModelIndex &parent = QModelIndex()) const override;
    QVariant data(const QModelIndex &index, int role) const override;
    QHash<int, QByteArray> roleNames() const override;

    /// Mounts the volume if needed. Emits mountFinished with the path to open,
    /// or an error string. Called when the user activates a drive tile.
    Q_INVOKABLE void activate(int row);
    Q_INVOKABLE void unmount(int row);
    /// Re-reads free space without rebuilding the list (cheap, for a timer).
    Q_INVOKABLE void refreshUsage();
    /// Letters D–Z a drive may move to: its own plus every one nobody holds.
    Q_INVOKABLE QStringList availableLetters(int row) const;
    /// Moves a drive to another letter; remembered per volume like Windows does.
    Q_INVOKABLE bool setLetter(int row, const QString &letter);
    /// Hands the volume to GNOME Disks, which owns formatting on this desktop.
    Q_INVOKABLE void format(int row);

Q_SIGNALS:
    void countChanged();
    void mountFinished(const QString &path);
    void error(const QString &message);

private:
    struct Drive {
        QString udi;      // empty for the synthetic system entry
        QString key;      // filesystem UUID, else the udi: what the letter is remembered by
        QString device;   // /dev node
        QString label;    // raw volume label, may be empty
        QString name;     // resolved display name without the letter
        QString letter;
        QString icon;
        QString path;
        bool mounted = false;
        bool isSystem = false;
        bool removable = false;
        bool optical = false;
        QString fsType;
        qint64 total = 0;
        qint64 free = 0;
    };

    void rebuild();
    void updateUsage(Drive &d) const;
    /// Reads label= out of an autorun.inf at the volume root, if present.
    static QString autorunLabel(const QString &mountPath);
    static QString systemName();
    /// Letters live in ~/.config/thispc/letters.ini, shared with the
    /// thispc:/ KIO worker so Dolphin and File Manager agree on what E: is.
    static QString lettersFile();
    static QString settingsKey(const QString &key);

    QVector<Drive> m_drives;
    // Mounts currently in flight, keyed by the stable udi (row indexes go
    // stale the moment the mount triggers a device-list rebuild).
    QSet<QString> m_setupInFlight;
    // Free space, filled off the GUI thread by refreshUsage(); key -> (total, free).
    QHash<QString, QPair<qint64, qint64>> m_usageCache;
    QThreadPool m_usagePool;
    bool m_usageBusy = false;
    // autorun.inf labels, read on the same background pass (a dead mount must
    // not freeze the window); mount path -> label ("" = none).
    QHash<QString, QString> m_autorunCache;
};

/*
 * One DrivesModel for the whole process. The sidebar and every "This PC" page
 * used to create their own, each enumerating Solid and re-reading the letters
 * on every device event.
 */
class Drives : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON
    Q_PROPERTY(DrivesModel *model READ model CONSTANT)
public:
    explicit Drives(QObject *parent = nullptr)
        : QObject(parent)
        , m_model(new DrivesModel(this))
    {
    }
    DrivesModel *model() const { return m_model; }

private:
    DrivesModel *m_model;
};
