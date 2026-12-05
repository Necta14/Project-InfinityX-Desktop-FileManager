// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
#include "meshgeometry.h"

#include <QFile>
#include <QVector3D>
#include <QtEndian>

#include <cmath>

namespace
{
struct Bounds {
    QVector3D min{1e30f, 1e30f, 1e30f};
    QVector3D max{-1e30f, -1e30f, -1e30f};
    void extend(const QVector3D &p)
    {
        min.setX(std::min(min.x(), p.x()));
        min.setY(std::min(min.y(), p.y()));
        min.setZ(std::min(min.z(), p.z()));
        max.setX(std::max(max.x(), p.x()));
        max.setY(std::max(max.y(), p.y()));
        max.setZ(std::max(max.z(), p.z()));
    }
};

// Interleaved position(3) + normal(3).
constexpr int kFloatsPerVertex = 6;

void appendTriangle(QVector<float> &out, const QVector3D &a, const QVector3D &b,
                    const QVector3D &c, const QVector3D &na, const QVector3D &nb,
                    const QVector3D &nc)
{
    const QVector3D vs[3] = {a, b, c};
    const QVector3D ns[3] = {na, nb, nc};
    for (int i = 0; i < 3; ++i) {
        out.append(vs[i].x());
        out.append(vs[i].y());
        out.append(vs[i].z());
        out.append(ns[i].x());
        out.append(ns[i].y());
        out.append(ns[i].z());
    }
}

QVector3D faceNormal(const QVector3D &a, const QVector3D &b, const QVector3D &c)
{
    const QVector3D n = QVector3D::crossProduct(b - a, c - a);
    const float len = n.length();
    return len > 1e-12f ? n / len : QVector3D(0, 0, 1);
}
}

MeshGeometry::MeshGeometry(QQuick3DObject *parent)
    : QQuick3DGeometry(parent)
{
}

void MeshGeometry::setSource(const QUrl &source)
{
    if (m_source == source) {
        return;
    }
    m_source = source;
    Q_EMIT sourceChanged();
    rebuild();
}

bool MeshGeometry::parseStl(const QByteArray &data, QVector<float> &verts)
{
    // ASCII STL starts with "solid" AND actually contains facet records —
    // binary files are allowed to start with "solid" in their header too.
    const bool ascii = data.startsWith("solid") && data.left(4096).contains("facet");

    if (ascii) {
        QVector3D tri[3];
        QVector3D normal(0, 0, 1);
        int have = 0;
        for (const QByteArray &rawLine : data.split('\n')) {
            const QByteArray line = rawLine.trimmed();
            if (line.startsWith("facet normal")) {
                const QList<QByteArray> parts = line.simplified().split(' ');
                if (parts.size() >= 5) {
                    normal = QVector3D(parts[2].toFloat(), parts[3].toFloat(), parts[4].toFloat());
                }
                have = 0;
            } else if (line.startsWith("vertex")) {
                const QList<QByteArray> parts = line.simplified().split(' ');
                if (parts.size() >= 4 && have < 3) {
                    tri[have++] = QVector3D(parts[1].toFloat(), parts[2].toFloat(), parts[3].toFloat());
                    if (have == 3) {
                        QVector3D n = normal;
                        if (n.lengthSquared() < 1e-12f) {
                            n = faceNormal(tri[0], tri[1], tri[2]);
                        }
                        appendTriangle(verts, tri[0], tri[1], tri[2], n, n, n);
                    }
                }
            }
        }
        return !verts.isEmpty();
    }

    // Binary: 80-byte header, uint32 triangle count, 50 bytes per triangle.
    if (data.size() < 84) {
        return false;
    }
    const quint32 count = qFromLittleEndian<quint32>(reinterpret_cast<const uchar *>(data.constData() + 80));
    const qsizetype needed = 84 + qsizetype(count) * 50;
    if (count == 0 || data.size() < needed || count > 20u * 1000u * 1000u) {
        return false;
    }

    verts.reserve(int(count) * 3 * kFloatsPerVertex);
    const char *p = data.constData() + 84;
    for (quint32 i = 0; i < count; ++i, p += 50) {
        float f[12];
        memcpy(f, p, sizeof(f));
        QVector3D n(f[0], f[1], f[2]);
        const QVector3D a(f[3], f[4], f[5]);
        const QVector3D b(f[6], f[7], f[8]);
        const QVector3D c(f[9], f[10], f[11]);
        if (n.lengthSquared() < 1e-12f) {
            n = faceNormal(a, b, c);
        }
        appendTriangle(verts, a, b, c, n, n, n);
    }
    return true;
}

bool MeshGeometry::parseObj(const QByteArray &data, QVector<float> &verts)
{
    QVector<QVector3D> positions;
    QVector<QVector3D> normals;

    struct Ref {
        int v = 0;
        int n = 0;
    };

    auto resolve = [](int idx, int count) -> int {
        // OBJ indexes from 1; negative counts from the end.
        if (idx > 0) {
            return idx - 1;
        }
        if (idx < 0) {
            return count + idx;
        }
        return -1;
    };

    for (const QByteArray &rawLine : data.split('\n')) {
        const QByteArray line = rawLine.trimmed();
        if (line.startsWith("v ")) {
            const QList<QByteArray> parts = line.simplified().split(' ');
            if (parts.size() >= 4) {
                positions.append(QVector3D(parts[1].toFloat(), parts[2].toFloat(), parts[3].toFloat()));
            }
        } else if (line.startsWith("vn ")) {
            const QList<QByteArray> parts = line.simplified().split(' ');
            if (parts.size() >= 4) {
                normals.append(QVector3D(parts[1].toFloat(), parts[2].toFloat(), parts[3].toFloat()));
            }
        } else if (line.startsWith("f ")) {
            const QList<QByteArray> parts = line.simplified().split(' ');
            QVector<Ref> refs;
            refs.reserve(parts.size() - 1);
            for (int i = 1; i < parts.size(); ++i) {
                const QList<QByteArray> comps = parts[i].split('/');
                Ref r;
                r.v = resolve(comps.value(0).toInt(), int(positions.size()));
                r.n = comps.size() >= 3 ? resolve(comps.value(2).toInt(), int(normals.size())) : -1;
                if (r.v >= 0 && r.v < positions.size()) {
                    refs.append(r);
                }
            }
            // Fan triangulation handles quads and n-gons.
            for (int i = 2; i < refs.size(); ++i) {
                const Ref &ra = refs[0];
                const Ref &rb = refs[i - 1];
                const Ref &rc = refs[i];
                const QVector3D a = positions[ra.v];
                const QVector3D b = positions[rb.v];
                const QVector3D c = positions[rc.v];
                const QVector3D flat = faceNormal(a, b, c);
                auto normalOf = [&](const Ref &r) {
                    return (r.n >= 0 && r.n < normals.size()) ? normals[r.n] : flat;
                };
                appendTriangle(verts, a, b, c, normalOf(ra), normalOf(rb), normalOf(rc));
            }
        }
    }
    return !verts.isEmpty();
}

void MeshGeometry::rebuild()
{
    clear();
    m_triangleCount = 0;
    m_valid = false;
    m_error.clear();

    const QString path = m_source.isLocalFile() ? m_source.toLocalFile() : m_source.toString();
    if (path.isEmpty()) {
        Q_EMIT meshChanged();
        update();
        return;
    }

    QFile f(path);
    if (!f.open(QIODevice::ReadOnly)) {
        m_error = QStringLiteral("Could not open the file.");
        Q_EMIT meshChanged();
        update();
        return;
    }
    const QByteArray data = f.readAll();

    QVector<float> verts;
    const QString lower = path.toLower();
    bool ok = false;
    if (lower.endsWith(QLatin1String(".stl"))) {
        ok = parseStl(data, verts);
    } else if (lower.endsWith(QLatin1String(".obj"))) {
        ok = parseObj(data, verts);
    }

    if (!ok || verts.isEmpty()) {
        m_error = QStringLiteral("The mesh could not be read.");
        Q_EMIT meshChanged();
        update();
        return;
    }

    // Center on the origin and scale into a ~100-unit box so the camera and
    // controller framing hold for meshes of any real-world size.
    Bounds bounds;
    for (int i = 0; i < verts.size(); i += kFloatsPerVertex) {
        bounds.extend(QVector3D(verts[i], verts[i + 1], verts[i + 2]));
    }
    const QVector3D center = (bounds.min + bounds.max) * 0.5f;
    const QVector3D extent = bounds.max - bounds.min;
    const float largest = std::max({extent.x(), extent.y(), extent.z(), 1e-6f});
    const float scale = 100.0f / largest;
    for (int i = 0; i < verts.size(); i += kFloatsPerVertex) {
        verts[i] = (verts[i] - center.x()) * scale;
        verts[i + 1] = (verts[i + 1] - center.y()) * scale;
        verts[i + 2] = (verts[i + 2] - center.z()) * scale;
    }

    QByteArray buffer(reinterpret_cast<const char *>(verts.constData()),
                      verts.size() * qsizetype(sizeof(float)));
    setVertexData(buffer);
    setStride(kFloatsPerVertex * sizeof(float));
    setPrimitiveType(QQuick3DGeometry::PrimitiveType::Triangles);
    addAttribute(QQuick3DGeometry::Attribute::PositionSemantic, 0,
                 QQuick3DGeometry::Attribute::F32Type);
    addAttribute(QQuick3DGeometry::Attribute::NormalSemantic, 3 * sizeof(float),
                 QQuick3DGeometry::Attribute::F32Type);
    const float half = 100.0f * 0.5f + 1.0f;
    setBounds(QVector3D(-half, -half, -half), QVector3D(half, half, half));

    m_triangleCount = verts.size() / (kFloatsPerVertex * 3);
    m_valid = true;
    Q_EMIT meshChanged();
    update();
}
