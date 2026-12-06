# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Project InfinityX Desktop contributors
cmake_minimum_required(VERSION 3.20)
project(infinityx-filemanager VERSION 0.1 LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)

find_package(Qt6 6.5 REQUIRED COMPONENTS Core Gui Widgets DBus LinguistTools Qml Quick QuickControls2 Concurrent Multimedia Svg Quick3D)

# Arch ships per-component KF6 configs; the KF6 umbrella config lives in
# extra-cmake-modules, which we deliberately don't require.
find_package(KF6KIO REQUIRED)
find_package(KF6Solid REQUIRED)
find_package(KF6CoreAddons REQUIRED)
find_package(KF6Archive REQUIRED)
find_package(KF6Service REQUIRED)

file(GLOB IXFM_MATERIAL_SYMBOLS CONFIGURE_DEPENDS
    "${CMAKE_CURRENT_SOURCE_DIR}/assets/material-symbols/*.svg"
)

qt_standard_project_setup(REQUIRES 6.5)

# The CMake target is called "filemanager" (a plain identifier keeps Qt's generated
# resource and registration names simple); the file it produces is
# infinityx-filemanager.
qt_add_executable(filemanager
    src/main.cpp
    src/urlutil.h
    src/application.h src/application.cpp
    src/portal.h src/portal.cpp
    src/serviceactions.h src/serviceactions.cpp
    src/cloudsync.h src/cloudsync.cpp
    src/phonelink.h src/phonelink.cpp
    src/showcase.cpp
    src/showcase.h
    src/theme.cpp
    src/theme.h
    src/drivesmodel.cpp
    src/drivesmodel.h
    src/placesmodel.cpp
    src/placesmodel.h
    src/dirmodel.cpp
    src/dirmodel.h
    src/gridproxy.h src/gridproxy.cpp
    src/searchindex.cpp
    src/searchindex.h
    src/archiver.cpp
    src/archiver.h
    src/documenttemplates.cpp
    src/documenttemplates.h
    src/dropzone.cpp
    src/dropzone.h
    src/fileops.cpp
    src/fileops.h
    src/thumbnailer.cpp
    src/thumbnailer.h
    src/meshgeometry.cpp
    src/meshgeometry.h
)

qt_add_qml_module(filemanager
    URI FileManager
    VERSION 1.0
    # Kept flat: qt_add_qml_module derives type names from file names, and files
    # in subdirectories register in a way that is easy to get subtly wrong.
    QML_FILES
        qml/Main.qml
        qml/Lazy.qml
        qml/ThisPC.qml
        qml/Sidebar.qml
        qml/Breadcrumb.qml
        qml/CommandBar.qml
        qml/FileView.qml
        qml/DropzonePanel.qml
        qml/DetailsPanel.qml
        qml/MenuEntry.qml
        qml/MenuSurface.qml
        qml/MenuQuickRow.qml
        qml/ProgressBubble.qml
        qml/BatchRenameDialog.qml
        qml/Pane.qml
        qml/TabStrip.qml
        qml/MoreOptionsMenu.qml
        qml/LetterDialog.qml
        qml/ViewMenu.qml
        qml/NewMenu.qml
        qml/CompressDialog.qml
        qml/PropertiesDialog.qml
        qml/SearchResults.qml
        qml/SplitHandle.qml
        qml/Sym.qml
        qml/ToolButton.qml
        qml/Chip.qml
        qml/Banner.qml
        qml/MuiIcon.qml
        qml/MediaViewer.qml
        qml/Picker.qml
)

qt_add_resources(filemanager "material_symbols"
    PREFIX "/icons/material-symbols"
    BASE "${CMAKE_CURRENT_SOURCE_DIR}/assets/material-symbols"
    FILES ${IXFM_MATERIAL_SYMBOLS}
)

set_target_properties(filemanager PROPERTIES OUTPUT_NAME infinityx-filemanager)

# The generated QML type registration file includes our headers by bare name,
# guarded by __has_include — without src/ on the include path it silently
# includes nothing and every registered type fails to resolve.
target_include_directories(filemanager PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/src)

target_link_libraries(filemanager PRIVATE
    Qt6::Core
    Qt6::Gui
    Qt6::Widgets
    Qt6::DBus
    Qt6::Qml
    Qt6::Quick
    Qt6::QuickControls2
    Qt6::Concurrent
    Qt6::Multimedia
    Qt6::Svg
    Qt6::Quick3D
    KF6::KIOCore
    KF6::KIOGui
    KF6::KIOWidgets
    KF6::Solid
    KF6::CoreAddons
    KF6::Archive
    KF6::Service
)

# Romanian, German, Spanish and Russian (and any later language):
# i18n/filemanager_<lang>.ts compiled into the binary under :/i18n.
# `cmake --build . --target update_translations` re-scans.
qt_add_translations(filemanager
    TS_FILES
        i18n/filemanager_ro.ts
        i18n/filemanager_de.ts
        i18n/filemanager_es.ts
        i18n/filemanager_ru.ts
    RESOURCE_PREFIX /i18n
    LUPDATE_OPTIONS -source-language en
)

# The command-line fast path ("infinityx-filemanager-launch <folder>"): forwards to
# the running File Manager without loading Qt, or becomes the real binary next to
# it. See src/launcher.c.
find_package(PkgConfig REQUIRED)
pkg_check_modules(SYSTEMD REQUIRED IMPORTED_TARGET libsystemd)
add_executable(filemanager_launch src/launcher.c)
set_target_properties(filemanager_launch PROPERTIES OUTPUT_NAME infinityx-filemanager-launch)
target_link_libraries(filemanager_launch PRIVATE PkgConfig::SYSTEMD)
target_compile_options(filemanager_launch PRIVATE -O2 -Wall -Wextra)

# --- Installation -----------------------------------------------------------
include(GNUInstallDirs)

option(IXFM_INSTALL_FILEMANAGER1_SERVICE
    "Also install a D-Bus activation file for org.freedesktop.FileManager1 (\"Show in folder\" requests). \
Off by default: other file managers ship a file with the same name."
    OFF)

install(TARGETS filemanager filemanager_launch RUNTIME DESTINATION ${CMAKE_INSTALL_BINDIR})

# The second entry gives the Open/Save dialogs (app id org.infinityx.filemanager.picker) a name and an icon.
install(FILES packaging/org.infinityx.filemanager.desktop packaging/org.infinityx.filemanager.picker.desktop
    DESTINATION ${CMAKE_INSTALL_DATAROOTDIR}/applications)
install(FILES assets/org.infinityx.filemanager.svg
    DESTINATION ${CMAKE_INSTALL_DATAROOTDIR}/icons/hicolor/scalable/apps)
install(FILES assets/org.infinityx.filemanager-symbolic.svg
    DESTINATION ${CMAKE_INSTALL_DATAROOTDIR}/icons/hicolor/symbolic/apps)

# D-Bus activation files carry the absolute path of the binary, so they are
# generated from templates.
set(IXFM_BINARY "${CMAKE_INSTALL_FULL_BINDIR}/infinityx-filemanager")
set(IXFM_GENERATED "${CMAKE_CURRENT_BINARY_DIR}/packaging")
configure_file(packaging/org.infinityx.filemanager.service.in
    "${IXFM_GENERATED}/org.infinityx.filemanager.service" @ONLY)
configure_file(packaging/org.freedesktop.impl.portal.desktop.infinityx-filemanager.service.in
    "${IXFM_GENERATED}/org.freedesktop.impl.portal.desktop.infinityx-filemanager.service" @ONLY)
install(FILES
    "${IXFM_GENERATED}/org.infinityx.filemanager.service"
    "${IXFM_GENERATED}/org.freedesktop.impl.portal.desktop.infinityx-filemanager.service"
    DESTINATION ${CMAKE_INSTALL_DATAROOTDIR}/dbus-1/services)
if(IXFM_INSTALL_FILEMANAGER1_SERVICE)
    configure_file(packaging/org.freedesktop.FileManager1.service.in
        "${IXFM_GENERATED}/org.freedesktop.FileManager1.service" @ONLY)
    install(FILES "${IXFM_GENERATED}/org.freedesktop.FileManager1.service"
        DESTINATION ${CMAKE_INSTALL_DATAROOTDIR}/dbus-1/services)
endif()

# File-chooser portal backend description (xdg-desktop-portal reads it).
install(FILES packaging/infinityx-filemanager.portal
    DESTINATION ${CMAKE_INSTALL_DATAROOTDIR}/xdg-desktop-portal/portals)

install(FILES LICENSE NOTICE
    DESTINATION ${CMAKE_INSTALL_DATAROOTDIR}/licenses/${PROJECT_NAME})
