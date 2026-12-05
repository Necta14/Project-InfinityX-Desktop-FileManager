// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
#pragma once

#include <QObject>
#include <QPointer>
#include <QQmlEngine>
#include <QVariantList>

class KFileItemActions;
class QMenu;
class QAction;

/*
 * The actions other applications add to file context menus — Ark's
 * "Extract here", KDE Connect's "Send to phone", the thispc drive actions,
 * anything in share/kio/servicemenus plus KFileItemAction plugins.
 *
 * KFileItemActions only knows how to fill a QMenu, so it fills a hidden one
 * and the actions are handed to QML as plain data; triggering an entry fires
 * the real QAction, which runs exactly what Dolphin would run.
 */
class ServiceActions : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON

public:
    explicit ServiceActions(QObject *parent = nullptr);
    ~ServiceActions() override;

    /// [{ id, text, icon, group }] for the given paths/URLs; `group` is the
    /// submenu title the action sat in ("" for top level).
    Q_INVOKABLE QVariantList actionsFor(const QStringList &paths);
    Q_INVOKABLE void trigger(int id);

Q_SIGNALS:
    void error(const QString &message);

private:
    void collect(QMenu *menu, const QString &group, QVariantList &out);

    KFileItemActions *m_actions;
    QMenu *m_menu = nullptr;
    QList<QPointer<QAction>> m_flat;
};
