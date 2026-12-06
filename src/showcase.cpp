// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
#include "showcase.h"

#include <QByteArray>
#include <QDir>
#include <QFile>
#include <QJsonDocument>
#include <QJsonObject>

namespace
{
bool s_enabled = false;

// $XDG_xxx_HOME, or its default under the home folder.
QByteArray xdgDir(const char *variable, const char *fallback)
{
    const QByteArray value = qgetenv(variable);
    return value.isEmpty() ? qgetenv("HOME") + fallback : value;
}
}

QString Showcase::configFolder()
{
    return QString::fromLocal8Bit(xdgDir("XDG_CONFIG_HOME", "/.config")) + QStringLiteral("/infinityx");
}

bool Showcase::requested(bool whenUnreadable)
{
    const QByteArray env = qgetenv("IXFM_SHOWCASE");
    if (!env.isEmpty()) {
        return env != "0";
    }
    QFile f(configFolder() + QStringLiteral("/config.json"));
    if (!f.exists()) {
        return false; // no desktop configuration: the File Manager on its own
    }
    if (!f.open(QIODevice::ReadOnly)) {
        return whenUnreadable;
    }
    QJsonParseError error;
    const QJsonDocument doc = QJsonDocument::fromJson(f.readAll(), &error);
    if (error.error != QJsonParseError::NoError) {
        return whenUnreadable;
    }
    return doc.object().value(QLatin1String("showcase")).toObject().value(QLatin1String("enable")).toBool();
}

void Showcase::enter()
{
    // Settings, data, caches and the desktop's palette stay where they are:
    // pin the XDG folders to the real home before HOME changes.
    const struct {
        const char *variable;
        const char *fallback;
    } pinned[] = {
        {"XDG_CONFIG_HOME", "/.config"},
        {"XDG_DATA_HOME", "/.local/share"},
        {"XDG_CACHE_HOME", "/.cache"},
        {"XDG_STATE_HOME", "/.local/state"},
    };
    for (const auto &p : pinned) {
        qputenv(p.variable, xdgDir(p.variable, p.fallback));
    }

    const QString home = QString::fromLocal8Bit(qgetenv("XDG_DATA_HOME")) + QStringLiteral("/infinityx/showcase/home");
    // The same names PlacesModel lists. tools/showcase-home.py fills them with sample files.
    for (const char *name : {"Desktop", "Documents", "Downloads", "Music", "Pictures", "Videos"}) {
        QDir().mkpath(home + QLatin1Char('/') + QLatin1String(name));
    }
    qputenv("HOME", home.toLocal8Bit());
    s_enabled = true;
}

bool Showcase::enabled()
{
    return s_enabled;
}

QString ShowcaseInfo::home() const
{
    return s_enabled ? QDir::homePath() : QString();
}
