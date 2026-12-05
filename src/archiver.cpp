// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
#include "archiver.h"
#include <QFile>
#include <QTimer>
#include <QPointer>

#include <QDir>
#include <QFileInfo>
#include <QRegularExpression>
#include <QStandardPaths>

namespace
{
// Extensions we offer to unpack. Kept explicit rather than probing by content,
// so the context menu can decide instantly without touching the disk.
const QStringList &archiveSuffixes()
{
    static const QStringList list = {
        QStringLiteral("7z"),   QStringLiteral("zip"),  QStringLiteral("rar"),
        QStringLiteral("tar"),  QStringLiteral("gz"),   QStringLiteral("bz2"),
        QStringLiteral("xz"),   QStringLiteral("zst"),  QStringLiteral("tgz"),
        QStringLiteral("txz"),  QStringLiteral("tbz"),  QStringLiteral("cab"),
        QStringLiteral("iso"),  QStringLiteral("deb"),  QStringLiteral("rpm"),
        QStringLiteral("lzma"), QStringLiteral("lz4"),  QStringLiteral("jar"),
    };
    return list;
}

bool isTarFamily(const QString &path)
{
    const QString lower = path.toLower();
    return lower.endsWith(QLatin1String(".tar")) || lower.endsWith(QLatin1String(".tar.gz"))
        || lower.endsWith(QLatin1String(".tar.xz")) || lower.endsWith(QLatin1String(".tar.bz2"))
        || lower.endsWith(QLatin1String(".tar.zst")) || lower.endsWith(QLatin1String(".tgz"))
        || lower.endsWith(QLatin1String(".txz")) || lower.endsWith(QLatin1String(".tbz"));
}
}

Archiver::Archiver(QObject *parent)
    : QObject(parent)
{
}

Archiver::~Archiver()
{
    if (m_process) {
        m_process->kill();
        m_process->waitForFinished(2000);
    }
}

QString Archiver::extensionFor(Format format) const
{
    switch (format) {
    case Zip:
        return QStringLiteral(".zip");
    case TarGz:
        return QStringLiteral(".tar.gz");
    case TarXz:
        return QStringLiteral(".tar.xz");
    case TarZst:
        return QStringLiteral(".tar.zst");
    case SevenZip:
    default:
        return QStringLiteral(".7z");
    }
}

QString Archiver::suggestedName(const QStringList &paths) const
{
    if (paths.isEmpty()) {
        return QStringLiteral("archive");
    }
    if (paths.size() == 1) {
        const QFileInfo info(paths.first());
        // Strip only the last suffix, so "notes.tar" becomes "notes" but
        // "report.final.docx" keeps the part that carries meaning.
        return info.isDir() ? info.fileName() : info.completeBaseName();
    }
    // Several items: name the archive after the folder holding them.
    const QFileInfo info(paths.first());
    const QString parent = QFileInfo(info.absolutePath()).fileName();
    return parent.isEmpty() ? QStringLiteral("archive") : parent;
}

bool Archiver::isArchive(const QString &path) const
{
    const QFileInfo info(path);
    if (info.isDir()) {
        return false;
    }
    return archiveSuffixes().contains(info.suffix().toLower());
}

void Archiver::compress(const QStringList &paths, const QString &archivePath, Format format,
                        int level, const QString &password, bool encryptNames,
                        const QString &volumeSize)
{
    if (paths.isEmpty()) {
        Q_EMIT error(tr("Nothing selected to compress."));
        return;
    }
    if (m_process) {
        Q_EMIT error(tr("Another archive operation is still running."));
        return;
    }

    const QFileInfo target(archivePath);
    const QString workDir = QFileInfo(paths.first()).absolutePath();

    // 7z appends to an existing archive instead of replacing it, which quietly
    // produces a file holding both the old and new contents.
    if (target.exists()) {
        Q_EMIT error(tr("“%1” already exists.").arg(target.fileName()));
        return;
    }

    QStringList names;
    names.reserve(paths.size());
    for (const QString &p : paths) {
        names.append(QFileInfo(p).fileName());
    }

    const bool tar = (format == TarGz || format == TarXz || format == TarZst);

    if (tar) {
        if (!password.isEmpty()) {
            // tar has no encryption; silently dropping the password would be
            // far worse than refusing.
            Q_EMIT error(tr("Tar archives cannot be password protected. Choose 7z or zip."));
            return;
        }
        QStringList args{QStringLiteral("-c"), QStringLiteral("-a"),
                         QStringLiteral("-f"), archivePath, QStringLiteral("--")};
        args += names;
        m_nextOwnsResult = true;
        run(QStringLiteral("bsdtar"), args, workDir, QString(), archivePath, false,
            tr("Compressing"));
        return;
    }

    QStringList args{
        QStringLiteral("a"),
        format == Zip ? QStringLiteral("-tzip") : QStringLiteral("-t7z"),
        QStringLiteral("-mx=%1").arg(qBound(0, level, 9)),
        QStringLiteral("-bsp1"), // progress on stdout
        QStringLiteral("-y"),
    };

    if (!password.isEmpty()) {
        args << QStringLiteral("-p"); // value supplied on stdin
        if (encryptNames && format == SevenZip) {
            args << QStringLiteral("-mhe=on");
        }
    }
    if (!volumeSize.isEmpty()) {
        args << QStringLiteral("-v%1").arg(volumeSize);
    }

    args << QStringLiteral("--") << archivePath;
    args += names;

    m_nextOwnsResult = true;
    run(QStringLiteral("7z"), args, workDir, password, archivePath, false, tr("Compressing"));
}

void Archiver::extract(const QString &archivePath, const QString &destination,
                       const QString &password, bool intoSubfolder)
{
    if (m_process) {
        Q_EMIT error(tr("Another archive operation is still running."));
        return;
    }
    if (!QFileInfo::exists(archivePath)) {
        Q_EMIT error(tr("The archive no longer exists."));
        return;
    }

    QString outDir = destination;
    if (intoSubfolder) {
        QString base = QFileInfo(archivePath).fileName();
        // Peel the extension; peel a second time only for the tar family, so
        // "src.tar.gz" unpacks into "src" but "firmware-1.2.3.zip" keeps its
        // full "firmware-1.2.3" instead of losing the ".3" too.
        int dot = base.lastIndexOf(QLatin1Char('.'));
        if (dot > 0) {
            base.truncate(dot);
        }
        if (base.endsWith(QLatin1String(".tar"), Qt::CaseInsensitive)) {
            base.chop(4);
        }
        outDir = destination + QLatin1Char('/') + base;

        // Both extractors overwrite colliding files without asking, so never
        // extract into a directory that already has contents — "Report.zip"
        // must not clobber the edited "Report/" sitting next to it.
        if (QFileInfo::exists(outDir)) {
            QString candidate;
            for (int i = 2; i < 1000; ++i) {
                candidate = QStringLiteral("%1 (%2)").arg(outDir).arg(i);
                if (!QFileInfo::exists(candidate)) {
                    break;
                }
            }
            outDir = candidate;
        }
    }

    if (!QDir().mkpath(outDir)) {
        Q_EMIT error(tr("Could not create the destination folder."));
        return;
    }
    // Only a subfolder made just now may be removed on failure — never the
    // destination the user pointed at.
    m_nextOwnsResult = intoSubfolder;

    if (isTarFamily(archivePath)) {
        const QStringList args{QStringLiteral("-x"), QStringLiteral("-f"), archivePath,
                               QStringLiteral("-C"), outDir};
        run(QStringLiteral("bsdtar"), args, destination, QString(), outDir, true,
            tr("Extracting"));
        return;
    }

    QStringList args{
        QStringLiteral("x"),
        archivePath,
        QStringLiteral("-o%1").arg(outDir),
        QStringLiteral("-bsp1"),
        QStringLiteral("-y"),
    };
    // Always pass -p: without it an encrypted archive makes 7z block on a
    // terminal prompt that no one can answer, and the job hangs forever.
    args << QStringLiteral("-p");

    run(QStringLiteral("7z"), args, destination, password, outDir, true, tr("Extracting"));
}

void Archiver::run(const QString &program, const QStringList &arguments,
                   const QString &workingDirectory, const QString &password,
                   const QString &resultPath, bool extraction, const QString &label)
{
    if (QStandardPaths::findExecutable(program).isEmpty()) {
        Q_EMIT error(tr("“%1” is not installed.").arg(program));
        return;
    }

    m_process = new QProcess(this);
    m_resultPath = resultPath;
    m_extraction = extraction;
    m_ownsResult = m_nextOwnsResult;
    m_nextOwnsResult = false;
    m_operation = label;
    m_subject = QFileInfo(resultPath).fileName();
    m_currentFile.clear();
    m_stderrTail.clear();
    m_progress = -1;
    m_cancelled = false;

    m_process->setWorkingDirectory(workingDirectory);
    m_process->setProcessChannelMode(QProcess::SeparateChannels);

    connect(m_process, &QProcess::readyReadStandardOutput, this, &Archiver::handleOutput);
    connect(m_process, &QProcess::readyReadStandardError, this, [this]() {
        m_stderrTail += QString::fromUtf8(m_process->readAllStandardError());
        if (m_stderrTail.size() > 4000) {
            m_stderrTail = m_stderrTail.right(4000);
        }
    });

    connect(m_process, &QProcess::finished, this, [this](int code, QProcess::ExitStatus status) {
        const bool cancelled = m_cancelled;
        const QString result = m_resultPath;
        const bool extraction = m_extraction;
        const bool owns = m_ownsResult;
        const QString title = m_operation + QStringLiteral(" ") + m_subject;
        const QString stderrTail = m_stderrTail.trimmed();
        cleanup();

        const bool unsuccessful = cancelled || status != QProcess::NormalExit || code != 0;
        if (unsuccessful) {
            discardPartial(result, extraction, owns);
        }
        if (cancelled) {
            return;
        }
        if (unsuccessful) {
            // 7z reports a bad password as a generic data error, so say what it
            // most likely means rather than echoing an opaque code.
            if (stderrTail.contains(QLatin1String("Wrong password"), Qt::CaseInsensitive)
                || stderrTail.contains(QLatin1String("Data Error"), Qt::CaseInsensitive)) {
                Q_EMIT failed(title, tr("Wrong password, or the archive is damaged."));
            } else {
                Q_EMIT failed(title, stderrTail.isEmpty()
                                         ? tr("The archive operation failed (code %1).").arg(code)
                                         : stderrTail.section(QLatin1Char('\n'), -1));
            }
            return;
        }
        Q_EMIT finished(result, extraction);
    });

    connect(m_process, &QProcess::errorOccurred, this, [this](QProcess::ProcessError kind) {
        // A crash also emits finished(CrashExit); reporting it here too showed
        // the user two error banners for one failure. Only FailedToStart never
        // reaches the finished handler.
        if (!m_process || kind != QProcess::FailedToStart) {
            return;
        }
        const QString message = m_process->errorString();
        cleanup();
        Q_EMIT error(message);
    });

    m_process->start(program, arguments);
    Q_EMIT busyChanged();

    // 7z asks for the password on its standard input; answering immediately
    // avoids the prompt ever being seen.
    if (!password.isEmpty()) {
        m_process->write(password.toUtf8() + '\n');
    }
    m_process->closeWriteChannel();
}

void Archiver::handleOutput()
{
    if (!m_process) {
        return;
    }
    const QString chunk = QString::fromUtf8(m_process->readAllStandardOutput());

    // -bsp1 rewrites one line in place using carriage returns, e.g. " 43% 12 - name".
    static const QRegularExpression percent(QStringLiteral("(\\d{1,3})%"));
    auto it = percent.globalMatch(chunk);
    int latest = -1;
    while (it.hasNext()) {
        latest = it.next().captured(1).toInt();
    }

    static const QRegularExpression fileLine(QStringLiteral("[%\\d]\\s+\\d*\\s*-\\s+(.+)$"));
    const auto fileMatch = fileLine.match(chunk.section(QLatin1Char('\r'), -1));

    bool changed = false;
    if (latest >= 0 && latest != m_progress) {
        m_progress = latest;
        changed = true;
    }
    if (fileMatch.hasMatch()) {
        const QString name = fileMatch.captured(1).trimmed();
        if (!name.isEmpty() && name != m_currentFile) {
            m_currentFile = name;
            changed = true;
        }
    }
    if (changed) {
        Q_EMIT progressChanged();
    }
}

void Archiver::cancel()
{
    if (!m_process) {
        return;
    }
    m_cancelled = true;
    m_process->terminate();
    // Escalate later instead of waitForFinished(), which froze the window for
    // up to 1.5 s; the finished handler does the cleanup either way.
    QTimer::singleShot(1500, m_process, [p = QPointer<QProcess>(m_process)]() {
        if (p && p->state() != QProcess::NotRunning) {
            p->kill();
        }
    });
}

void Archiver::discardPartial(const QString &result, bool extraction, bool owns)
{
    if (result.isEmpty()) {
        return;
    }
    if (extraction) {
        if (owns) {
            QDir(result).removeRecursively(); // half-filled "name/" we created
        } else {
            QDir().rmdir(result); // only succeeds when empty
        }
        return;
    }
    if (!owns) {
        return;
    }
    // A truncated archive would make the next attempt fail with "already
    // exists"; split jobs also leave name.001, name.002…
    QFile::remove(result);
    const QFileInfo fi(result);
    const QStringList parts = QDir(fi.absolutePath())
                                  .entryList({fi.fileName() + QStringLiteral(".[0-9][0-9][0-9]")}, QDir::Files);
    for (const QString &part : parts) {
        QFile::remove(fi.absolutePath() + QLatin1Char('/') + part);
    }
}

void Archiver::cleanup()
{
    if (m_process) {
        m_process->deleteLater();
        m_process = nullptr;
    }
    m_progress = -1;
    m_currentFile.clear();
    m_operation.clear();
    m_subject.clear();
    Q_EMIT progressChanged();
    Q_EMIT busyChanged();
}
