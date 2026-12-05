// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
#pragma once

#include <QQuick3DGeometry>
#include <QQmlEngine>
#include <QUrl>

/*
 * Runtime mesh loader for the formats Quick3D's RuntimeLoader does not cover.
 *
 * RuntimeLoader handles glTF; the classic interchange meshes people actually
 * have lying around — STL from slicers and printers, OBJ from everywhere —
 * need their own parser. Both formats are simple enough that a small, careful
 * reader beats shipping a full asset-import pipeline: this stays "lite".
 *
 * The mesh is centered on the origin and uniformly scaled to a ~100-unit box
 * so the viewer's camera framing works for any input size.
 */
class MeshGeometry : public QQuick3DGeometry
{
    Q_OBJECT
    QML_ELEMENT
    Q_PROPERTY(QUrl source READ source WRITE setSource NOTIFY sourceChanged)
    Q_PROPERTY(int triangleCount READ triangleCount NOTIFY meshChanged)
    Q_PROPERTY(bool valid READ valid NOTIFY meshChanged)
    Q_PROPERTY(QString errorString READ errorString NOTIFY meshChanged)

public:
    explicit MeshGeometry(QQuick3DObject *parent = nullptr);

    QUrl source() const { return m_source; }
    void setSource(const QUrl &source);

    int triangleCount() const { return m_triangleCount; }
    bool valid() const { return m_valid; }
    QString errorString() const { return m_error; }

Q_SIGNALS:
    void sourceChanged();
    void meshChanged();

private:
    void rebuild();
    bool parseStl(const QByteArray &data, QVector<float> &verts);
    bool parseObj(const QByteArray &data, QVector<float> &verts);

    QUrl m_source;
    int m_triangleCount = 0;
    bool m_valid = false;
    QString m_error;
};
