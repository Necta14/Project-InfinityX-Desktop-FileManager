// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
#include "application.h"

#include <QCoreApplication>
#include <QDBusConnection>
#include <QDBusConnectionInterface>
#include <QDBusMessage>
#include <QFileInfo>
#include <QQmlComponent>
#include <QQmlEngine>
#include <QQuickWindow>
#include <QTimer>
#include <QUrl>

namespace
{
const QString kService = QStringLiteral("org.infinityx.filemanager");
const QString kFileManagerService = QStringLiteral("org.freedesktop.FileManager1");
const QString kPath = QStringLiteral("/org/freedesktop/FileManager1");
const QString kInterface = QStringLiteral("org.freedesktop.FileManager1");

// What File Manager navigates: a local path, or the URL string for anything KIO lists.
QString locationOf(const QUrl &url)
{
    return url.isLocalFile() ? QFileInfo(url.toLocalFile()).absoluteFilePath() : url.toString();
}
}

Application::Application(QQmlEngine *engine, QObject *parent)
    : QObject(parent)
    , m_engine(engine)
{
    m_idle.setSingleShot(true);
    m_idle.setInterval(30 * 60 * 1000);
    connect(&m_idle, &QTimer::timeout, this, [this]() {
        if (m_open == 0) {
            QCoreApplication::quit();
        }
    });
    m_idle.start();
}

void Application::setIdleTimeout(int ms)
{
    m_idle.setInterval(qMax(0, ms));
    if (m_open == 0) {
        m_idle.start();
    }
}

void Application::prepareSpare()
{
    if (m_spare) {
        return;
    }
    if (!m_component) {
        m_component = new QQmlComponent(m_engine, "FileManager", "Main", this);
    }
    QObject *object = m_component->createWithInitialProperties({
        {QStringLiteral("visible"), false},
        {QStringLiteral("deferred"), true},
    });
    auto *window = qobject_cast<QQuickWindow *>(object);
    if (!window) {
        qWarning().noquote() << m_component->errorString();
        delete object;
        return;
    }
    QQmlEngine::setObjectOwnership(window, QQmlEngine::CppOwnership);
    m_spare = window;
}

void Application::hold()
{
    ++m_open;
    m_idle.stop();
}

void Application::release()
{
    windowClosed();
}

bool Application::forwardClaimPortal()
{
    QDBusMessage call = QDBusMessage::createMethodCall(kService, kPath, QStringLiteral("org.infinityx.filemanager"),
                                                       QStringLiteral("ClaimPortal"));
    call.setAutoStartService(false);
    const QString name = QStringLiteral("filemanager-forward");
    bool ok = false;
    {
        QDBusConnection bus = QDBusConnection::connectToBus(QDBusConnection::SessionBus, name);
        if (bus.isConnected()) {
            const QDBusMessage reply = bus.call(call, QDBus::Block, 5000);
            ok = reply.type() == QDBusMessage::ReplyMessage && reply.arguments().value(0).toBool();
        }
    }
    QDBusConnection::disconnectFromBus(name);
    return ok;
}

void Application::windowClosed()
{
    m_open = qMax(0, m_open - 1);
    if (m_open == 0) {
        m_idle.start();
    }
}

bool Application::claimInstance()
{
    QDBusConnection bus = QDBusConnection::sessionBus();
    if (!bus.isConnected()) {
        return true; // no session bus: just be a standalone process
    }
    if (!bus.registerService(kService)) {
        return false;
    }
    new FileManager1Adaptor(this);
    new FileManagerAdaptor(this);
    bus.registerObject(kPath, this);

    // Take over "Show in folder" from Dolphin. A file manager that owns the
    // name keeps it until it exits unless it allowed replacement; either way
    // the D-Bus activation file makes File Manager the one started when nobody owns it.
    bus.interface()->registerService(kFileManagerService, QDBusConnectionInterface::ReplaceExistingService,
                                     QDBusConnectionInterface::AllowReplacement);
    return true;
}

bool Application::forward(const QStringList &uris, bool select, bool properties)
{
    const QString method = properties ? QStringLiteral("ShowItemProperties")
                         : select     ? QStringLiteral("ShowItems")
                                      : QStringLiteral("ShowFolders");
    QDBusMessage call = QDBusMessage::createMethodCall(kService, kPath, kInterface, method);
    // Lets the compositor raise the new window (xdg-activation on Wayland).
    call << uris << qEnvironmentVariable("XDG_ACTIVATION_TOKEN");
    // No activation: when nobody runs, this process becomes the session's File Manager.
    call.setAutoStartService(false);
    // A private connection, closed before returning: the launcher path runs under
    // a short-lived QCoreApplication and must not leave the shared one behind.
    const QString name = QStringLiteral("filemanager-forward");
    bool ok = false;
    {
        QDBusConnection bus = QDBusConnection::connectToBus(QDBusConnection::SessionBus, name);
        ok = bus.isConnected() && bus.call(call, QDBus::Block, 5000).type() == QDBusMessage::ReplyMessage;
    }
    QDBusConnection::disconnectFromBus(name);
    return ok;
}

void Application::useStartupId(const QString &startupId)
{
    // Qt's Wayland backend reads the activation token from the environment
    // when a window is first shown; set it per request, not once per process.
    if (!startupId.isEmpty()) {
        qputenv("XDG_ACTIVATION_TOKEN", startupId.toUtf8());
    }
}

void Application::showFolders(const QStringList &uris, const QString &startupId)
{
    useStartupId(startupId);
    if (uris.isEmpty()) {
        openWindow(QString());
        return;
    }
    for (const QString &uri : uris) {
        const QUrl url = QUrl::fromUserInput(uri, QString(), QUrl::AssumeLocalFile);
        if (url.isLocalFile() && !QFileInfo(url.toLocalFile()).isDir()) {
            // A file passed as a "folder": open where it lives, with it selected.
            const QFileInfo info(url.toLocalFile());
            openWindow(info.absolutePath(), info.fileName());
        } else {
            openWindow(locationOf(url));
        }
    }
}

void Application::showItems(const QStringList &uris, const QString &startupId)
{
    useStartupId(startupId);
    // One window per containing folder, with the first item there selected —
    // "Show in folder" for a download is the common case: one item, one window.
    QStringList seenFolders;
    for (const QString &uri : uris) {
        const QUrl url = QUrl::fromUserInput(uri, QString(), QUrl::AssumeLocalFile);
        const QUrl parent = url.adjusted(QUrl::RemoveFilename | QUrl::StripTrailingSlash);
        const QString folder = locationOf(parent);
        if (seenFolders.contains(folder)) {
            continue;
        }
        seenFolders << folder;
        openWindow(folder, url.fileName());
    }
}

void Application::showItemProperties(const QStringList &uris, const QString &startupId)
{
    useStartupId(startupId);
    if (uris.isEmpty()) {
        return;
    }
    const QUrl url = QUrl::fromUserInput(uris.first(), QString(), QUrl::AssumeLocalFile);
    const QUrl parent = url.adjusted(QUrl::RemoveFilename | QUrl::StripTrailingSlash);
    openWindow(locationOf(parent), url.fileName(), true);
}

void Application::openWindow(const QString &folder, const QString &select, bool properties, bool restore)
{
    prepareSpare();
    QQuickWindow *window = m_spare;
    m_spare = nullptr;
    if (!window) {
        return;
    }
    QMetaObject::invokeMethod(window, "start", Q_ARG(QVariant, folder), Q_ARG(QVariant, select),
                              Q_ARG(QVariant, properties), Q_ARG(QVariant, restore));

    // Closing hides an ApplicationWindow; free it so long sessions with many
    // "Show in folder" windows do not pile up hidden ones. The process stays
    // for the next request and leaves through the idle timer.
    ++m_open;
    m_idle.stop();
    connect(window, &QWindow::visibleChanged, this, [this, window](bool visible) {
        if (!visible) {
            window->deleteLater();
            windowClosed();
        }
    });
    window->show();
    window->requestActivate();

    // Development aid, inert unless set: IXFM_SNAPSHOT=/path/shot.png saves
    // what the window looks like after IXFM_SNAPSHOT_DELAY ms (default 2500)
    // — with QT_QPA_PLATFORM=offscreen the UI can be checked without putting
    // a window on anyone's desktop.
    const QString shot = qEnvironmentVariable("IXFM_SNAPSHOT");
    if (!shot.isEmpty()) {
        const int delay = qEnvironmentVariableIntValue("IXFM_SNAPSHOT_DELAY");
        QTimer::singleShot(delay > 0 ? delay : 2500, window, [window, shot]() {
            window->grabWindow().save(shot);
        });
    }

    // The next spare, once this window has had its first frames.
    QTimer::singleShot(400, this, &Application::prepareSpare);
}

// --- D-Bus -----------------------------------------------------------------

FileManagerAdaptor::FileManagerAdaptor(Application *app)
    : QDBusAbstractAdaptor(app)
    , m_app(app)
{
}

bool FileManagerAdaptor::ClaimPortal()
{
    return m_app->claimPortal && m_app->claimPortal();
}

FileManager1Adaptor::FileManager1Adaptor(Application *app)
    : QDBusAbstractAdaptor(app)
    , m_app(app)
{
}

void FileManager1Adaptor::ShowFolders(const QStringList &uriList, const QString &startUpId)
{
    m_app->showFolders(uriList, startUpId);
}

void FileManager1Adaptor::ShowItems(const QStringList &uriList, const QString &startUpId)
{
    m_app->showItems(uriList, startUpId);
}

void FileManager1Adaptor::ShowItemProperties(const QStringList &uriList, const QString &startUpId)
{
    m_app->showItemProperties(uriList, startUpId);
}
