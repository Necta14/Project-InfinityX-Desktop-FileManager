// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
#include "serviceactions.h"
#include "urlutil.h"

#include <KFileItem>
#include <KFileItemActions>
#include <KFileItemListProperties>

#include <QAction>
#include <QMenu>
#include <QUrl>

ServiceActions::ServiceActions(QObject *parent)
    : QObject(parent)
    , m_actions(new KFileItemActions(this))
{
    connect(m_actions, &KFileItemActions::error, this, &ServiceActions::error);
}

ServiceActions::~ServiceActions()
{
    delete m_menu;
}

QVariantList ServiceActions::actionsFor(const QStringList &paths)
{
    KFileItemList items;
    for (const QString &p : paths) {
        if (p.isEmpty()) {
            continue;
        }
        const QUrl url = isSchemeLocation(p) || p.startsWith(QLatin1String("file:")) ? QUrl(p)
                                                                                      : QUrl::fromLocalFile(p);
        // The MIME type is left for KFileItem to determine when the service
        // menus ask for it (their MimeType= lines are matched against it).
        items.append(KFileItem(url, QString(), KFileItem::Unknown));
    }

    // The previous menu owns the previous actions; QML ids index into m_flat.
    delete m_menu;
    m_menu = new QMenu;
    m_flat.clear();

    QVariantList out;
    if (items.isEmpty()) {
        return out;
    }
    m_actions->setItemListProperties(KFileItemListProperties(items));
    m_actions->addActionsTo(m_menu);
    collect(m_menu, QString(), out);
    return out;
}

void ServiceActions::collect(QMenu *menu, const QString &group, QVariantList &out)
{
    for (QAction *action : menu->actions()) {
        if (action->isSeparator() || !action->isVisible()) {
            continue;
        }
        if (QMenu *sub = action->menu()) {
            // Flatten one level of nesting into labelled groups; QML menus
            // built from data cannot nest arbitrarily without a recursive
            // component, and two levels is all real service menus use.
            collect(sub, group.isEmpty() ? action->text().remove(QLatin1Char('&')) : group, out);
            continue;
        }
        const QString text = action->text().remove(QLatin1Char('&')).trimmed();
        // Blank widget actions and "Loading…" placeholders (KDE Activities fills
        // its submenu asynchronously, which a snapshot never sees) are noise.
        if (text.isEmpty()
            || (!action->isEnabled() && (text.endsWith(QStringLiteral("…")) || text.endsWith(QStringLiteral("..."))))) {
            continue;
        }
        m_flat.append(action);
        out.append(QVariantMap{
            {QStringLiteral("id"), int(m_flat.size() - 1)},
            {QStringLiteral("text"), action->text().remove(QLatin1Char('&'))},
            {QStringLiteral("icon"), action->icon().name()},
            {QStringLiteral("group"), group},
            {QStringLiteral("enabled"), action->isEnabled()},
        });
    }
}

void ServiceActions::trigger(int id)
{
    if (id < 0 || id >= m_flat.size() || !m_flat.at(id)) {
        return;
    }
    m_flat.at(id)->trigger();
}
