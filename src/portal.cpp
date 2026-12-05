// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
#include "portal.h"

#include <QScopeGuard>

#include <QGuiApplication>

#include <QDBusConnection>
#include <QDBusMetaType>
#include <QFileInfo>
#include <QJSValue>
#include <QQmlComponent>
#include <QQmlEngine>
#include <QQuickWindow>
#include <QTimer>
#include <QUrl>

namespace
{
const QString kService = QStringLiteral("org.freedesktop.impl.portal.desktop.infinityx-filemanager");
const QString kPath = QStringLiteral("/org/freedesktop/portal/desktop");

enum Response : uint { Success = 0, Cancelled = 1, Other = 2 };

// Paths come over D-Bus as NUL-terminated byte strings (ay).
QString bytesToPath(const QVariant &value)
{
    QByteArray bytes = value.toByteArray();
    while (bytes.endsWith('\0')) {
        bytes.chop(1);
    }
    return QFile::decodeName(bytes);
}

QString toUri(const QString &path)
{
    return path.startsWith(QLatin1Char('/')) ? QUrl::fromLocalFile(path).toString(QUrl::FullyEncoded)
                                             : QUrl(path).toString(QUrl::FullyEncoded);
}

// Arrays from a QML signal arrive as QJSValue wrapped in a QVariant.
QVariant plain(const QVariant &value)
{
    return value.metaType() == QMetaType::fromType<QJSValue>() ? value.value<QJSValue>().toVariant() : value;
}

QVariantMap filterToQml(const PortalFilter &filter)
{
    QStringList patterns;
    for (const PortalFilterRule &rule : filter.rules) {
        patterns << (rule.type == 1 ? QStringLiteral("mime:") + rule.pattern : rule.pattern);
    }
    return {{QStringLiteral("name"), filter.name}, {QStringLiteral("patterns"), patterns}};
}

bool sameFilter(const PortalFilter &a, const PortalFilter &b)
{
    if (a.name != b.name || a.rules.size() != b.rules.size()) {
        return false;
    }
    for (int i = 0; i < a.rules.size(); ++i) {
        if (a.rules[i].type != b.rules[i].type || a.rules[i].pattern != b.rules[i].pattern) {
            return false;
        }
    }
    return true;
}
}

// --- marshalling -----------------------------------------------------------

QDBusArgument &operator<<(QDBusArgument &arg, const PortalFilterRule &r)
{
    arg.beginStructure();
    arg << r.type << r.pattern;
    arg.endStructure();
    return arg;
}
const QDBusArgument &operator>>(const QDBusArgument &arg, PortalFilterRule &r)
{
    arg.beginStructure();
    arg >> r.type >> r.pattern;
    arg.endStructure();
    return arg;
}
QDBusArgument &operator<<(QDBusArgument &arg, const PortalFilter &f)
{
    arg.beginStructure();
    arg << f.name << f.rules;
    arg.endStructure();
    return arg;
}
const QDBusArgument &operator>>(const QDBusArgument &arg, PortalFilter &f)
{
    arg.beginStructure();
    arg >> f.name >> f.rules;
    arg.endStructure();
    return arg;
}
QDBusArgument &operator<<(QDBusArgument &arg, const PortalChoiceOption &o)
{
    arg.beginStructure();
    arg << o.id << o.label;
    arg.endStructure();
    return arg;
}
const QDBusArgument &operator>>(const QDBusArgument &arg, PortalChoiceOption &o)
{
    arg.beginStructure();
    arg >> o.id >> o.label;
    arg.endStructure();
    return arg;
}
QDBusArgument &operator<<(QDBusArgument &arg, const PortalChoice &c)
{
    arg.beginStructure();
    arg << c.id << c.label << c.options << c.initial;
    arg.endStructure();
    return arg;
}
const QDBusArgument &operator>>(const QDBusArgument &arg, PortalChoice &c)
{
    arg.beginStructure();
    arg >> c.id >> c.label >> c.options >> c.initial;
    arg.endStructure();
    return arg;
}
QDBusArgument &operator<<(QDBusArgument &arg, const PortalChoiceValue &v)
{
    arg.beginStructure();
    arg << v.id << v.value;
    arg.endStructure();
    return arg;
}
const QDBusArgument &operator>>(const QDBusArgument &arg, PortalChoiceValue &v)
{
    arg.beginStructure();
    arg >> v.id >> v.value;
    arg.endStructure();
    return arg;
}

// --- Portal ----------------------------------------------------------------

Portal::Portal(QQmlEngine *engine, QObject *parent)
    : QObject(parent)
    , m_engine(engine)
{
    qDBusRegisterMetaType<PortalFilterRule>();
    qDBusRegisterMetaType<QList<PortalFilterRule>>();
    qDBusRegisterMetaType<PortalFilter>();
    qDBusRegisterMetaType<QList<PortalFilter>>();
    qDBusRegisterMetaType<PortalChoiceOption>();
    qDBusRegisterMetaType<QList<PortalChoiceOption>>();
    qDBusRegisterMetaType<PortalChoice>();
    qDBusRegisterMetaType<QList<PortalChoice>>();
    qDBusRegisterMetaType<PortalChoiceValue>();
    qDBusRegisterMetaType<QList<PortalChoiceValue>>();
}

bool Portal::claim()
{
    QDBusConnection bus = QDBusConnection::sessionBus();
    if (m_claimed) {
        return true;
    }
    if (!m_exported) {
        new FileChooserAdaptor(this);
        if (!bus.registerObject(kPath, this)) {
            return false;
        }
        m_exported = true;
    }
    m_claimed = bus.registerService(kService);
    return m_claimed;
}

void Portal::start(Kind kind, const QDBusObjectPath &handle, const QString &title, const QVariantMap &options,
                   const QDBusMessage &message)
{
    message.setDelayedReply(true);
    QDBusConnection bus = QDBusConnection::sessionBus();

    // --- what the application asked for --------------------------------
    QList<PortalFilter> filters;
    if (options.contains(QStringLiteral("filters"))) {
        filters = qdbus_cast<QList<PortalFilter>>(options.value(QStringLiteral("filters")));
    }
    int filterIndex = -1;
    if (options.contains(QStringLiteral("current_filter"))) {
        const auto current = qdbus_cast<PortalFilter>(options.value(QStringLiteral("current_filter")));
        for (int i = 0; i < filters.size(); ++i) {
            if (sameFilter(filters[i], current)) {
                filterIndex = i;
                break;
            }
        }
        if (filterIndex < 0) {
            // Allowed by the spec: a current filter that is not in the list.
            filters.prepend(current);
            filterIndex = 0;
        }
    }
    QVariantList qmlFilters;
    for (const PortalFilter &f : std::as_const(filters)) {
        qmlFilters << filterToQml(f);
    }

    QList<PortalChoice> choices;
    if (options.contains(QStringLiteral("choices"))) {
        choices = qdbus_cast<QList<PortalChoice>>(options.value(QStringLiteral("choices")));
    }
    QVariantList qmlChoices;
    for (const PortalChoice &c : std::as_const(choices)) {
        QVariantList opts;
        for (const PortalChoiceOption &o : c.options) {
            opts << QVariantMap{{QStringLiteral("id"), o.id}, {QStringLiteral("label"), o.label}};
        }
        qmlChoices << QVariantMap{{QStringLiteral("id"), c.id},
                                  {QStringLiteral("label"), c.label},
                                  {QStringLiteral("options"), opts},
                                  {QStringLiteral("value"), c.initial}};
    }

    QString folder = bytesToPath(options.value(QStringLiteral("current_folder")));
    QString name = options.value(QStringLiteral("current_name")).toString();
    const QString currentFile = bytesToPath(options.value(QStringLiteral("current_file")));
    if (!currentFile.isEmpty()) {
        const QFileInfo info(currentFile);
        folder = info.absolutePath();
        name = info.fileName();
    }
    if (!folder.isEmpty() && !QFileInfo(folder).isDir()) {
        folder.clear();
    }
    QStringList saveNames;
    if (kind == Kind::SaveFiles) {
        const auto files = qdbus_cast<QList<QByteArray>>(options.value(QStringLiteral("files")));
        for (const QByteArray &f : files) {
            saveNames << bytesToPath(f);
        }
    }

    // --- the window ----------------------------------------------------
    // The dialogs share the file manager's process but keep their own app id
    // ("org.infinityx.filemanager.picker"), which the compositor reads when the window is created:
    // window rules can float them without touching the main windows.
    const QString appId = QGuiApplication::desktopFileName();
    QGuiApplication::setDesktopFileName(QStringLiteral("org.infinityx.filemanager.picker"));
    const auto restoreAppId = qScopeGuard([&appId]() { QGuiApplication::setDesktopFileName(appId); });

    QQmlComponent component(m_engine, "FileManager", "Picker");
    QObject *object = component.createWithInitialProperties({
        {QStringLiteral("mode"), kind == Kind::Open ? QStringLiteral("open")
                                 : kind == Kind::Save ? QStringLiteral("save")
                                                      : QStringLiteral("saveFiles")},
        {QStringLiteral("dialogTitle"), title},
        {QStringLiteral("acceptLabel"), options.value(QStringLiteral("accept_label")).toString()},
        {QStringLiteral("multiple"), options.value(QStringLiteral("multiple")).toBool()},
        {QStringLiteral("directory"), options.value(QStringLiteral("directory")).toBool()},
        {QStringLiteral("filters"), qmlFilters},
        {QStringLiteral("filterIndex"), filterIndex},
        {QStringLiteral("choices"), qmlChoices},
        {QStringLiteral("startFolder"), folder},
        {QStringLiteral("startName"), name},
    });
    auto *window = qobject_cast<QQuickWindow *>(object);
    if (!window) {
        qWarning().noquote() << component.errorString();
        delete object;
        bus.send(message.createReply(QVariantList{uint(Other), QVariantMap()}));
        return;
    }

    auto *request = new PortalRequest(window);
    bus.registerObject(handle.path(), request, QDBusConnection::ExportAllSlots);
    connect(request, &PortalRequest::closeRequested, window, &QWindow::close);

    connect(window, SIGNAL(done(bool, QVariant, int, QVariant)), this, SLOT(deliver(bool, QVariant, int, QVariant)));
    // The connection above only routes; the per-request state rides on the window.
    window->setProperty("_message", QVariant::fromValue(message));
    window->setProperty("_handle", handle.path());
    window->setProperty("_filters", QVariant::fromValue(filters));
    window->setProperty("_saveNames", saveNames);

    if (dialogOpened) {
        dialogOpened();
    }
    connect(window, &QWindow::visibleChanged, window, [this, window](bool visible) {
        if (!visible) {
            window->deleteLater();
            if (dialogClosed) {
                dialogClosed();
            }
        }
    });
    window->requestActivate();

    const QString shot = qEnvironmentVariable("IXFM_SNAPSHOT");
    if (!shot.isEmpty()) {
        const int delay = qEnvironmentVariableIntValue("IXFM_SNAPSHOT_DELAY");
        QTimer::singleShot(delay > 0 ? delay : 2500, window, [window, shot]() {
            window->grabWindow().save(shot);
        });
    }
}

void Portal::deliver(bool accepted, const QVariant &pathsValue, int filterIndex, const QVariant &choiceValues)
{
    QObject *window = sender();
    const auto message = window->property("_message").value<QDBusMessage>();
    const QString handle = window->property("_handle").toString();
    const auto filters = window->property("_filters").value<QList<PortalFilter>>();
    const QStringList saveNames = window->property("_saveNames").toStringList();

    QDBusConnection bus = QDBusConnection::sessionBus();
    bus.unregisterObject(handle);

    QVariantMap results;
    if (accepted) {
        const QStringList paths = plain(pathsValue).toStringList();
        QStringList uris;
        if (!saveNames.isEmpty() && paths.size() == 1) {
            // SaveFiles: the user picked a folder; every file goes in it.
            for (const QString &n : saveNames) {
                uris << toUri(paths.first() + QLatin1Char('/') + n);
            }
        } else {
            for (const QString &p : paths) {
                uris << toUri(p);
            }
        }
        results.insert(QStringLiteral("uris"), uris);

        QList<PortalChoiceValue> values;
        for (const QVariant &pair : plain(choiceValues).toList()) {
            const QVariantList p = plain(pair).toList();
            if (p.size() == 2) {
                values << PortalChoiceValue{p[0].toString(), p[1].toString()};
            }
        }
        if (!values.isEmpty()) {
            results.insert(QStringLiteral("choices"), QVariant::fromValue(values));
        }
        if (filterIndex >= 0 && filterIndex < filters.size()) {
            results.insert(QStringLiteral("current_filter"), QVariant::fromValue(filters[filterIndex]));
        }
    }
    bus.send(message.createReply(QVariantList{uint(accepted ? Success : Cancelled), results}));
}

// --- D-Bus faces -----------------------------------------------------------

FileChooserAdaptor::FileChooserAdaptor(Portal *portal)
    : QDBusAbstractAdaptor(portal)
    , m_portal(portal)
{
}

uint FileChooserAdaptor::OpenFile(const QDBusObjectPath &handle, const QString &, const QString &,
                                  const QString &title, const QVariantMap &options, const QDBusMessage &message,
                                  QVariantMap &)
{
    m_portal->start(Portal::Kind::Open, handle, title, options, message);
    return 0;
}

uint FileChooserAdaptor::SaveFile(const QDBusObjectPath &handle, const QString &, const QString &,
                                  const QString &title, const QVariantMap &options, const QDBusMessage &message,
                                  QVariantMap &)
{
    m_portal->start(Portal::Kind::Save, handle, title, options, message);
    return 0;
}

uint FileChooserAdaptor::SaveFiles(const QDBusObjectPath &handle, const QString &, const QString &,
                                   const QString &title, const QVariantMap &options, const QDBusMessage &message,
                                   QVariantMap &)
{
    m_portal->start(Portal::Kind::SaveFiles, handle, title, options, message);
    return 0;
}

void PortalRequest::Close()
{
    Q_EMIT closeRequested();
}
