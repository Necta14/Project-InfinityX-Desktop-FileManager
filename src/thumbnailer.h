// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
#pragma once

#include <QIcon>
#include <QQuickAsyncImageProvider>
#include <QQuickImageProvider>
#include <QQuickImageResponse>
#include <QHash>
#include <QPointer>
#include <QSize>

class KJob;

/*
 * image://thumbnail/<path> — real content previews via KIO::PreviewJob, which
 * reuses the shared thumbnail cache the rest of the desktop already fills, so
 * a folder of photos browsed once in Dolphin renders instantly here.
 *
 * PreviewJob is event-loop driven and not thread-safe, while QML calls image
 * providers from its own loader thread, so every job is bounced onto the GUI
 * thread before it starts.
 */
class ThumbnailResponse : public QQuickImageResponse
{
    Q_OBJECT
public:
    QQuickTextureFactory *textureFactory() const override;
    QString errorString() const override { return m_error; }
    /// Called by QML (on its loader thread) when the image scrolled away.
    void cancel() override;

    class ThumbnailProvider *provider = nullptr;

    void succeed(const QImage &image);
    void fail(const QString &reason);

    /// Register a job connection so it can be torn down when we settle.
    void watch(const QMetaObject::Connection &connection);

private:
    /*
     * PreviewJob reports a preview and then a result, and a job with no usable
     * plugin reports only a result — so more than one handler will fire for the
     * same request. The engine destroys this response the moment finished() is
     * emitted, which makes any later handler a use-after-free (a plain "already
     * finished" bool does not help: reading it is itself the violation).
     *
     * So every connection is dropped before finished() goes out, guaranteeing
     * no second handler can ever run.
     */
    void settle();

    bool m_finished = false;
    QList<QMetaObject::Connection> m_connections;
    QImage m_image;
    QString m_error;
};

// QQmlImageProviderBase is itself a QObject, so inheriting QObject again here
// would make the base ambiguous.
class ThumbnailProvider : public QQuickAsyncImageProvider
{
    Q_OBJECT
public:
    QQuickImageResponse *requestImageResponse(const QString &id, const QSize &requestedSize) override;

    /// GUI thread only: stops the job serving `key` (a response address, used
    /// as an id and never dereferenced — the response may be gone already).
    void cancelJob(const void *key);

private:
    Q_INVOKABLE void startJob(ThumbnailResponse *response, const QString &path, const QSize &size);

    // Running jobs by the response they serve; touched only on the GUI thread.
    QHash<const void *, QPointer<KJob>> m_jobs;
};

/*
 * image://icon/<name> — freedesktop theme icons, so folders, drives and
 * mimetypes match whatever icon theme the desktop is set to.
 */
class IconProvider : public QQuickImageProvider
{
public:
    IconProvider();
    QPixmap requestPixmap(const QString &id, QSize *size, const QSize &requestedSize) override;
};

/*
 * image://sym/<name>?color=RRGGBB — the bundled Material Symbols, pre-tinted
 * and cached per (name, color, size). Lets QML draw icons as plain Images
 * instead of running a shader effect per instance.
 */
class SymbolProvider : public QQuickImageProvider
{
public:
    SymbolProvider();
    QPixmap requestPixmap(const QString &id, QSize *size, const QSize &requestedSize) override;
};
