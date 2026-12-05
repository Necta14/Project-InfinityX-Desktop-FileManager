// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
#include "thumbnailer.h"

#include <QPixmapCache>
#include <QSvgRenderer>

#include <QFileInfo>
#include <QPainter>
#include <QQuickTextureFactory>
#include <QUrl>

#include <KFileItem>
#include <KIO/PreviewJob>
#include <KJob>

// --- ThumbnailResponse -------------------------------------------------------

QQuickTextureFactory *ThumbnailResponse::textureFactory() const
{
    return QQuickTextureFactory::textureFactoryForImage(m_image);
}

void ThumbnailResponse::watch(const QMetaObject::Connection &connection)
{
    m_connections.append(connection);
}

void ThumbnailResponse::settle()
{
    for (const QMetaObject::Connection &c : std::as_const(m_connections)) {
        QObject::disconnect(c);
    }
    m_connections.clear();
}

void ThumbnailResponse::succeed(const QImage &image)
{
    if (m_finished) {
        return;
    }
    m_finished = true;
    m_image = image;
    settle();
    Q_EMIT finished(); // this object may be deleted from here on
}

void ThumbnailResponse::cancel()
{
    // Scrolling fast through a big folder used to leave a PreviewJob running
    // for every icon that flew past. Killing the job makes its result handler
    // fail() this response, which emits finished() as the engine expects.
    if (provider) {
        ThumbnailProvider *p = provider;
        const void *key = this;
        QMetaObject::invokeMethod(p, [p, key]() { p->cancelJob(key); }, Qt::QueuedConnection);
    }
}

void ThumbnailResponse::fail(const QString &reason)
{
    if (m_finished) {
        return;
    }
    m_finished = true;
    m_error = reason;
    settle();
    Q_EMIT finished(); // this object may be deleted from here on
}

// --- ThumbnailProvider -------------------------------------------------------

QQuickImageResponse *ThumbnailProvider::requestImageResponse(const QString &id, const QSize &requestedSize)
{
    auto *response = new ThumbnailResponse;
    response->provider = this;

    QSize size = requestedSize;
    if (!size.isValid() || size.isEmpty()) {
        size = QSize(256, 256);
    }

    // We are on QML's image loading thread here; PreviewJob must be created and
    // run on the thread that owns the event loop it depends on.
    QMetaObject::invokeMethod(this, [this, response, id, size]() { startJob(response, id, size); },
                              Qt::QueuedConnection);

    return response;
}

void ThumbnailProvider::startJob(ThumbnailResponse *response, const QString &path, const QSize &size)
{
    const QString localPath = QUrl::fromPercentEncoding(path.toUtf8());
    // The phone (ftp over adb forward) is as fast as a local disk for photos:
    // preview those too. Other remote locations stay without previews.
    const bool phone = localPath.startsWith(QLatin1String("ftp://phone:"))
                       && localPath.contains(QLatin1String("@127.0.0.1:"));
    QUrl url;
    if (phone) {
        url = QUrl(localPath);
    } else {
        const QFileInfo info(localPath);
        if (!info.exists() || !info.isFile()) {
            response->fail(QStringLiteral("no such file"));
            return;
        }
        url = QUrl::fromLocalFile(info.absoluteFilePath());
    }

    const KFileItem item(url);
    KIO::PreviewJob *job = KIO::filePreview(KFileItemList{item}, size);
    // Remote files have a size limit of 0 by default, i.e. no previews at all.
    job->setIgnoreMaximumSize(phone);
    job->setScaleType(KIO::PreviewJob::ScaledAndCached);

    // job is the connection context, not response: these lambdas must run on
    // this (the GUI) thread, because QPixmap may only be touched there.
    // Each connection is handed to the response so that whichever one fires
    // first can tear down the others before the response is destroyed.
    response->watch(QObject::connect(job, &KIO::PreviewJob::gotPreview, job,
                                     [response](const KFileItem &, const QPixmap &pixmap) {
                                         response->succeed(pixmap.toImage());
                                     }));

    response->watch(QObject::connect(job, &KIO::PreviewJob::failed, job,
                                     [response](const KFileItem &) {
                                         response->fail(QStringLiteral("no preview"));
                                     }));

    // A job that ends without either signal (cancelled, no plugin for this type)
    // would otherwise leave the response pending forever and stall its delegate.
    response->watch(QObject::connect(job, &KJob::result, job, [response](KJob *) {
        response->fail(QStringLiteral("no preview"));
    }));

    const void *key = response;
    m_jobs.insert(key, job);
    connect(job, &KJob::result, this, [this, key, job](KJob *) {
        // Only drop our own entry: the address may already serve a newer job.
        const auto it = m_jobs.constFind(key);
        if (it != m_jobs.constEnd() && it.value() == job) {
            m_jobs.remove(key);
        }
    });

    job->start();
}

void ThumbnailProvider::cancelJob(const void *key)
{
    const QPointer<KJob> job = m_jobs.take(key);
    if (job) {
        job->kill(KJob::EmitResult);
    }
}

// --- IconProvider ------------------------------------------------------------

IconProvider::IconProvider()
    : QQuickImageProvider(QQuickImageProvider::Pixmap)
{
}

QPixmap IconProvider::requestPixmap(const QString &id, QSize *size, const QSize &requestedSize)
{
    // The id may carry a cache-busting "?theme=..." suffix so QML can refresh
    // when the desktop icon theme changes; the query is not part of the name.
    QString name = id;
    const int query = name.indexOf(QLatin1Char('?'));
    if (query >= 0) {
        name.truncate(query);
    }

    const int edge = requestedSize.width() > 0 ? requestedSize.width() : 48;
    const QSize target(edge, edge);

    QIcon icon = QIcon::fromTheme(name);
    if (icon.isNull()) {
        // Icon names often arrive as "text-x-python"; walking back along the
        // dashes finds the generic family icon ("text-x", then "text").
        QString fallback = name;
        while (icon.isNull() && fallback.contains(QLatin1Char('-'))) {
            fallback = fallback.section(QLatin1Char('-'), 0, -2);
            icon = QIcon::fromTheme(fallback);
        }
    }
    if (icon.isNull()) {
        icon = QIcon::fromTheme(QStringLiteral("application-x-zerosize"));
    }

    QPixmap pixmap = icon.pixmap(target);
    if (pixmap.isNull()) {
        pixmap = QPixmap(target);
        pixmap.fill(Qt::transparent);
    }

    if (size) {
        *size = pixmap.size();
    }
    return pixmap;
}

// --- SymbolProvider ----------------------------------------------------------

SymbolProvider::SymbolProvider()
    : QQuickImageProvider(QQuickImageProvider::Pixmap)
{
}

QPixmap SymbolProvider::requestPixmap(const QString &id, QSize *size, const QSize &requestedSize)
{
    // id: "<name>?color=RRGGBB" (or AARRGGBB). One tinted render per
    // (name, color, size) is cached; the old approach — a MultiEffect shader
    // pass per icon instance — put a texture and an FBO behind every glyph on
    // screen and dominated scroll cost.
    QString name = id;
    QColor color(Qt::black);
    const int query = name.indexOf(QLatin1Char('?'));
    if (query >= 0) {
        const QString params = name.mid(query + 1);
        name.truncate(query);
        for (const QString &param : params.split(QLatin1Char('&'))) {
            if (param.startsWith(QLatin1String("color="))) {
                QColor parsed(QStringLiteral("#") + param.mid(6));
                if (parsed.isValid()) {
                    color = parsed;
                }
            }
        }
    }

    const int edge = requestedSize.width() > 0 ? requestedSize.width() : 40;
    const QString cacheKey = QStringLiteral("fmsym:%1:%2:%3")
                                 .arg(name, color.name(QColor::HexArgb))
                                 .arg(edge);

    QPixmap pixmap;
    if (QPixmapCache::find(cacheKey, &pixmap)) {
        if (size) {
            *size = pixmap.size();
        }
        return pixmap;
    }

    QSvgRenderer renderer(QStringLiteral(":/icons/material-symbols/%1.svg").arg(name));
    pixmap = QPixmap(edge, edge);
    pixmap.fill(Qt::transparent);
    if (renderer.isValid()) {
        QPainter painter(&pixmap);
        renderer.render(&painter, QRectF(0, 0, edge, edge));
        // Tint: keep the glyph's alpha, replace its color.
        painter.setCompositionMode(QPainter::CompositionMode_SourceIn);
        painter.fillRect(pixmap.rect(), color);
    }

    QPixmapCache::insert(cacheKey, pixmap);
    if (size) {
        *size = pixmap.size();
    }
    return pixmap;
}
