// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
#include "theme.h"

#include <QDir>
#include <QIcon>
#include <QSettings>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QStandardPaths>

Theme::Theme(QObject *parent)
    : QObject(parent)
{
    // The state folder, not "~/.local/state": showcase mode moves the home folder.
    m_path = QStandardPaths::writableLocation(QStandardPaths::GenericStateLocation)
             + QStringLiteral("/quickshell/user/generated/colors.json");

    // matugen rewrites the palette by replacing the file, not by editing it in
    // place. That breaks an inotify watch on the file itself, so we also watch
    // the containing directory and re-arm the file watch after every reload.
    m_watcher.addPath(QFileInfo(m_path).absolutePath());

    m_debounce.setSingleShot(true);
    m_debounce.setInterval(60); // coalesce the write-then-rename burst
    connect(&m_debounce, &QTimer::timeout, this, &Theme::reload);

    auto queue = [this](const QString &changed) {
        if (changed == m_kdeglobalsPath) {
            m_iconDebounce.start();
        } else {
            m_debounce.start();
        }
    };
    connect(&m_watcher, &QFileSystemWatcher::fileChanged, this, queue);
    connect(&m_watcher, &QFileSystemWatcher::directoryChanged, this, queue);

    // The desktop icon theme lives in kdeglobals; watching it here lets every
    // file icon in the app follow a theme switch without a restart.
    m_kdeglobalsPath = QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation)
        + QStringLiteral("/kdeglobals");
    if (QFile::exists(m_kdeglobalsPath)) {
        m_watcher.addPath(m_kdeglobalsPath);
    }
    m_iconDebounce.setSingleShot(true);
    m_iconDebounce.setInterval(150); // config writers replace the file in bursts
    connect(&m_iconDebounce, &QTimer::timeout, this, &Theme::reloadIconTheme);

    reload();
}

void Theme::reloadIconTheme()
{
    // Re-arm: KConfig replaces the file, which drops the inotify watch.
    if (!m_watcher.files().contains(m_kdeglobalsPath) && QFile::exists(m_kdeglobalsPath)) {
        m_watcher.addPath(m_kdeglobalsPath);
    }

    QSettings kde(m_kdeglobalsPath, QSettings::IniFormat);
    const QString name = kde.value(QStringLiteral("Icons/Theme")).toString();
    if (!name.isEmpty() && name != QIcon::themeName()) {
        QIcon::setThemeName(name);
    }
    ++m_iconEpoch;
    Q_EMIT iconEpochChanged();
}

void Theme::reload()
{
    QFile f(m_path);
    if (f.open(QIODevice::ReadOnly)) {
        const QJsonDocument doc = QJsonDocument::fromJson(f.readAll());
        if (doc.isObject()) {
            m_colors = doc.object().toVariantMap();
        }
        f.close();
    }

    if (!m_watcher.files().contains(m_path) && QFile::exists(m_path)) {
        m_watcher.addPath(m_path);
    }

    // colors.json has no darkmode flag, so infer it from the background.
    const QColor bg = background();
    const bool dark = (0.2126 * bg.redF() + 0.7152 * bg.greenF() + 0.0722 * bg.blueF()) < 0.5;
    m_darkMode = dark;

    Q_EMIT changed();
}

QColor Theme::role(const char *key, const char *fallback) const
{
    const auto it = m_colors.constFind(QString::fromLatin1(key));
    if (it != m_colors.constEnd()) {
        const QColor c(it->toString());
        if (c.isValid()) {
            return c;
        }
    }
    return QColor(QString::fromLatin1(fallback));
}

QColor Theme::alpha(const QColor &c, qreal a) const
{
    QColor out = c;
    out.setAlphaF(std::clamp(a, 0.0, 1.0));
    return out;
}

QColor Theme::mix(const QColor &a, const QColor &b, qreal t) const
{
    t = std::clamp(t, 0.0, 1.0);
    return QColor::fromRgbF(a.redF() + (b.redF() - a.redF()) * t,
                            a.greenF() + (b.greenF() - a.greenF()) * t,
                            a.blueF() + (b.blueF() - a.blueF()) * t,
                            a.alphaF() + (b.alphaF() - a.alphaF()) * t);
}
