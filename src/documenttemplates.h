// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
#pragma once

#include <QString>

/*
 * Creates the empty documents offered by the New menu.
 *
 * A zero-byte file with a .docx extension is not a document — every office
 * suite rejects it as corrupt. OOXML formats are zip containers with a required
 * set of parts, so the ones below are written as real (if minimal) packages.
 * OnlyOffice is what opens them on this system.
 */
namespace DocumentTemplates
{
/// Everything the New menu can produce, in the order it is shown.
struct Kind {
    const char *id;
    const char *label;
    const char *suffix;
    const char *icon; // freedesktop icon name
};

const Kind *kinds(int *count);

/// Writes an empty document of the given kind. Returns an error string, or
/// an empty string on success.
QString create(const QString &kindId, const QString &path);
}
