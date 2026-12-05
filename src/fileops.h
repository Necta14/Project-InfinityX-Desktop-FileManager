// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
#pragma once

#include <QElapsedTimer>
#include <QList>
#include <QObject>
#include <QPair>
#include <QSet>
#include <QQmlEngine>
#include <QStringList>
#include <QVariantList>
#include <QVariantMap>

/*
 * Clipboard and file operations, all through KIO so they behave the same way
 * Dolphin and every other KIO app does: a cut/copy here can be pasted in
 * another file manager and vice versa.
 *
 * Name conflicts go through KIO's standard rename/overwrite/skip dialog, and
 * copy/move/rename/mkdir are recorded with FileUndoManager so Ctrl+Z works.
 */
class FileOps : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON

    Q_PROPERTY(bool canPaste READ canPaste NOTIFY clipboardChanged)
    Q_PROPERTY(int clipboardCount READ clipboardCount NOTIFY clipboardChanged)
    Q_PROPERTY(bool clipboardIsCut READ clipboardIsCut NOTIFY clipboardChanged)

    Q_PROPERTY(bool transferActive READ transferActive NOTIFY transferChanged)
    Q_PROPERTY(int transferPercent READ transferPercent NOTIFY transferChanged)
    Q_PROPERTY(QString transferText READ transferText NOTIFY transferChanged)
    /// Every copy/move, running or just finished, for the progress bubble:
    /// [{ id, move, text, destination, current, percent, processed, total,
    ///    speed, done }] — bytes and bytes/s.
    Q_PROPERTY(QVariantList transfers READ transfers NOTIFY transferChanged)
    Q_PROPERTY(bool canUndo READ canUndo NOTIFY undoChanged)
    Q_PROPERTY(QString undoText READ undoText NOTIFY undoChanged)

public:
    explicit FileOps(QObject *parent = nullptr);

    bool canPaste() const;
    int clipboardCount() const;
    bool clipboardIsCut() const;

    bool transferActive() const;
    QVariantList transfers() const;
    /// Cancels one transfer (the bubble's per-row ✕).
    Q_INVOKABLE void cancelTransferId(int id);
    int transferPercent() const;
    QString transferText() const;
    Q_INVOKABLE void cancelTransfer();

    bool canUndo() const;
    QString undoText() const;
    Q_INVOKABLE void undo();

    Q_INVOKABLE void copyToClipboard(const QStringList &paths);
    Q_INVOKABLE void cutToClipboard(const QStringList &paths);
    Q_INVOKABLE void paste(const QString &destinationFolder);

    Q_INVOKABLE void rename(const QString &path, const QString &newName);

    /// True while `path` (or a folder above it) is being renamed by a job of ours,
    /// and for a moment after: the KDirNotify signal that announces the rename
    /// reaches our own directory listers a little later than the job's result.
    /// A lister that is still listing the old name when it arrives makes KIO
    /// abort the whole process, so DirModel does not open such a path.
    static bool isRenaming(const QString &path);
    /// The names batchRename() would give, in order — for the dialog's preview.
    /// `pattern` uses "#" for the number ("Holiday (#)"); without one, " (#)"
    /// is appended, as Explorer does. Extensions are kept when `keepExtension`.
    Q_INVOKABLE QStringList batchNames(const QStringList &paths, const QString &pattern, int start,
                                       bool keepExtension) const;
    /// Renames every path; refuses (and changes nothing) if a new name would
    /// collide with a file that is not part of the batch.
    Q_INVOKABLE void batchRename(const QStringList &paths, const QString &pattern, int start, bool keepExtension);
    Q_INVOKABLE void moveToTrash(const QStringList &paths);
    /// Puts trashed items back where they came from. Paths are trash:/ URLs.
    Q_INVOKABLE void restoreFromTrash(const QStringList &paths);
    Q_INVOKABLE void emptyTrash();
    /// Irreversible. The UI must confirm before calling this.
    Q_INVOKABLE void deletePermanently(const QStringList &paths);

    Q_INVOKABLE void createFolder(const QString &parentFolder, const QString &name);
    Q_INVOKABLE void createFile(const QString &parentFolder, const QString &name);

    /// Entries for the New menu: [{id, label, suffix, icon}, ...].
    Q_INVOKABLE QVariantList documentKinds() const;
    /// Creates an empty document of the given kind. Office formats are written
    /// as real packages, not zero-byte files, so they actually open.
    Q_INVOKABLE void createDocument(const QString &parentFolder, const QString &name,
                                    const QString &kindId);
    /// Appends " (2)", " (3)", ... until the name is free in that folder.
    Q_INVOKABLE QString uniqueName(const QString &parentFolder, const QString &name) const;
    /// Local path exists (file, folder or dangling link) — the Save dialog's overwrite check.
    Q_INVOKABLE bool exists(const QString &path) const;

    Q_INVOKABLE void copyTo(const QStringList &paths, const QString &destinationFolder);
    Q_INVOKABLE void moveTo(const QStringList &paths, const QString &destinationFolder);
    /// A drag-and-drop landing in `destinationFolder`. Explorer's rules: Ctrl
    /// copies, Ctrl+Shift links, a plain drag moves within one drive and
    /// copies across drives. `proposedAction` is the drop's Qt::DropAction.
    Q_INVOKABLE void dropInto(const QStringList &paths, const QString &destinationFolder, int proposedAction);
    /// Symlinks to `paths` inside `destinationFolder` ("name - Shortcut").
    Q_INVOKABLE void createLinks(const QStringList &paths, const QString &destinationFolder);

    /// Lightweight preview classification used by the details pane/viewer.
    Q_INVOKABLE QString previewKind(const QString &path) const;
    Q_INVOKABLE QString mediaKind(const QString &path) const;
    Q_INVOKABLE QString textPreview(const QString &path, int maxBytes = 65536) const;

    /// Hands the file to its default application.
    Q_INVOKABLE void openPath(const QString &path);
    Q_INVOKABLE void openTerminalAt(const QString &folder);
    /// A second File Manager window at the given folder.
    Q_INVOKABLE void openInNewWindow(const QString &folder);

    /// Applications that declare support for this file's type, best match
    /// first: [{name, icon, desktopFile}, ...]. Drives the Open with submenu.
    Q_INVOKABLE QVariantList applicationsFor(const QString &path) const;
    Q_INVOKABLE void openWith(const QStringList &paths, const QString &desktopFile);
    /// The system "Open With" dialog (other application, remember as default).
    Q_INVOKABLE void chooseApplication(const QStringList &paths);
    /// FUSE mounts under $HOME (rclone, sshfs…) from /proc/self/mounts, as
    /// [{ path, name, type }] — "GoogleDrive" is named "Google Drive".
    Q_INVOKABLE QVariantList cloudMounts() const;
    /// Whether a KIO worker for `scheme` is installed (e.g. "admin" from kio-admin).
    Q_INVOKABLE bool hasProtocol(const QString &scheme) const;
    /// True if any path lives on one of those mounts. KIO's trash would copy
    /// such files into the local ~/.local/share/Trash — a download, not a
    /// delete — so they are deleted outright instead, after confirmation.
    Q_INVOKABLE bool onCloudMount(const QStringList &paths) const;

    /// Everything the properties dialog shows, gathered in one call.
    Q_INVOKABLE QVariantMap propertiesFor(const QString &path) const;
    /// Walks a directory on a worker thread; answers via folderSizeReady.
    Q_INVOKABLE void measureFolder(const QString &path);
    /// Total size and item count of several paths; answers via selectionSizeReady.
    Q_INVOKABLE void measureSelection(const QStringList &paths);
    /// chmod for the Properties grid; `mode` is the 0777 part.
    Q_INVOKABLE bool setMode(const QString &path, int mode);
    /// Capacity of the filesystem holding `path`, off the GUI thread (statfs on
    /// a FUSE/cloud mount can block); answered by usageReady. One at a time per
    /// path, so a hung remote cannot pile up threads.
    Q_INVOKABLE void requestUsage(const QString &path);

    Q_INVOKABLE void copyTextToClipboard(const QString &text);

    /// Turns what someone typed into an absolute path: expands ~, $VARS and
    /// relative segments. Returns an empty string if it cannot be resolved.
    Q_INVOKABLE QString expandPath(const QString &input, const QString &relativeTo = QString()) const;
    Q_INVOKABLE bool isDirectory(const QString &path) const;
    Q_INVOKABLE bool pathExists(const QString &path) const;
    /// Directories whose name continues what has been typed so far, for the
    /// address bar's completion list. relativeTo anchors bare fragments so the
    /// suggestions resolve against the same base navigation will use.
    Q_INVOKABLE QStringList completePath(const QString &partial, int max = 12,
                                         const QString &relativeTo = QString()) const;

Q_SIGNALS:
    void clipboardChanged();
    void transferChanged();
    void undoChanged();
    /// bytes and the number of items found under the measured folder.
    void usageReady(const QString &path, qint64 total, qint64 free);
    void folderSizeReady(const QString &path, qlonglong bytes, int items);
    void selectionSizeReady(const QStringList &paths, qlonglong bytes, int items);
    void error(const QString &message);
    void succeeded(const QString &message);
    /// A copy/move that failed: shown in the progress bubble, not as a banner.
    void transferFailed(const QString &title, const QString &message);
    /// Emitted after a rename or create so the view can select the new item.
    // After a rename: the new name, to reselect it (not to rename it again).
    void renamed(const QString &name);
    void created(const QString &name);

private:
    static QList<QUrl> toUrls(const QStringList &paths);
    void writeClipboard(const QStringList &paths, bool cut);
    void transfer(const QStringList &paths, const QString &destinationFolder, bool move,
                  bool clearClipboardAfterMove = false);
    void refreshClipboardCache();

    // Clipboard state is cached: recomputing it per property read does blocking
    // IPC with whichever app owns the selection, on every desktop-wide change.
    bool m_canPaste = false;
    int m_clipboardCount = 0;
    bool m_clipboardIsCut = false;

    // Every running copy/move, so a second paste neither hides the first one's
    // progress nor leaves it uncancellable.
    struct Transfer {
        class KJob *job = nullptr;
        int id = 0;
        bool move = false;
        int percent = 0;
        QString text;
        QString destination;     // folder name shown as "→ Downloads"
        QString current;         // file being copied right now
        qulonglong processed = 0; // bytes
        qulonglong total = 0;
        qulonglong speed = 0;     // bytes per second
        qulonglong files = 0;     // total files, once KIO has counted them
        qulonglong filesDone = 0;
        bool done = false;        // finished OK; lingers a moment as "Done"
    };
    QList<Transfer> m_transfers;
    int m_nextTransferId = 1;
    Transfer *transferFor(class KJob *job);

    QSet<QString> m_usageInFlight;

    // completePath() cache
    mutable QString m_completeKey;
    mutable QStringList m_completeNames;
    mutable QElapsedTimer m_completeAge;

    // The last batch rename, newest operation only: (current path, original path).
    // KIO's undo stack takes one job at a time, so the batch keeps its own entry;
    // any later recorded operation drops it.
    QList<QPair<QString, QString>> m_batchUndo;
};
