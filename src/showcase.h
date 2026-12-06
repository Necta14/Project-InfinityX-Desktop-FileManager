// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
#pragma once

#include <QObject>
#include <QString>
#include <QtQml/qqmlregistration.h>

/*
 * Showcase mode: the File Manager browses a made-up home folder and gives the
 * drives generic names, so a screenshot or a screen recording shows no personal
 * folder, file or volume name.
 *
 * It is a property of the whole process (the home folder is read in many places,
 * some of them inside Qt and KIO), so it is decided once, before the application
 * object exists. The switch is `showcase.enable` in the desktop's config.json;
 * IXFM_SHOWCASE=1 or =0 overrides it.
 */
namespace Showcase
{
// What the environment or the desktop's configuration asks for right now.
// A configuration caught half-written answers `whenUnreadable`.
bool requested(bool whenUnreadable = false);
// Switches this process to the demo home. Call before QApplication is created.
void enter();
// True after enter().
bool enabled();
// Folder whose changes can flip requested() (the desktop's configuration folder).
QString configFolder();
}

// For QML: `Showcase.home` is the demo home, or "" outside showcase mode.
class ShowcaseInfo : public QObject
{
    Q_OBJECT
    QML_NAMED_ELEMENT(Showcase)
    QML_SINGLETON
    Q_PROPERTY(QString home READ home CONSTANT)

public:
    using QObject::QObject;
    QString home() const;
};
