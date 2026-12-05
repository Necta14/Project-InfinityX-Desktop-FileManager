// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
#pragma once

#include <QObject>
#include <QProcess>
#include <QQmlEngine>
#include <QStringList>

/*
 * Archive creation and extraction.
 *
 * 7z drives the 7z/zip/rar side because it is the only tool here that covers
 * encryption, header encryption, split volumes and solid compression; bsdtar
 * handles the tar family, where 7z would otherwise leave you with a half
 * extracted .tar to unpack a second time.
 *
 * Passwords are written to the child's stdin rather than passed as -p on the
 * command line, because a command line is world-readable through /proc for as
 * long as the process lives.
 */
class Archiver : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON

    Q_PROPERTY(bool busy READ busy NOTIFY busyChanged)
    Q_PROPERTY(int progress READ progress NOTIFY progressChanged)      // 0-100, -1 unknown
    Q_PROPERTY(QString currentFile READ currentFile NOTIFY progressChanged)
    Q_PROPERTY(QString operation READ operation NOTIFY busyChanged)
    /// What is being made or unpacked: "Report.zip", "Report/" — for the bubble.
    Q_PROPERTY(QString subject READ subject NOTIFY busyChanged)
    Q_PROPERTY(bool extracting READ extracting NOTIFY busyChanged)

public:
    enum Format {
        SevenZip,
        Zip,
        TarGz,
        TarXz,
        TarZst,
    };
    Q_ENUM(Format)

    explicit Archiver(QObject *parent = nullptr);
    ~Archiver() override;

    bool busy() const { return m_process != nullptr; }
    int progress() const { return m_progress; }
    QString currentFile() const { return m_currentFile; }
    QString operation() const { return m_operation; }
    QString subject() const { return m_subject; }
    bool extracting() const { return m_process != nullptr && m_extraction; }

    /// Default archive name for a selection, without an extension.
    Q_INVOKABLE QString suggestedName(const QStringList &paths) const;
    Q_INVOKABLE QString extensionFor(Format format) const;
    /// True when this path looks like something we can unpack.
    Q_INVOKABLE bool isArchive(const QString &path) const;

    /*
     * level: 0 (store) to 9 (ultra).
     * password: empty for none. encryptNames hides the file list too (7z only).
     * volumeSize: e.g. "700m", empty for a single file (7z/zip only).
     */
    Q_INVOKABLE void compress(const QStringList &paths,
                              const QString &archivePath,
                              Format format,
                              int level,
                              const QString &password,
                              bool encryptNames,
                              const QString &volumeSize);

    /*
     * intoSubfolder puts the contents in a folder named after the archive,
     * which is what you want unless the archive already has a single root.
     */
    Q_INVOKABLE void extract(const QString &archivePath,
                             const QString &destination,
                             const QString &password,
                             bool intoSubfolder);

    Q_INVOKABLE void cancel();

Q_SIGNALS:
    void busyChanged();
    void progressChanged();
    void finished(const QString &resultPath, bool wasExtraction);
    void error(const QString &message);
    /// A started job that failed (not a refused request): goes to the bubble.
    void failed(const QString &title, const QString &message);

private:
    void run(const QString &program, const QStringList &arguments,
             const QString &workingDirectory, const QString &password,
             const QString &resultPath, bool extraction, const QString &label);
    void handleOutput();
    void cleanup();

    QProcess *m_process = nullptr;
    QString m_resultPath;
    QString m_currentFile;
    QString m_operation;
    QString m_subject;
    QString m_stderrTail;
    int m_progress = -1;
    bool m_extraction = false;
    bool m_cancelled = false;
    static void discardPartial(const QString &result, bool extraction, bool owns);
    // Whether the result (new archive, or the fresh "name/" folder an
    // extraction made) is ours to delete if the job is cancelled or fails.
    bool m_ownsResult = false;
    bool m_nextOwnsResult = false;
};
