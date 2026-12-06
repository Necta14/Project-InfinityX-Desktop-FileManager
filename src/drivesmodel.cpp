// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
#include "drivesmodel.h"

#include "showcase.h"

#include <QDir>
#include <QUrl>
#include <QFutureWatcher>
#include <QtConcurrent>
#include <QFile>
#include <QLocale>
#include <QProcess>
#include <QStandardPaths>
#include <QSettings>
#include <QStorageInfo>
#include <QTextStream>

#include <solid/block.h>
#include <solid/device.h>
#include <solid/devicenotifier.h>
#include <solid/opticaldisc.h>
#include <solid/storageaccess.h>
#include <solid/storagedrive.h>
#include <solid/storagevolume.h>

DrivesModel::DrivesModel(QObject *parent)
    : QAbstractListModel(parent)
{
    m_usagePool.setMaxThreadCount(1);
    auto *notifier = Solid::DeviceNotifier::instance();
    connect(notifier, &Solid::DeviceNotifier::deviceAdded, this, [this](const QString &) { rebuild(); });
    connect(notifier, &Solid::DeviceNotifier::deviceRemoved, this, [this](const QString &) { rebuild(); });

    rebuild();
}

QString DrivesModel::systemName()
{
    QFile f(QStringLiteral("/etc/os-release"));
    if (f.open(QIODevice::ReadOnly | QIODevice::Text)) {
        QTextStream in(&f);
        while (!in.atEnd()) {
            const QString line = in.readLine();
            if (line.startsWith(QLatin1String("NAME="))) {
                QString v = line.mid(5);
                v.remove(QLatin1Char('"'));
                if (!v.isEmpty()) {
                    return v;
                }
            }
        }
    }
    return QStringLiteral("System");
}

QString DrivesModel::autorunLabel(const QString &mountPath)
{
    if (mountPath.isEmpty()) {
        return {};
    }
    // Windows is case-insensitive about this file; we may meet either spelling.
    for (const QString &name : {QStringLiteral("autorun.inf"), QStringLiteral("Autorun.inf"), QStringLiteral("AUTORUN.INF")}) {
        const QString candidate = mountPath + QLatin1Char('/') + name;
        if (!QFile::exists(candidate)) {
            continue;
        }
        QSettings ini(candidate, QSettings::IniFormat);
        ini.beginGroup(QStringLiteral("autorun"));
        const QString label = ini.value(QStringLiteral("label")).toString().trimmed();
        ini.endGroup();
        if (!label.isEmpty()) {
            return label;
        }
    }
    return {};
}

void DrivesModel::updateUsage(Drive &d) const
{
    if (!d.mounted || d.path.isEmpty()) {
        d.total = 0;
        d.free = 0;
        return;
    }
    // No I/O here: statfs on a dead network or FUSE mount never returns, and
    // this runs on the GUI thread. Values come from the last background pass.
    const auto it = m_usageCache.constFind(d.key);
    if (it != m_usageCache.constEnd()) {
        d.total = it->first;
        d.free = it->second;
    }
}

void DrivesModel::rebuild()
{
    beginResetModel();
    m_drives.clear();

    // --- C: the system disk. Opens at / so you can walk the whole tree. ---
    {
        Drive c;
        c.name = systemName();
        c.letter = QStringLiteral("C");
        c.icon = QStringLiteral("drive-harddisk-root");
        c.key = QStringLiteral("system");
        c.path = QStringLiteral("/");
        c.mounted = true;
        c.isSystem = true;
        c.fsType = QStorageInfo::root().fileSystemType();
        updateUsage(c);
        m_drives.append(c);
    }

    const QString rootDevice = QString::fromUtf8(QStorageInfo::root().device());

    // --- Everything else Solid can see, lettered D: onwards. ---
    // Letters are remembered per volume, so an SD card stays F: no matter what
    // else is plugged in — Windows' behaviour, not first-come-first-served.
    QSettings letters(lettersFile(), QSettings::IniFormat);
    letters.beginGroup(QStringLiteral("letters"));
    QSet<QString> taken{QStringLiteral("C")};
    const auto devices = Solid::Device::listFromType(Solid::DeviceInterface::StorageAccess);
    for (const Solid::Device &dev : devices) {
        const auto *access = dev.as<Solid::StorageAccess>();
        if (!access) {
            continue;
        }
        const auto *volume = dev.as<Solid::StorageVolume>();
        if (volume && volume->isIgnored()) {
            continue; // swap, unusable partitions, and similar
        }

        // FUSE mounts from fstab (rclone's Google Drive here) are network
        // shares, not drives; Explorer keeps those out of "Devices and drives".
        if (dev.udi().contains(QLatin1String("fuse"), Qt::CaseInsensitive)) {
            continue;
        }
        // An unlocked LUKS container shows up twice: the container and the
        // filesystem inside it. Keep only the inside; a locked one stays, so
        // clicking it can still ask for the passphrase.
        if (volume && volume->usage() == Solid::StorageVolume::Encrypted && access->isAccessible()) {
            continue;
        }

        const QString mountPath = access->filePath();

        // Skip the partition the system already runs from; it is C: above.
        if (mountPath == QLatin1String("/") || mountPath == QDir::homePath()) {
            continue;
        }
        // Btrfs mounts the same block device at several subvolume paths, so
        // matching on mount point alone is not enough — compare the device node.
        if (const auto *block = dev.as<Solid::Block>()) {
            if (!rootDevice.isEmpty() && block->device() == rootDevice) {
                continue;
            }
        }
        // The EFI system partition is plumbing, not a drive the user browses.
        if (mountPath.startsWith(QLatin1String("/boot"))) {
            continue;
        }

        Drive d;
        d.udi = dev.udi();
        d.mounted = access->isAccessible();
        d.path = mountPath;
        // Showcase mode: no volume labels, so every drive gets its generic name below.
        d.label = (volume && !Showcase::enabled()) ? volume->label() : QString();
        d.fsType = volume ? volume->fsType() : QString();
        d.optical = dev.is<Solid::OpticalDisc>();
        d.key = (volume && !volume->uuid().isEmpty()) ? volume->uuid() : dev.udi();
        if (const auto *block = dev.as<Solid::Block>()) {
            d.device = block->device();
        }

        Solid::Device parent = dev.parent();
        if (const auto *drive = parent.as<Solid::StorageDrive>()) {
            d.removable = drive->isRemovable() || drive->isHotpluggable();
        }

        // Name resolution, in Windows' own order of precedence.
        const QString injected = (d.mounted && !Showcase::enabled()) ? m_autorunCache.value(mountPath) : QString();
        if (!injected.isEmpty()) {
            d.name = injected;
        } else if (!d.label.isEmpty()) {
            d.name = d.label;
        } else if (d.optical) {
            d.name = tr("DVD Drive");
        } else if (d.removable) {
            d.name = tr("Removable Disk");
        } else {
            d.name = tr("Local Disk");
        }

        if (d.optical) {
            d.icon = QStringLiteral("drive-optical");
        } else if (d.removable) {
            d.icon = QStringLiteral("drive-removable-media-usb");
        } else {
            d.icon = QStringLiteral("drive-harddisk");
        }

        d.letter = letters.value(settingsKey(d.key)).toString();
        if (taken.contains(d.letter)) {
            d.letter.clear();
        }
        taken.insert(d.letter);

        updateUsage(d);
        m_drives.append(d);
    }

    // New volumes get the first letter no volume has ever been given, so a
    // drive that is merely unplugged does not lose its letter to a newcomer.
    QSet<QString> reserved = taken;
    for (const QString &k : letters.childKeys()) {
        reserved.insert(letters.value(k).toString());
    }
    for (Drive &d : m_drives) {
        if (!d.letter.isEmpty()) {
            continue;
        }
        for (char ch = 'D'; ch <= 'Z'; ++ch) {
            const QString l = QString(QLatin1Char(ch));
            if (!reserved.contains(l)) {
                d.letter = l;
                reserved.insert(l);
                letters.setValue(settingsKey(d.key), l);
                break;
            }
        }
    }
    letters.endGroup();

    endResetModel();
    Q_EMIT countChanged();
    refreshUsage();
}

void DrivesModel::refreshUsage()
{
    // One pass at a time, on a pool of one: if a mount hangs, that thread is
    // stuck and later refreshes are skipped — the window stays responsive.
    if (m_usageBusy || m_drives.isEmpty()) {
        return;
    }
    QVector<QPair<QString, QString>> targets; // key, mount path
    for (const Drive &d : std::as_const(m_drives)) {
        if (d.mounted && !d.path.isEmpty()) {
            targets.append({d.key, d.path});
        }
    }
    if (targets.isEmpty()) {
        return;
    }
    m_usageBusy = true;

    struct Usage {
        QString key;
        qint64 total;
        qint64 free;
        QString path;
        QString autorun;
        bool readAutorun;
    };
    QSet<QString> autorunKnown;
    for (auto it = m_autorunCache.cbegin(); it != m_autorunCache.cend(); ++it) {
        autorunKnown.insert(it.key());
    }
    auto *watcher = new QFutureWatcher<QVector<Usage>>(this);
    connect(watcher, &QFutureWatcher<QVector<Usage>>::finished, this, [this, watcher]() {
        watcher->deleteLater();
        m_usageBusy = false;
        const QVector<Usage> results = watcher->result();
        bool namesChanged = false;
        for (const Usage &u : results) {
            m_usageCache.insert(u.key, {u.total, u.free});
            if (u.readAutorun) {
                m_autorunCache.insert(u.path, u.autorun);
                namesChanged = namesChanged || !u.autorun.isEmpty();
            }
        }
        if (namesChanged) {
            // A disc names itself through autorun.inf: list again with the label
            // (now cached, so this does not come back here).
            rebuild();
            return;
        }
        for (int row = 0; row < m_drives.size(); ++row) {
            Drive &d = m_drives[row];
            const qint64 oldTotal = d.total, oldFree = d.free;
            updateUsage(d);
            if (d.total != oldTotal || d.free != oldFree) {
                Q_EMIT dataChanged(index(row), index(row),
                                   {TotalBytesRole, FreeBytesRole, UsedRatioRole, CapacityTextRole});
            }
        }
    });
    watcher->setFuture(QtConcurrent::run(&m_usagePool, [targets, autorunKnown]() {
        QVector<Usage> out;
        for (const auto &[key, path] : targets) {
            const QStorageInfo info(path);
            if (info.isValid() && info.isReady()) {
                const bool read = !autorunKnown.contains(path);
                out.append({key, info.bytesTotal(), info.bytesAvailable(), path,
                            read ? autorunLabel(path) : QString(), read});
            }
        }
        return out;
    }));
}

void DrivesModel::activate(int row)
{
    if (row < 0 || row >= m_drives.size()) {
        return;
    }
    const Drive &d = m_drives.at(row);

    if (d.mounted) {
        if (d.path.isEmpty()) {
            // MTP phones and some gvfs volumes mount without a local path;
            // navigating to "" silently did nothing, so say what happened.
            Q_EMIT error(tr("This device has no browsable mount point."));
            return;
        }
        Q_EMIT mountFinished(d.path);
        return;
    }

    Solid::Device dev(d.udi);
    auto *access = dev.as<Solid::StorageAccess>();
    if (!access) {
        Q_EMIT error(tr("This volume cannot be opened."));
        return;
    }

    // A second click while a mount is in flight would just stack another
    // callback onto the same setupDone.
    if (m_setupInFlight.contains(d.udi)) {
        return;
    }
    m_setupInFlight.insert(d.udi);

    // The row index is worthless by the time setupDone fires — mounting emits
    // device events that rebuild and reorder m_drives — so the callback keeps
    // the udi, which is stable.
    connect(access, &Solid::StorageAccess::setupDone, this,
            [this, udi = d.udi](Solid::ErrorType err, const QVariant &errData, const QString &) {
                m_setupInFlight.remove(udi);
                if (err != Solid::NoError) {
                    Q_EMIT error(errData.toString().isEmpty() ? tr("Could not mount the volume.")
                                                              : errData.toString());
                    rebuild();
                    return;
                }
                // The mount point only exists after setup succeeds.
                Solid::Device d2(udi);
                const QString path = d2.as<Solid::StorageAccess>() ? d2.as<Solid::StorageAccess>()->filePath() : QString();
                rebuild();
                if (!path.isEmpty()) {
                    Q_EMIT mountFinished(path);
                } else {
                    Q_EMIT error(tr("This device has no browsable mount point."));
                }
            },
            Qt::SingleShotConnection);

    // setup() refuses outright for some devices (already busy, no backend);
    // then setupDone never comes and the drive would stay "mounting" forever.
    if (!access->setup()) {
        m_setupInFlight.remove(d.udi);
        Q_EMIT error(tr("Could not mount the volume."));
    }
}

void DrivesModel::unmount(int row)
{
    if (row < 0 || row >= m_drives.size()) {
        return;
    }
    const Drive &d = m_drives.at(row);
    if (d.isSystem || !d.mounted) {
        return;
    }
    Solid::Device dev(d.udi);
    if (auto *access = dev.as<Solid::StorageAccess>()) {
        connect(access, &Solid::StorageAccess::teardownDone, this,
                [this](Solid::ErrorType err, const QVariant &errData, const QString &) {
                    if (err != Solid::NoError) {
                        Q_EMIT error(errData.toString().isEmpty() ? tr("Could not eject the volume.")
                                                                  : errData.toString());
                    }
                    rebuild();
                },
                Qt::SingleShotConnection);
        access->teardown();
    }
}

int DrivesModel::rowCount(const QModelIndex &parent) const
{
    return parent.isValid() ? 0 : m_drives.size();
}

QVariant DrivesModel::data(const QModelIndex &index, int role) const
{
    if (!index.isValid() || index.row() < 0 || index.row() >= m_drives.size()) {
        return {};
    }
    const Drive &d = m_drives.at(index.row());

    switch (role) {
    case NameRole:
        return d.name;
    case LetterRole:
        return d.letter;
    case DisplayNameRole:
        return QStringLiteral("%1 (%2:)").arg(d.name, d.letter);
    case IconRole:
        return d.icon;
    case PathRole:
        return d.path;
    case MountedRole:
        return d.mounted;
    case IsSystemRole:
        return d.isSystem;
    case IsRemovableRole:
        return d.removable;
    case IsOpticalRole:
        return d.optical;
    case FsTypeRole:
        return d.fsType;
    case TotalBytesRole:
        return d.total;
    case FreeBytesRole:
        return d.free;
    case UsedRatioRole:
        return d.total > 0 ? qreal(d.total - d.free) / qreal(d.total) : 0.0;
    case CapacityTextRole: {
        if (!d.mounted) {
            return tr("Not mounted");
        }
        if (d.total <= 0) {
            return QString();
        }
        QLocale loc;
        return tr("%1 free of %2").arg(loc.formattedDataSize(d.free, 1, QLocale::DataSizeTraditionalFormat),
                                       loc.formattedDataSize(d.total, 1, QLocale::DataSizeTraditionalFormat));
    }
    case UdiRole:
        return d.udi;
    case DeviceRole:
        return d.device;
    default:
        return {};
    }
}

QHash<int, QByteArray> DrivesModel::roleNames() const
{
    return {
        {NameRole, "name"},
        {LetterRole, "letter"},
        {DisplayNameRole, "displayName"},
        {IconRole, "icon"},
        {PathRole, "path"},
        {MountedRole, "mounted"},
        {IsSystemRole, "isSystem"},
        {IsRemovableRole, "isRemovable"},
        {IsOpticalRole, "isOptical"},
        {FsTypeRole, "fsType"},
        {TotalBytesRole, "totalBytes"},
        {FreeBytesRole, "freeBytes"},
        {UsedRatioRole, "usedRatio"},
        {CapacityTextRole, "capacityText"},
        {UdiRole, "udi"},
        {DeviceRole, "device"},
    };
}

// udis look like /org/freedesktop/UDisks2/block_devices/sdb1; QSettings would
// read every "/" as a group separator, hide the key from childKeys() and let
// two volumes end up on one letter. UUIDs pass through unchanged.
QString DrivesModel::settingsKey(const QString &key)
{
    return QString::fromLatin1(QUrl::toPercentEncoding(key));
}

QString DrivesModel::lettersFile()
{
    return QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation)
        + QStringLiteral("/thispc/letters.ini");
}

QStringList DrivesModel::availableLetters(int row) const
{
    if (row < 0 || row >= m_drives.size() || m_drives.at(row).isSystem) {
        return {};
    }
    QSettings letters(lettersFile(), QSettings::IniFormat);
    letters.beginGroup(QStringLiteral("letters"));
    QSet<QString> held;
    for (const QString &k : letters.childKeys()) {
        if (k != settingsKey(m_drives.at(row).key)) {
            held.insert(letters.value(k).toString());
        }
    }
    QStringList out;
    for (char ch = 'D'; ch <= 'Z'; ++ch) {
        const QString l = QString(QLatin1Char(ch));
        if (!held.contains(l)) {
            out << l;
        }
    }
    return out;
}

bool DrivesModel::setLetter(int row, const QString &letter)
{
    if (!availableLetters(row).contains(letter)) {
        Q_EMIT error(tr("Letter %1: is already in use.").arg(letter));
        return false;
    }
    QSettings letters(lettersFile(), QSettings::IniFormat);
    letters.beginGroup(QStringLiteral("letters"));
    letters.setValue(settingsKey(m_drives.at(row).key), letter);
    letters.endGroup();
    letters.sync();
    rebuild();
    return true;
}

void DrivesModel::format(int row)
{
    if (row < 0 || row >= m_drives.size() || m_drives.at(row).isSystem) {
        return;
    }
    const QString dev = m_drives.at(row).device;
    if (QStandardPaths::findExecutable(QStringLiteral("gnome-disks")).isEmpty()) {
        Q_EMIT error(tr("GNOME Disks is not installed."));
        return;
    }
    QStringList args;
    if (!dev.isEmpty()) {
        args << QStringLiteral("--block-device") << dev;
    }
    QProcess::startDetached(QStringLiteral("gnome-disks"), args);
}
