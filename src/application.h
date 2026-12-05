// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
#pragma once

#include <QDBusAbstractAdaptor>
#include <QObject>
#include <QPointer>
#include <QTimer>
#include <functional>
#include <QStringList>

class QQmlComponent;
class QQmlEngine;
class QQuickWindow;

/*
 * One File Manager process per session, any number of windows.
 *
 * The first instance claims org.infinityx.filemanager on the session bus and serves
 * org.freedesktop.FileManager1 at /org/freedesktop/FileManager1. That is the
 * interface browsers, IDEs and portals call for "Show in folder"; it also lets
 * a second `infinityx-filemanager …` hand its arguments over and exit instead of starting a
 * whole new process with its own index, thumbnails and drive watchers.
 */
class Application : public QObject
{
    Q_OBJECT
public:
    explicit Application(QQmlEngine *engine, QObject *parent = nullptr);

    /// True when this process is the session's File Manager; false if one already runs.
    bool claimInstance();

    /// Sends the request to the running instance. Returns false if it fails.
    static bool forward(const QStringList &uris, bool select, bool properties);

    void showFolders(const QStringList &uris, const QString &startupId);
    void showItems(const QStringList &uris, const QString &startupId);
    void showItemProperties(const QStringList &uris, const QString &startupId);

    /// A new window at `folder` ("" = This PC), optionally selecting `select`.
    /// `restore` reopens the tabs the last window had (plain `infinityx-filemanager` launch only).
    void openWindow(const QString &folder, const QString &select = QString(), bool properties = false,
                    bool restore = false);

    /// A window outside openWindow() (a file-chooser dialog) is open / gone:
    /// keeps the idle timer from ending the process under it.
    void hold();
    void release();

    /// Asks the running instance to serve the file-chooser portal too.
    static bool forwardClaimPortal();
    /// What ClaimPortal runs in this process (set by main once the Portal exists).
    std::function<bool()> claimPortal;

    /// Builds the hidden spare window now (`--daemon`), instead of after the first open.
    void prepareSpare();

    /// With no window open for this long the process exits (D-Bus activation
    /// starts it again). 0 = leave as soon as the last window closes.
    void setIdleTimeout(int ms);

private:
    void useStartupId(const QString &startupId);
    void windowClosed();

    QQmlEngine *m_engine;
    QQmlComponent *m_component = nullptr;
    // Always one fully built, hidden window: opening a folder only shows it and
    // points it at the path, which takes milliseconds instead of a full build.
    QPointer<QQuickWindow> m_spare;
    QTimer m_idle;
    int m_open = 0;
};

/// File Manager's own requests between its processes.
class FileManagerAdaptor : public QDBusAbstractAdaptor
{
    Q_OBJECT
    Q_CLASSINFO("D-Bus Interface", "org.infinityx.filemanager")
public:
    explicit FileManagerAdaptor(Application *app);

public Q_SLOTS:
    /// `infinityx-filemanager --portal` (D-Bus activation of the portal name) lands here when a
    /// File Manager already runs: that process takes the name instead of a second one.
    bool ClaimPortal();

private:
    Application *m_app;
};

class FileManager1Adaptor : public QDBusAbstractAdaptor
{
    Q_OBJECT
    Q_CLASSINFO("D-Bus Interface", "org.freedesktop.FileManager1")
public:
    explicit FileManager1Adaptor(Application *app);

public Q_SLOTS:
    void ShowFolders(const QStringList &uriList, const QString &startUpId);
    void ShowItems(const QStringList &uriList, const QString &startUpId);
    void ShowItemProperties(const QStringList &uriList, const QString &startUpId);

private:
    Application *m_app;
};
