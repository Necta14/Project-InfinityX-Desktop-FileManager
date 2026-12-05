// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
#include "gridproxy.h"

GridProxy::GridProxy(QObject *parent)
    : QAbstractTableModel(parent)
{
}

void GridProxy::setSource(DirModel *source)
{
    if (m_source == source) {
        return;
    }
    if (m_source) {
        disconnect(m_source, nullptr, this, nullptr);
    }
    m_source = source;
    if (m_source) {
        const auto again = [this]() { rebuild(); };
        connect(m_source, &QAbstractItemModel::modelReset, this, again);
        connect(m_source, &QAbstractItemModel::rowsInserted, this, again);
        connect(m_source, &QAbstractItemModel::rowsRemoved, this, again);
        connect(m_source, &QAbstractItemModel::layoutChanged, this, again);
        connect(m_source, &QAbstractItemModel::dataChanged, this,
                [this](const QModelIndex &from, const QModelIndex &to, const QList<int> &roles) {
                    const int a = rowOfIndex(from.row());
                    const int b = rowOfIndex(to.row());
                    if (a >= 0 && b >= a) {
                        Q_EMIT dataChanged(index(a, 0), index(b, m_columns - 1), roles);
                    }
                });
    }
    Q_EMIT sourceChanged();
    rebuild();
}

void GridProxy::setColumns(int columns)
{
    columns = qMax(1, columns);
    if (m_columns == columns) {
        return;
    }
    m_columns = columns;
    Q_EMIT columnsChanged();
    rebuild();
}

void GridProxy::setItemKind(const QString &kind)
{
    if (m_itemKind == kind) {
        return;
    }
    m_itemKind = kind;
    Q_EMIT itemKindChanged();
    rebuild();
}

void GridProxy::rebuild()
{
    beginResetModel();
    m_lines.clear();
    const int total = m_source ? m_source->rowCount() : 0;
    int at = 0;
    while (at < total) {
        const QString title = m_source->groupTitleAt(at);
        int end = at + 1;
        while (end < total && m_source->groupTitleAt(end) == title) {
            ++end;
        }
        m_lines.append({at, 0, QStringLiteral("%1  ·  %2").arg(title).arg(end - at)});
        for (int first = at; first < end; first += m_columns) {
            m_lines.append({first, qMin(m_columns, end - first), QString()});
        }
        at = end;
    }
    endResetModel();
}

int GridProxy::rowCount(const QModelIndex &parent) const
{
    return parent.isValid() ? 0 : int(m_lines.size());
}

int GridProxy::columnCount(const QModelIndex &parent) const
{
    return parent.isValid() ? 0 : m_columns;
}

QVariant GridProxy::data(const QModelIndex &index, int role) const
{
    if (!index.isValid() || index.row() >= m_lines.size() || !m_source) {
        return {};
    }
    const Line &line = m_lines.at(index.row());
    const bool header = line.count == 0;
    const bool item = !header && index.column() < line.count;
    switch (role) {
    case KindRole:
        return header && index.column() == 0 ? QStringLiteral("header") : item ? m_itemKind : QStringLiteral("filler");
    case TitleRole:
        return header ? line.title : QString();
    case FlatIndexRole:
        return item ? line.first + index.column() : -1;
    default:
        return item ? m_source->data(m_source->index(line.first + index.column(), 0), role) : QVariant();
    }
}

QHash<int, QByteArray> GridProxy::roleNames() const
{
    QHash<int, QByteArray> names = m_source ? m_source->roleNames() : QHash<int, QByteArray>();
    names.insert(KindRole, "kind");
    names.insert(TitleRole, "title");
    names.insert(FlatIndexRole, "flatIndex");
    return names;
}

bool GridProxy::isHeaderRow(int row) const
{
    return row >= 0 && row < m_lines.size() && m_lines.at(row).count == 0;
}

int GridProxy::lineOfIndex(int flat) const
{
    // Lines are ordered by `first`; a heading shares it with the line below, so take the last match.
    int low = 0;
    int high = int(m_lines.size()) - 1;
    int found = -1;
    while (low <= high) {
        const int mid = (low + high) / 2;
        if (m_lines.at(mid).first <= flat) {
            found = mid;
            low = mid + 1;
        } else {
            high = mid - 1;
        }
    }
    if (found < 0 || flat >= m_lines.at(found).first + m_lines.at(found).count) {
        return -1;
    }
    return found;
}

int GridProxy::rowOfIndex(int flat) const
{
    return lineOfIndex(flat);
}

int GridProxy::moveVertically(int flat, int direction) const
{
    const int line = lineOfIndex(flat);
    if (line < 0) {
        return flat;
    }
    const int column = flat - m_lines.at(line).first;
    for (int next = line + direction; next >= 0 && next < m_lines.size(); next += direction) {
        const Line &target = m_lines.at(next);
        if (target.count > 0) {
            return target.first + qMin(column, target.count - 1);
        }
    }
    return flat;
}

QVariantList GridProxy::indicesInRect(qreal x0, qreal y0, qreal x1, qreal y1, qreal cellWidth, qreal cellHeight,
                                      qreal headerHeight) const
{
    QVariantList out;
    if (cellWidth <= 0 || cellHeight <= 0) {
        return out;
    }
    const int c0 = qMax(0, int(x0 / cellWidth));
    const int c1 = int(x1 / cellWidth);
    qreal top = 0;
    for (const Line &line : m_lines) {
        const qreal height = line.count == 0 ? headerHeight : cellHeight;
        if (top > y1) {
            break;
        }
        if (line.count > 0 && top + height >= y0) {
            for (int c = c0; c <= c1 && c < line.count; ++c) {
                out.append(line.first + c);
            }
        }
        top += height;
    }
    return out;
}
