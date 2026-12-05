// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
#include "phonelink.h"

#include <QDateTime>
#include <QLocale>
#include <QProcess>
#include <QRandomGenerator>
#include <QSettings>

namespace
{
constexpr int kPort = 17340;      // control; data ports are the next eight (PhoneFtpService)
constexpr int kPassivePorts = 8;

// Android package id of the companion Phone Hub app (its FTP service is what the
// script below starts on the phone). Kept as published by that project.
const char kPhonePackage[] = "ro.necta.phonehub";

// $1 = token. Exit: 0 ready, 3 no phone over ADB, 4 Phone Hub app missing, 5 server did not answer.
const char kScript[] = R"SH(
set -u
token="$1"
pick() { adb devices -l 2>/dev/null | awk 'NR>1 && $2=="device" {if (/ usb:/) u=$1; else if (n=="") n=$1} END {print (u!="" ? u : n)}'; }
dev=$(pick)
if [ -z "$dev" ]; then
    gw=$(ip route | awk '/^default/ {print $3; exit}')
    [ -n "$gw" ] && timeout 4 adb connect "$gw:5555" >/dev/null 2>&1
    dev=$(pick)
fi
[ -z "$dev" ] && exit 3
a() { adb -s "$dev" "$@"; }
a shell pm path %3 >/dev/null 2>&1 || exit 4
# All-files access, so the whole shared storage is visible (not only media)
a shell appops set %3 MANAGE_EXTERNAL_STORAGE allow >/dev/null 2>&1
a shell am start-foreground-service -n %3/org.kde.kdeconnect.phonehub.PhoneFtpService \
    --ei port %1 --es user phone --es pass "$token" >/dev/null 2>&1 || exit 4
for port in $(seq %1 %2); do
    a forward "tcp:$port" "tcp:$port" >/dev/null 2>&1
done
for _ in $(seq 1 40); do
    if exec 3<>/dev/tcp/127.0.0.1/%1 2>/dev/null; then
        read -r -t 2 greeting <&3
        exec 3>&-
        case "$greeting" in 220*) exit 0 ;; esac
    fi
    sleep 0.15
done
exit 5
)SH";
}

PhoneLink::PhoneLink(QObject *parent)
    : QObject(parent)
{
    QSettings settings;
    m_token = settings.value(QStringLiteral("phone/token")).toString();
    if (m_token.size() < 24) {
        const QString alphabet = QStringLiteral("abcdefghijkmnpqrstuvwxyz23456789");
        m_token.clear();
        for (int i = 0; i < 28; ++i) {
            m_token += alphabet.at(QRandomGenerator::system()->bounded(alphabet.size()));
        }
        settings.setValue(QStringLiteral("phone/token"), m_token);
    }
    m_root = QStringLiteral("ftp://phone:%1@127.0.0.1:%2").arg(m_token).arg(kPort);
}

bool PhoneLink::contains(const QString &location) const
{
    return location == m_root || location.startsWith(m_root + QLatin1Char('/'));
}

QString PhoneLink::displayPath(const QString &location) const
{
    const QString rest = location.mid(m_root.size());
    return rest.isEmpty() ? QStringLiteral("/") : rest;
}

void PhoneLink::open()
{
    if (!m_connecting) {
        m_forSending = false;
        start();
    }
}

void PhoneLink::prepare()
{
    if (!m_connecting) {
        m_forSending = true;
        start();
    }
}

void PhoneLink::refreshSpace()
{
    const qint64 now = QDateTime::currentSecsSinceEpoch();
    if (now - m_spaceAskedAt < 60) {
        return;
    }
    m_spaceAskedAt = now;
    // Only through an adb server that is already running: opening a window must not start one.
    static const char script[] = R"SH(
exec 3<>/dev/tcp/127.0.0.1/5037 || exit 0
exec 3>&-
dev=$(adb devices -l 2>/dev/null | awk 'NR>1 && $2=="device" {if (/ usb:/) u=$1; else if (n=="") n=$1} END {print (u!="" ? u : n)}')
[ -z "$dev" ] && exit 0
timeout 5 adb -s "$dev" shell df -k /sdcard 2>/dev/null | awk 'END {print $4}'
)SH";
    auto *process = new QProcess(this);
    connect(process, &QProcess::finished, this, [this, process]() {
        process->deleteLater();
        bool ok = false;
        const qint64 kilobytes = QString::fromLatin1(process->readAllStandardOutput()).trimmed().toLongLong(&ok);
        const QString text = ok && kilobytes > 0
            ? tr("%1 free").arg(QLocale().formattedDataSize(kilobytes * 1024, 0, QLocale::DataSizeTraditionalFormat))
            : QString();
        if (text != m_freeText) {
            m_freeText = text;
            Q_EMIT freeTextChanged();
        }
    });
    connect(process, &QProcess::errorOccurred, process, &QObject::deleteLater);
    process->start(QStringLiteral("bash"), {QStringLiteral("-c"), QString::fromLatin1(script)});
}

void PhoneLink::start()
{
    m_connecting = true;
    Q_EMIT connectingChanged();

    auto *process = new QProcess(this);
    connect(process, &QProcess::finished, this, [this, process](int code, QProcess::ExitStatus status) {
        process->deleteLater();
        m_connecting = false;
        Q_EMIT connectingChanged();
        if (status == QProcess::NormalExit && code == 0) {
            if (m_forSending) {
                Q_EMIT prepared(m_root + QStringLiteral("/Download"));
            } else {
                Q_EMIT ready(m_root + QLatin1Char('/'));
            }
            m_spaceAskedAt = 0;
            refreshSpace();
        } else if (code == 3) {
            Q_EMIT failed(tr("The phone is not reachable over ADB. Connect the cable or the same Wi-Fi."));
        } else if (code == 4) {
            Q_EMIT failed(tr("The Phone Hub app on the phone is missing or too old."));
        } else {
            Q_EMIT failed(tr("The phone did not answer. Unlock it and try again."));
        }
    });
    connect(process, &QProcess::errorOccurred, this, [this, process](QProcess::ProcessError error) {
        if (error == QProcess::FailedToStart) {
            process->deleteLater();
            m_connecting = false;
            Q_EMIT connectingChanged();
            Q_EMIT failed(tr("Could not run adb."));
        }
    });
    const QString script = QString::fromLatin1(kScript).arg(kPort).arg(kPort + kPassivePorts).arg(QLatin1String(kPhonePackage));
    process->start(QStringLiteral("bash"), {QStringLiteral("-c"), script, QStringLiteral("phone-ftp"), m_token});
}
