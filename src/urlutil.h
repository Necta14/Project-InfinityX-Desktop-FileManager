// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
#pragma once

#include <QRegularExpression>
#include <QString>

/*
 * Locations File Manager navigates are either local paths ("/home/…") or KIO URLs.
 * Earlier code recognised only "trash:" and "…://", so scheme:/ locations
 * such as recentlyused:/, network:/ or mtp:/ were taken for relative paths.
 */
inline bool isSchemeLocation(const QString &s)
{
    // Two characters minimum, so a typed drive letter like "D:" never counts.
    static const QRegularExpression scheme(QStringLiteral("^[A-Za-z][A-Za-z0-9+.-]+:"));
    return !s.startsWith(QLatin1Char('/')) && !s.startsWith(QLatin1String("file:"))
           && scheme.match(s).hasMatch();
}
