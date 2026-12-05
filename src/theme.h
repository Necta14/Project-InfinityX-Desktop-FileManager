// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
#pragma once

#include <QColor>
#include <QFileSystemWatcher>
#include <QObject>
#include <QQmlEngine>
#include <QTimer>
#include <QVariantMap>

/*
 * Reads the Material You palette that matugen regenerates on every wallpaper
 * change and re-publishes it to QML live.
 *
 * We follow ~/.local/state/quickshell/user/generated/colors.json (the palette
 * driven by the shell's light/dark toggle) rather than material_colors.scss,
 * which this setup pins to dark for the shell and kitty only. A file manager is
 * an ordinary app, so it should follow the toggle like every other app does.
 *
 * darkMode is derived from the background's luminance because colors.json
 * carries no explicit flag.
 */
class Theme : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON

    Q_PROPERTY(bool darkMode READ darkMode NOTIFY changed)
    // Bumped whenever the desktop icon theme changes, so QML image://icon
    // bindings can append it as a cache-buster and re-resolve live.
    Q_PROPERTY(int iconEpoch READ iconEpoch NOTIFY iconEpochChanged)

    Q_PROPERTY(QColor background READ background NOTIFY changed)
    Q_PROPERTY(QColor onBackground READ onBackground NOTIFY changed)
    Q_PROPERTY(QColor surface READ surface NOTIFY changed)
    Q_PROPERTY(QColor onSurface READ onSurface NOTIFY changed)
    Q_PROPERTY(QColor surfaceVariant READ surfaceVariant NOTIFY changed)
    Q_PROPERTY(QColor onSurfaceVariant READ onSurfaceVariant NOTIFY changed)
    Q_PROPERTY(QColor surfaceDim READ surfaceDim NOTIFY changed)
    Q_PROPERTY(QColor surfaceBright READ surfaceBright NOTIFY changed)

    Q_PROPERTY(QColor surfaceContainerLowest READ surfaceContainerLowest NOTIFY changed)
    Q_PROPERTY(QColor surfaceContainerLow READ surfaceContainerLow NOTIFY changed)
    Q_PROPERTY(QColor surfaceContainer READ surfaceContainer NOTIFY changed)
    Q_PROPERTY(QColor surfaceContainerHigh READ surfaceContainerHigh NOTIFY changed)
    Q_PROPERTY(QColor surfaceContainerHighest READ surfaceContainerHighest NOTIFY changed)

    Q_PROPERTY(QColor primary READ primary NOTIFY changed)
    Q_PROPERTY(QColor onPrimary READ onPrimary NOTIFY changed)
    Q_PROPERTY(QColor primaryContainer READ primaryContainer NOTIFY changed)
    Q_PROPERTY(QColor onPrimaryContainer READ onPrimaryContainer NOTIFY changed)

    Q_PROPERTY(QColor secondary READ secondary NOTIFY changed)
    Q_PROPERTY(QColor onSecondary READ onSecondary NOTIFY changed)
    Q_PROPERTY(QColor secondaryContainer READ secondaryContainer NOTIFY changed)
    Q_PROPERTY(QColor onSecondaryContainer READ onSecondaryContainer NOTIFY changed)

    Q_PROPERTY(QColor tertiary READ tertiary NOTIFY changed)
    Q_PROPERTY(QColor onTertiary READ onTertiary NOTIFY changed)
    Q_PROPERTY(QColor tertiaryContainer READ tertiaryContainer NOTIFY changed)
    Q_PROPERTY(QColor onTertiaryContainer READ onTertiaryContainer NOTIFY changed)

    Q_PROPERTY(QColor error READ error NOTIFY changed)
    Q_PROPERTY(QColor onError READ onError NOTIFY changed)
    Q_PROPERTY(QColor errorContainer READ errorContainer NOTIFY changed)
    Q_PROPERTY(QColor onErrorContainer READ onErrorContainer NOTIFY changed)

    Q_PROPERTY(QColor outline READ outline NOTIFY changed)
    Q_PROPERTY(QColor outlineVariant READ outlineVariant NOTIFY changed)
    Q_PROPERTY(QColor shadow READ shadow NOTIFY changed)
    Q_PROPERTY(QColor scrim READ scrim NOTIFY changed)
    Q_PROPERTY(QColor inverseSurface READ inverseSurface NOTIFY changed)
    Q_PROPERTY(QColor inverseOnSurface READ inverseOnSurface NOTIFY changed)
    Q_PROPERTY(QColor inversePrimary READ inversePrimary NOTIFY changed)

public:
    explicit Theme(QObject *parent = nullptr);

    bool darkMode() const { return m_darkMode; }
    int iconEpoch() const { return m_iconEpoch; }

    QColor background() const { return role("background", "#faf9fe"); }
    QColor onBackground() const { return role("on_background", "#1a1b1f"); }
    QColor surface() const { return role("surface", "#faf9fe"); }
    QColor onSurface() const { return role("on_surface", "#1a1b1f"); }
    QColor surfaceVariant() const { return role("surface_variant", "#e0e2ed"); }
    QColor onSurfaceVariant() const { return role("on_surface_variant", "#43474f"); }
    QColor surfaceDim() const { return role("surface_dim", "#dad9de"); }
    QColor surfaceBright() const { return role("surface_bright", "#faf9fe"); }

    QColor surfaceContainerLowest() const { return role("surface_container_lowest", "#ffffff"); }
    QColor surfaceContainerLow() const { return role("surface_container_low", "#f4f3f8"); }
    QColor surfaceContainer() const { return role("surface_container", "#eeedf2"); }
    QColor surfaceContainerHigh() const { return role("surface_container_high", "#e8e7ec"); }
    QColor surfaceContainerHighest() const { return role("surface_container_highest", "#e3e2e7"); }

    QColor primary() const { return role("primary", "#415e92"); }
    QColor onPrimary() const { return role("on_primary", "#ffffff"); }
    QColor primaryContainer() const { return role("primary_container", "#9ebbf5"); }
    QColor onPrimaryContainer() const { return role("on_primary_container", "#052c5e"); }

    QColor secondary() const { return role("secondary", "#545e75"); }
    QColor onSecondary() const { return role("on_secondary", "#ffffff"); }
    QColor secondaryContainer() const { return role("secondary_container", "#d8e2fd"); }
    QColor onSecondaryContainer() const { return role("on_secondary_container", "#3e485d"); }

    QColor tertiary() const { return role("tertiary", "#7d4d80"); }
    QColor onTertiary() const { return role("on_tertiary", "#ffffff"); }
    QColor tertiaryContainer() const { return role("tertiary_container", "#e0a8e1"); }
    QColor onTertiaryContainer() const { return role("on_tertiary_container", "#461c4c"); }

    QColor error() const { return role("error", "#ba1a1a"); }
    QColor onError() const { return role("on_error", "#ffffff"); }
    QColor errorContainer() const { return role("error_container", "#ffdad6"); }
    QColor onErrorContainer() const { return role("on_error_container", "#410002"); }

    QColor outline() const { return role("outline", "#747780"); }
    QColor outlineVariant() const { return role("outline_variant", "#c4c6d0"); }
    QColor shadow() const { return role("shadow", "#000000"); }
    QColor scrim() const { return role("scrim", "#000000"); }
    QColor inverseSurface() const { return role("inverse_surface", "#2f3034"); }
    QColor inverseOnSurface() const { return role("inverse_on_surface", "#f1f0f5"); }
    QColor inversePrimary() const { return role("inverse_primary", "#abc7ff"); }

    /// Same color at a different alpha — for hover/pressed/selection washes.
    Q_INVOKABLE QColor alpha(const QColor &c, qreal a) const;
    /// Linear blend, used for state layers over a known background.
    Q_INVOKABLE QColor mix(const QColor &a, const QColor &b, qreal t) const;

Q_SIGNALS:
    void changed();
    void iconEpochChanged();

private:
    QColor role(const char *key, const char *fallback) const;
    void reload();

    void reloadIconTheme();

    QVariantMap m_colors;
    bool m_darkMode = false;
    int m_iconEpoch = 0;
    QString m_path;
    QString m_kdeglobalsPath;
    QFileSystemWatcher m_watcher;
    QTimer m_debounce;
    QTimer m_iconDebounce;
};
