// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
#pragma once

#include "dirmodel.h"

#include <QAbstractTableModel>
#include <QPointer>
#include <qqmlregistration.h>

/*
 * A grouped folder laid out as a table, for TableView: one short row per group
 * heading, then that group's items wrapped over `columns` cells. (A GridView
 * cannot do this: all its rows have the same height.) The folder model stays
 * flat; cells hand out its roles plus:
 *   kind      "header" | "filler" | the itemKind set by the view
 *   title     heading text (header cells)
 *   flatIndex row in the folder model (item cells)
 */
class GridProxy : public QAbstractTableModel
{
    Q_OBJECT
    QML_ELEMENT
    Q_PROPERTY(DirModel *source READ source WRITE setSource NOTIFY sourceChanged)
    Q_PROPERTY(int columns READ columns WRITE setColumns NOTIFY columnsChanged)
    Q_PROPERTY(QString itemKind READ itemKind WRITE setItemKind NOTIFY itemKindChanged)

public:
    enum Roles { KindRole = Qt::UserRole + 500, TitleRole, FlatIndexRole };

    explicit GridProxy(QObject *parent = nullptr);

    DirModel *source() const { return m_source; }
    void setSource(DirModel *source);
    int columns() const { return m_columns; }
    void setColumns(int columns);
    QString itemKind() const { return m_itemKind; }
    void setItemKind(const QString &kind);

    int rowCount(const QModelIndex &parent = QModelIndex()) const override;
    int columnCount(const QModelIndex &parent = QModelIndex()) const override;
    QVariant data(const QModelIndex &index, int role) const override;
    QHash<int, QByteArray> roleNames() const override;

    Q_INVOKABLE bool isHeaderRow(int row) const;
    /// Table row holding a folder-model row, or -1.
    Q_INVOKABLE int rowOfIndex(int flat) const;
    /// The item one line up (-1) or down (+1), keeping the column where possible.
    Q_INVOKABLE int moveVertically(int flat, int direction) const;
    /// Folder-model rows whose cells touch a rectangle given in content coordinates.
    Q_INVOKABLE QVariantList indicesInRect(qreal x0, qreal y0, qreal x1, qreal y1, qreal cellWidth, qreal cellHeight,
                                           qreal headerHeight) const;

Q_SIGNALS:
    void sourceChanged();
    void columnsChanged();
    void itemKindChanged();

private:
    struct Line {
        int first = 0;  // folder-model row of the first cell
        int count = 0;  // 0 for a heading
        QString title;  // heading text
    };
    void rebuild();
    int lineOfIndex(int flat) const;

    QPointer<DirModel> m_source;
    QVector<Line> m_lines;
    int m_columns = 1;
    QString m_itemKind = QStringLiteral("item");
};
