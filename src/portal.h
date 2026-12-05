// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
#pragma once

#include <QDBusAbstractAdaptor>
#include <QDBusArgument>
#include <QDBusMessage>
#include <QDBusObjectPath>
#include <QList>
#include <QObject>
#include <functional>
#include <QVariantMap>

class QQmlEngine;

/*
 * File Manager as the system's Open / Save dialog.
 *
 * `infinityx-filemanager --portal` serves org.freedesktop.impl.portal.FileChooser under the
 * bus name org.freedesktop.impl.portal.desktop.infinityx-filemanager; xdg-desktop-portal
 * routes every application's file dialog here once portals.conf says
 * `org.freedesktop.impl.portal.FileChooser=infinityx-filemanager`. Each request opens a
 * Picker window and the D-Bus reply is held back until the user answers.
 *
 * It is a separate process from the file manager on purpose: its windows
 * carry their own app id (org.infinityx.filemanager.picker) so the compositor can float and
 * centre them, and a dialog that hangs never takes the file manager with it.
 */

// (sa(us)) — a named file type: rules are (0, glob) or (1, mime type).
struct PortalFilterRule {
    uint type = 0;
    QString pattern;
};
struct PortalFilter {
    QString name;
    QList<PortalFilterRule> rules;
};
// (ssa(ss)s) — an extra control the application asks for.
struct PortalChoiceOption {
    QString id;
    QString label;
};
struct PortalChoice {
    QString id;
    QString label;
    QList<PortalChoiceOption> options;
    QString initial;
};
// (ss) — the value picked for one choice.
struct PortalChoiceValue {
    QString id;
    QString value;
};

Q_DECLARE_METATYPE(PortalFilterRule)
Q_DECLARE_METATYPE(PortalFilter)
Q_DECLARE_METATYPE(PortalChoiceOption)
Q_DECLARE_METATYPE(PortalChoice)
Q_DECLARE_METATYPE(PortalChoiceValue)

class Portal : public QObject
{
    Q_OBJECT
public:
    explicit Portal(QQmlEngine *engine, QObject *parent = nullptr);

    /// Claims the portal bus name. False if another File Manager portal already serves.
    bool claim();

    /// Called when a dialog opens / closes (the host keeps the process alive meanwhile).
    std::function<void()> dialogOpened;
    std::function<void()> dialogClosed;

    enum class Kind { Open, Save, SaveFiles };
    void start(Kind kind, const QDBusObjectPath &handle, const QString &title, const QVariantMap &options,
               const QDBusMessage &message);

private Q_SLOTS:
    // Picker.done → the held-back D-Bus reply.
    void deliver(bool accepted, const QVariant &paths, int filterIndex, const QVariant &choiceValues);

private:
    QQmlEngine *m_engine;
    bool m_exported = false;
    bool m_claimed = false;
};

class FileChooserAdaptor : public QDBusAbstractAdaptor
{
    Q_OBJECT
    Q_CLASSINFO("D-Bus Interface", "org.freedesktop.impl.portal.FileChooser")
public:
    explicit FileChooserAdaptor(Portal *portal);

public Q_SLOTS:
    // The return values are filled in by a delayed reply once the user answers.
    uint OpenFile(const QDBusObjectPath &handle, const QString &app_id, const QString &parent_window,
                  const QString &title, const QVariantMap &options, const QDBusMessage &message,
                  QVariantMap &results);
    uint SaveFile(const QDBusObjectPath &handle, const QString &app_id, const QString &parent_window,
                  const QString &title, const QVariantMap &options, const QDBusMessage &message,
                  QVariantMap &results);
    uint SaveFiles(const QDBusObjectPath &handle, const QString &app_id, const QString &parent_window,
                   const QString &title, const QVariantMap &options, const QDBusMessage &message,
                   QVariantMap &results);

private:
    Portal *m_portal;
};

// org.freedesktop.impl.portal.Request at the request's handle: the calling
// application may withdraw its dialog (Close), which dismisses ours.
class PortalRequest : public QObject
{
    Q_OBJECT
    Q_CLASSINFO("D-Bus Interface", "org.freedesktop.impl.portal.Request")
public:
    using QObject::QObject;

public Q_SLOTS:
    void Close();

Q_SIGNALS:
    void closeRequested();
};
