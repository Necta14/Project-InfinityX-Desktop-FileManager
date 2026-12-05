// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
#pragma once

#include <QObject>
#include <QString>
#include <qqmlregistration.h>

/*
 * The phone as a place in the file manager. The Phone Hub app on the phone runs
 * a small FTP server on its loopback interface; this class starts it over ADB,
 * forwards its ports to this machine (adb forward, USB or Wi-Fi) and hands the
 * views an ftp:// URL that KIO lists like any other folder. Nothing listens on
 * the network; the login is a token generated here once and kept in the config.
 */
class PhoneLink : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON
    /// "ftp://phone:<token>@127.0.0.1:17340" (no trailing slash); "" until first use.
    Q_PROPERTY(QString root READ root CONSTANT)
    Q_PROPERTY(bool connecting READ connecting NOTIFY connectingChanged)
    /// "41 GB free" once known (asked over ADB, at most once a minute); "" otherwise.
    Q_PROPERTY(QString freeText READ freeText NOTIFY freeTextChanged)

public:
    explicit PhoneLink(QObject *parent = nullptr);

    QString root() const { return m_root; }
    bool connecting() const { return m_connecting; }

    /// True for locations inside the phone (so the UI can label them "Phone").
    Q_INVOKABLE bool contains(const QString &location) const;
    /// The path inside the phone for display: "ftp://…/DCIM/x" -> "/DCIM/x".
    Q_INVOKABLE QString displayPath(const QString &location) const;

    /// Starts the server on the phone and the forwards, then emits ready() or failed().
    Q_INVOKABLE void open();
    /// Same, for sending files there: emits prepared(folder URL) instead of ready().
    Q_INVOKABLE void prepare();
    /// Asks the phone for its free space, quietly; does nothing without a running adb server.
    Q_INVOKABLE void refreshSpace();
    QString freeText() const { return m_freeText; }

Q_SIGNALS:
    void connectingChanged();
    void ready(const QString &url);
    void prepared(const QString &downloads);
    void freeTextChanged();
    void failed(const QString &message);

private:
    QString m_root;
    QString m_token;
    bool m_connecting = false;
    bool m_forSending = false;
    QString m_freeText;
    qint64 m_spaceAskedAt = 0;
    void start();
};
