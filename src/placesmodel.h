// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
#pragma once

#include <QAbstractListModel>
#include <QQmlEngine>
#include <QVector>

/*
 * The sidebar shortcuts: the XDG user directories, plus whatever the user pins.
 * Pinned entries live alongside the built-ins and persist across runs.
 */
class PlacesModel : public QAbstractListModel
{
    Q_OBJECT
    QML_ELEMENT

    Q_PROPERTY(int count READ rowCount NOTIFY countChanged)

public:
    enum Roles {
        NameRole = Qt::UserRole + 1,
        IconRole,
        PathRole,
        SectionRole,
        PinnedRole, // built-ins cannot be removed; pinned ones can
    };
    Q_ENUM(Roles)

    explicit PlacesModel(QObject *parent = nullptr);

    int rowCount(const QModelIndex &parent = QModelIndex()) const override;
    QVariant data(const QModelIndex &index, int role) const override;
    QHash<int, QByteArray> roleNames() const override;

    Q_INVOKABLE void pin(const QString &path);
    Q_INVOKABLE void unpin(const QString &path);
    Q_INVOKABLE bool isPinned(const QString &path) const;

Q_SIGNALS:
    void countChanged();

private:
    struct Place {
        QString name;
        QString icon;
        QString path;
        QString section;
        bool pinned = false;
    };

    void rebuild();
    void savePinned() const;
    QStringList loadPinned() const;

    QVector<Place> m_places;
    QStringList m_pinned;
};
