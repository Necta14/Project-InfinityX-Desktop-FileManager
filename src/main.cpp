// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
#include <QApplication>
#include <QLibraryInfo>
#include <QLocale>
#include <QTranslator>
#include <QDir>
#include <QFileInfo>
#include <QFileSystemWatcher>
#include <QUrl>
#include <QIcon>
#include <QProcess>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QFile>
#include <QSettings>
#include <QStandardPaths>
#include <QTimer>
#include <QQuickStyle>

#include "application.h"
#include "portal.h"
#include "showcase.h"
#include "thumbnailer.h"

namespace
{
/*
 * Qt has no icon theme of its own under a bare QGuiApplication, so we resolve
 * one the way the desktop actually configures it: the GTK/GNOME setting first
 * (what this system sets), then the KDE one, then a theme we know ships here.
 */
QString iconThemeFromKde()
{
    const QString kdeglobals =
        QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation)
        + QStringLiteral("/kdeglobals");
    QSettings kde(kdeglobals, QSettings::IniFormat);
    return kde.value(QStringLiteral("Icons/Theme")).toString();
}

/*
 * The GTK/GNOME setting is what this desktop sets, but asking gsettings used
 * to block startup for up to 400 ms. Start from the answer remembered from
 * last time and ask again in the background; a changed theme applies at once
 * and is remembered for the next start.
 */
QString resolveIconTheme()
{
    const QString cached = QSettings().value(QStringLiteral("iconTheme")).toString();
    if (!cached.isEmpty()) {
        return cached;
    }
    const QString kdeTheme = iconThemeFromKde();
    return kdeTheme.isEmpty() ? QStringLiteral("breeze") : kdeTheme;
}

void refreshIconThemeLater(QObject *parent)
{
    auto *gsettings = new QProcess(parent);
    QObject::connect(gsettings, &QProcess::finished, parent, [gsettings](int exitCode) {
        QString name = QString::fromUtf8(gsettings->readAllStandardOutput()).trimmed();
        name.remove(QLatin1Char('\''));
        gsettings->deleteLater();
        if (exitCode != 0 || name.isEmpty()) {
            return;
        }
        QSettings().setValue(QStringLiteral("iconTheme"), name);
        if (name != QIcon::themeName()) {
            QIcon::setThemeName(name);
        }
    });
    QObject::connect(gsettings, &QProcess::errorOccurred, gsettings, &QObject::deleteLater);
    gsettings->start(QStringLiteral("gsettings"),
                     {QStringLiteral("get"), QStringLiteral("org.gnome.desktop.interface"),
                      QStringLiteral("icon-theme")});
}
}

namespace
{
/*
 * Keeps the preferences (and the Dropzone tray) of people who used the program
 * under its earlier name: copied once, on the first start under the new names,
 * and only when nothing exists under the new names yet.
 */
void migrateOldSettings()
{
    // pre-rename settings
    const QString oldOrganisation = QStringLiteral("vela");
    const QString oldApplication = QStringLiteral("vela");

    const QSettings current;
    const QSettings old(QSettings::NativeFormat, QSettings::UserScope, oldOrganisation, oldApplication);
    if (!QFile::exists(current.fileName()) && QFile::exists(old.fileName())) {
        QDir().mkpath(QFileInfo(current.fileName()).absolutePath());
        QFile::copy(old.fileName(), current.fileName());
    }

    const QString dataRoot = QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation);
    const QString oldTray = dataRoot + QLatin1Char('/') + oldOrganisation + QLatin1Char('/') + oldApplication
                            + QStringLiteral("/dropzone.json");
    const QString newDir = QStandardPaths::writableLocation(QStandardPaths::AppDataLocation);
    const QString newTray = newDir + QStringLiteral("/dropzone.json");
    if (!QFile::exists(newTray) && QFile::exists(oldTray)) {
        QDir().mkpath(newDir);
        QFile::copy(oldTray, newTray);
    }
}

/*
 * Showcase mode keeps its own settings file: the pinned folders, the remembered
 * tabs and the Dropzone tray of the real home are personal too. Only the look of
 * the views is carried over, once.
 */
void seedShowcaseSettings()
{
    QSettings showcase;
    if (QFile::exists(showcase.fileName())) {
        return;
    }
    QSettings real(QSettings::NativeFormat, QSettings::UserScope, QCoreApplication::organizationName(),
                   QStringLiteral("filemanager"));
    real.beginGroup(QStringLiteral("view"));
    showcase.beginGroup(QStringLiteral("view"));
    const QStringList keys = real.allKeys();
    for (const QString &key : keys) {
        showcase.setValue(key, real.value(key));
    }
}
}

int main(int argc, char *argv[])
{
    // infinityx-filemanager [--select] [--properties] [--daemon] [path|url ...]
    //   --select      open each item's folder with the item selected
    //   --properties  open the item's Properties
    //   --daemon      start without a window (D-Bus activation)
    //   --standalone  no D-Bus: neither forwards nor serves (tests, snapshots)
    QStringList uris;
    bool select = false, properties = false, daemon = false, standalone = false;
    QStringList args;
    for (int i = 1; i < argc; ++i) {
        args << QString::fromLocal8Bit(argv[i]);
    }
    for (const QString &arg : args) {
        if (arg == QLatin1String("--select")) {
            select = true;
        } else if (arg == QLatin1String("--properties")) {
            properties = true;
        } else if (arg == QLatin1String("--daemon")) {
            daemon = true;
        } else if (arg == QLatin1String("--standalone")) {
            standalone = true;
        } else if (arg == QLatin1String("--test-copy") || arg == QLatin1String("--test-extract")
                   || arg == QLatin1String("--test-send-phone")
                   || arg == QLatin1String("--test-batch-rename")
                   || arg == QLatin1String("--test-new-folder")
                   || arg == QLatin1String("--test-dropzone")
                   || arg == QLatin1String("--test-open")) {
            // Development: Main.qml reads the next argument itself. Never
            // talks to a running File Manager, so it cannot open windows elsewhere.
            standalone = true;
            break;
        } else if (arg == QLatin1String("--new-window")) {
            // Every request opens a window already; accepted for Dolphin parity.
        } else if (!arg.startsWith(QLatin1Char('-'))) {
            // Relative paths resolve against the caller's directory: "infinityx-filemanager ."
            const QUrl url = QUrl::fromUserInput(arg, QDir::currentPath(), QUrl::AssumeLocalFile);
            uris << url.toString();
        }
    }

    const bool portalArg = args.contains(QStringLiteral("--portal"));
    // Development: IXFM_PICKER_TEST=open|save opens one dialog with no caller,
    // in a process of its own.
    const QString pickerTest = qEnvironmentVariable("IXFM_PICKER_TEST");
    if (!pickerTest.isEmpty()) {
        standalone = true;
    }
    // `infinityx-filemanager --portal` is how D-Bus starts the file-chooser portal. The dialogs
    // live in the file manager's process: hand the name to a running File Manager, or
    // become that File Manager (without a window) and serve both.
    if (portalArg) {
        daemon = true;
        if (!standalone) {
            QCoreApplication probe(argc, argv);
            if (Application::forwardClaimPortal()) {
                return 0;
            }
        }
    }

    // A second launch hands its request to the running File Manager and leaves. This is
    // the common case, so it happens before anything heavy: only a
    // QCoreApplication, no GUI, translations, icon theme or QML.
    if (!standalone && !portalArg && !daemon) {
        QCoreApplication probe(argc, argv);
        if (Application::forward(uris, select, properties)) {
            return 0;
        }
    }

    // Showcase mode moves the home folder, so it is decided before Qt reads it.
    // Tests and snapshots (--standalone) follow only the environment variable.
    if (standalone ? qgetenv("IXFM_SHOWCASE") == "1" : Showcase::requested()) {
        Showcase::enter();
    }

    QApplication app(argc, argv);

    QCoreApplication::setOrganizationName(QStringLiteral("infinityx"));
    QCoreApplication::setOrganizationDomain(QStringLiteral("infinityx.local"));
    QCoreApplication::setApplicationName(Showcase::enabled() ? QStringLiteral("filemanager-showcase")
                                                             : QStringLiteral("filemanager"));
    QCoreApplication::setApplicationVersion(QStringLiteral("0.1"));
    if (Showcase::enabled()) {
        seedShowcaseSettings();
    } else {
        migrateOldSettings();
    }
    // Wayland reads this to match the window to its .desktop entry. The
    // Open/Save dialogs get their own, so the compositor can float them.
    QGuiApplication::setDesktopFileName(QStringLiteral("org.infinityx.filemanager"));

    // The UI in the desktop's language (for example ro_RO), plus Qt's own strings
    // for the stock dialogs KIO shows (conflicts, Open With).
    QTranslator qtTranslator;
    if (qtTranslator.load(QLocale(), QStringLiteral("qtbase"), QStringLiteral("_"),
                          QLibraryInfo::path(QLibraryInfo::TranslationsPath))) {
        QCoreApplication::installTranslator(&qtTranslator);
    }
    QTranslator fileManagerTranslator;
    if (fileManagerTranslator.load(QLocale(), QStringLiteral("filemanager"), QStringLiteral("_"), QStringLiteral(":/i18n"))) {
        QCoreApplication::installTranslator(&fileManagerTranslator);
    }

    QIcon::setThemeName(resolveIconTheme());
    refreshIconThemeLater(&app);
    QGuiApplication::setWindowIcon(QIcon::fromTheme(QStringLiteral("org.infinityx.filemanager"), QIcon::fromTheme(QStringLiteral("system-file-manager"))));

    // Every control here is drawn from the matugen palette, so the built-in
    // styles must not repaint anything behind our back.
    QQuickStyle::setStyle(QStringLiteral("Basic"));


    QQmlApplicationEngine engine;
    engine.addImageProvider(QStringLiteral("thumbnail"), new ThumbnailProvider);
    engine.addImageProvider(QStringLiteral("icon"), new IconProvider);
    engine.addImageProvider(QStringLiteral("sym"), new SymbolProvider);

    // Windows come and go; the process stays warm and leaves through the idle
    // timer (tests and snapshots: with the last window).
    QGuiApplication::setQuitOnLastWindowClosed(false);
    Application fileManager(&engine);
    if (standalone) {
        fileManager.setIdleTimeout(0);
    } else if (qEnvironmentVariableIsSet("IXFM_IDLE_MS")) {
        fileManager.setIdleTimeout(qEnvironmentVariableIntValue("IXFM_IDLE_MS"));
    }
    // The Open/Save dialogs of other applications (file-chooser portal), served
    // from this same process: one warm engine, one set of models.
    Portal portal(&engine);
    portal.dialogOpened = [&fileManager]() { fileManager.hold(); };
    portal.dialogClosed = [&fileManager]() { fileManager.release(); };
    fileManager.claimPortal = [&portal]() { return portal.claim(); };

    if (!standalone && !fileManager.claimInstance()) {
        if (portalArg) {
            return Application::forwardClaimPortal() ? 0 : 1;
        }
        // Lost a race with another instance starting at the same moment.
        return Application::forward(uris, select, properties) ? 0 : 1;
    }

    if (!standalone) {
        // Fails quietly while an older, separate picker process still owns the name;
        // the next activation hands it over.
        portal.claim();
    }

    // The mode cannot change inside a running process. When the desktop's Showcase
    // switch flips, leave: the next request starts a File Manager in the new mode.
    QFileSystemWatcher showcaseWatcher;
    QTimer showcaseCheck;
    showcaseCheck.setSingleShot(true);
    showcaseCheck.setInterval(400);
    QObject::connect(&showcaseWatcher, &QFileSystemWatcher::directoryChanged, &showcaseCheck, qOverload<>(&QTimer::start));
    QObject::connect(&showcaseCheck, &QTimer::timeout, &app, []() {
        if (Showcase::requested(Showcase::enabled()) != Showcase::enabled()) {
            QCoreApplication::quit();
        }
    });
    if (!standalone && qEnvironmentVariableIsEmpty("IXFM_SHOWCASE") && QDir(Showcase::configFolder()).exists()) {
        showcaseWatcher.addPath(Showcase::configFolder());
    }
    if (!pickerTest.isEmpty()) {
        portal.start(pickerTest == QLatin1String("save") ? Portal::Kind::Save : Portal::Kind::Open,
                     QDBusObjectPath(QStringLiteral("/org/infinityx/filemanager/test")), QString(),
                     {{QStringLiteral("current_name"), QStringLiteral("video.mp4")}}, QDBusMessage());
        return app.exec();
    }

    const QString token = qEnvironmentVariable("XDG_ACTIVATION_TOKEN");
    if (properties) {
        fileManager.showItemProperties(uris, token);
    } else if (select) {
        fileManager.showItems(uris, token);
    } else if (!uris.isEmpty()) {
        fileManager.showFolders(uris, token);
    } else if (!daemon) {
        // Plain `infinityx-filemanager`: pick up where the last window left off.
        fileManager.openWindow(QString(), QString(), false, true);
    } else {
        fileManager.prepareSpare();
    }

    // Started by D-Bus with nothing to show yet: stay up until a request
    // opens a window, then quit with the last one as usual.
    return app.exec();
}
