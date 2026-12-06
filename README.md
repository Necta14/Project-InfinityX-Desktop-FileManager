# File Manager

The file manager of the [Project InfinityX Desktop](https://github.com/Necta14/Project-InfinityX-Desktop),
an unofficial community desktop styled after the Project Infinity X Android ROM (not affiliated with
the Project Infinity X team). It is a Qt 6 / QML application
(C++20) built on KDE Frameworks 6 (KIO, Solid, KArchive) and works on any Wayland desktop.
It aims at the speed and the ease of Windows Explorer while keeping what Linux file managers
do well: KIO locations, the trash, mounts and service menus.

- Executable: `infinityx-filemanager`
- Application id (desktop file, icon, D-Bus name): `org.infinityx.filemanager`
- Licence: Apache-2.0 (see [LICENSE](LICENSE) and [NOTICE](NOTICE))

> The user interface is available in English, Romanian, German, Spanish and Russian, chosen
> from the desktop locale. Source strings, code comments and documentation are English.
> Translations live in `i18n/filemanager_<lang>.ts`; see **Translations** below to fix or add one.

## Features

- **Tabs and split view.** Several tabs per window, each can be split into two panes
  (`Ctrl+T`, `Ctrl+W`, `Ctrl+Tab`, `F3`). One process serves any number of windows; a second
  launch hands its request to the running instance, so new windows open almost instantly.
- **This PC view.** The start page lists the system disk and every storage volume known to
  Solid, Windows style with drive letters (kept in `~/.config/thispc/letters.ini`), free-space
  bars, mounting and unmounting.
- **Views.** Details, list, tiles and icon views in several sizes; sorting and grouping by
  name, date (modified, created, opened), size, type or extension; folders first; hidden
  files; a details pane; a breadcrumb bar that turns into an editable path (`Ctrl+L`).
- **Instant search.** An in-memory name index of your home directory gives results as you
  type (`Ctrl+F`), with a small query syntax (see `src/searchindex.h`).
- **Dropzone.** A persistent staging tray: collect files from many folders over time, then
  move or copy the whole pile to one destination in one step. The tray survives restarts.
- **Built-in viewers.** `Space` opens a quick look: images, video and audio (Qt Multimedia),
  and 3D models (glTF through Qt Quick 3D; STL and OBJ through a small built-in reader).
- **Thumbnails.** Content previews through KIO's preview jobs, which share the desktop's
  thumbnail cache; which file types get one depends on the installed thumbnailer plugins
  (for example `kdegraphics-thumbnailers`, `ffmpegthumbs`).
- **Archives.** Compress and extract archives (7z, zip, rar, tar, gz, bz2 and more), with
  passwords where the format has them, through `7z` and `bsdtar`, with progress and cancel.
- **Trash.** Move to trash, browse and restore through KIO (`trash:/`), permanent delete
  with `Shift+Del`.
- **Cloud mounts.** Folders on rclone mounts show OneDrive-style sync badges (online-only,
  available offline) read from rclone's VFS cache.
- **Phone as a location.** An Android phone running the companion *Phone Hub* app appears as
  a place in the sidebar: files are reached over an FTP service on the phone, forwarded
  through `adb`, and "Send to phone" is available from the context menu.
- **File operations.** Copy, cut, paste with conflict handling, undo (`Ctrl+Z`), batch rename
  with preview and undo, new folders and empty documents (OOXML and plain text templates),
  properties dialog, "open terminal here", service menus from other applications
  (`share/kio/servicemenus`, KFileItemAction plugins).
- **File-chooser portal.** `infinityx-filemanager --portal` serves
  `org.freedesktop.impl.portal.FileChooser`, so other applications get this file manager's
  Open and Save dialogs.
- **Theming.** A Material You palette; if `~/.local/state/quickshell/user/generated/colors.json`
  exists (written by the Project InfinityX shell through matugen) it is followed live, light
  or dark, otherwise built-in colours are used. Icons come from the active icon theme; the
  interface symbols are bundled Material Symbols.
- **Translations.** English, Romanian, German, Spanish and Russian, loaded from the desktop
  locale (for example `de_AT` falls back to `de`). To fix a string, edit the matching
  `i18n/filemanager_<lang>.ts` (Qt Linguist or a text editor) and rebuild: the build compiles
  the `.ts` files into the binary. To add a language, run
  `lupdate -no-obsolete -source-language en src qml -ts i18n/filemanager_<lang>.ts`, add the file
  to `qt_add_translations` in `CMakeLists.txt`, and translate every message. After changing
  source strings, refresh all files with `cmake --build . --target update_translations`.

## Requirements

Build time (CMake >= 3.20, a C++20 compiler and a C99 compiler):

| Used in `CMakeLists.txt` | Arch Linux package |
| --- | --- |
| Qt6 `Core Gui Widgets DBus Concurrent` (6.5 or newer) | `qt6-base` |
| Qt6 `Qml Quick QuickControls2` | `qt6-declarative` |
| Qt6 `Multimedia` | `qt6-multimedia` (plus a backend, e.g. `qt6-multimedia-ffmpeg`) |
| Qt6 `Svg` | `qt6-svg` |
| Qt6 `Quick3D` | `qt6-quick3d` |
| Qt6 `LinguistTools` | `qt6-tools` |
| KF6 `KIO` (KIOCore, KIOGui, KIOWidgets) | `kio` |
| KF6 `Solid` | `solid` |
| KF6 `CoreAddons` | `kcoreaddons` |
| KF6 `Archive` | `karchive` |
| KF6 `Service` | `kservice` |
| `libsystemd` (through pkg-config, for the launcher) | `systemd-libs` |
| build tools | `cmake`, `pkgconf`, `gcc` (or clang) |

Optional at run time; each feature degrades gracefully when its tool is missing:

| Feature | Tool (Arch package) |
| --- | --- |
| 7z, zip, rar archives | `7z` (`p7zip` or `7zip`) |
| tar family archives | `bsdtar` (`libarchive`) |
| Phone location | `adb` (`android-tools`) and the Phone Hub app on the phone |
| Cloud sync badges | `rclone` mounts |
| Trash, `remote:/` and other KIO locations | `kio-extras` |
| "Open terminal here" | `xdg-terminal-exec`, or one of kitty, foot, alacritty, konsole |
| Disk tools in This PC | `gnome-disk-utility` |

## Building and installing

On Arch-based distributions the quickest way is the package recipe in `packaging/arch/PKGBUILD`:
copy it into an empty folder and run `makepkg -si`. It builds the `main` branch and installs
the `infinityx-filemanager` package (binary, desktop entries, D-Bus and portal files under `/usr`).
The manual build is described below.

> **Build from a path without spaces.** Qt's translation build step fails when the source
> directory path contains a space; clone into a path without spaces.


```sh
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/usr
cmake --build build
sudo cmake --install build        # or: DESTDIR=pkgdir cmake --install build
```

CMake option:

| Option | Default | Meaning |
| --- | --- | --- |
| `IXFM_INSTALL_FILEMANAGER1_SERVICE` | `OFF` | Also install an activation file for `org.freedesktop.FileManager1` (see below). It is off because other file managers ship a file with the same name. |

`cmake --build build --target update_translations` re-scans the sources for
`i18n/filemanager_<lang>.ts`; to add a language, list its `.ts` file in `qt_add_translations`.

`cmake --install` puts these files under the prefix (all paths relative to it):

| File | Destination |
| --- | --- |
| `infinityx-filemanager` (the application) | `bin/` |
| `infinityx-filemanager-launch` (optional fast path, see below) | `bin/` |
| `org.infinityx.filemanager.desktop` | `share/applications/` |
| `org.infinityx.filemanager.svg`, `org.infinityx.filemanager-symbolic.svg` | `share/icons/hicolor/scalable/apps/`, `share/icons/hicolor/symbolic/apps/` |
| `org.infinityx.filemanager.service` (D-Bus activation, starts `--daemon`) | `share/dbus-1/services/` |
| `org.freedesktop.impl.portal.desktop.infinityx-filemanager.service` (starts `--portal`) | `share/dbus-1/services/` |
| `infinityx-filemanager.portal` | `share/xdg-desktop-portal/portals/` |
| `org.freedesktop.FileManager1.service` (only with the option above) | `share/dbus-1/services/` |
| `LICENSE`, `NOTICE` | `share/licenses/infinityx-filemanager/` |

The D-Bus service files are generated from templates in `packaging/` and contain the absolute
path of the installed binary, so install with the final `CMAKE_INSTALL_PREFIX`.

Run `gtk-update-icon-cache -f /usr/share/icons/hicolor` (or your distribution's hook) after
installing the icons.

## Integration with the system

**Default file manager.** After installing, make it the handler of folders:

```sh
xdg-mime default org.infinityx.filemanager.desktop inode/directory
```

**D-Bus.** The first instance claims `org.infinityx.filemanager` on the session bus and also
serves the standard `org.freedesktop.FileManager1` interface (`ShowFolders`, `ShowItems`,
`ShowItemProperties`), which is what "Show in folder" in browsers and chat clients calls.
`org.infinityx.filemanager.service` lets the bus start a windowless instance on demand. With
`-DIXFM_INSTALL_FILEMANAGER1_SERVICE=ON` the bus also starts it when somebody calls
`org.freedesktop.FileManager1` and no file manager is running; without it that name is
whichever file manager owns it, and a running instance takes it over while it lives.

**File-chooser portal.** The dialogs live in the file manager's process, so there is one
warm engine for both. The portal backend is described by `infinityx-filemanager.portal` and
started by its D-Bus service file. To use it, point `xdg-desktop-portal` at it, for example in
`~/.config/xdg-desktop-portal/portals.conf` (or `<desktop>-portals.conf`):

```ini
[preferred]
default=gtk
org.freedesktop.impl.portal.FileChooser=infinityx-filemanager
```

then restart `xdg-desktop-portal`. The dialogs use the window class
`org.infinityx.filemanager.picker`, so a compositor rule can float them.

**The `infinityx-filemanager-launch` command.** Starting the real binary loads Qt and KIO
before it can hand a request to a running instance. The launcher links only `libsystemd`,
makes the D-Bus call and exits, and runs `infinityx-filemanager` (next to it) when nobody
answers. It is optional; use it for the command line or key bindings where start-up time
matters.

## Usage

```
infinityx-filemanager [--select] [--properties] [--daemon] [--portal] [--standalone]
                      [--new-window] [path|url ...]
```

| Option | Meaning |
| --- | --- |
| `path`, `url` | Open a window at each location; relative paths resolve against the current directory. |
| `--select` | Open each item's folder with the item selected. |
| `--properties` | Show each item's Properties dialog. |
| `--daemon` | Start without a window (D-Bus activation). |
| `--portal` | Serve the file-chooser portal (D-Bus activation of the portal name). |
| `--standalone` | No D-Bus: neither forward to nor serve other instances (tests, snapshots). |
| `--new-window` | Accepted for compatibility; every request opens a window anyway. |

Development hooks, implying `--standalone`; the next argument is `"a|b|..."`:
`--test-copy`, `--test-extract`, `--test-send-phone`, `--test-batch-rename`,
`--test-new-folder`, `--test-dropzone`, `--test-open` (see `qml/Main.qml` and
`tools/test.sh` for the argument formats).

### Environment variables

| Variable | Effect |
| --- | --- |
| `IXFM_SNAPSHOT=/path/shot.png` | Save a screenshot of the window after a delay (use with `QT_QPA_PLATFORM=offscreen`). |
| `IXFM_SNAPSHOT_DELAY` | Delay in milliseconds for the snapshot (default 2500). |
| `IXFM_IDLE_MS` | How long the process stays alive with no window before it exits. |
| `IXFM_PICKER_TEST=open\|save` | Open one portal dialog with no caller, in its own process. |
| `IXFM_TIMING` | Log how long building the directory listing takes. |
| `IXFM_SHOWCASE=1\|0` | Force showcase mode on or off, whatever the desktop's switch says (see below). |
| `XDG_ACTIVATION_TOKEN` | Read at start-up so the compositor can raise the window. |

### Settings and data

Preferences are stored through `QSettings` (organisation `infinityx`, application
`filemanager`: `~/.config/infinityx/filemanager.conf`); the Dropzone tray is in
`~/.local/share/infinityx/filemanager/dropzone.json`. On the first start, settings saved by
earlier builds under a previous name are copied over once.

### Showcase mode

For screenshots and screen recordings. In showcase mode the File Manager shows nothing
personal:

- **A demo home folder.** "Home" is `~/.local/share/infinityx/showcase/home`, with the fixed
  folders Desktop, Documents, Downloads, Music, Pictures and Videos. `tools/showcase-home.py`
  fills it with made-up sample files (text, pictures, PDFs, an archive, short sounds and a
  clip). The path bar shows it as "This PC > Home", and search covers only this folder.
- **Generic drive names.** Volume labels are not shown: drives are "Local Disk",
  "Removable Disk" or "DVD Drive", with their letters.
- **Separate state.** Pinned folders, remembered tabs and the Dropzone tray are kept in
  `filemanager-showcase.conf` and `~/.local/share/infinityx/filemanager-showcase/`, apart
  from the real ones. The look of the views is copied over once.

It is switched on by `showcase.enable` in the desktop's `~/.config/infinityx/config.json`
(Settings > Security & privacy > Showcase mode in Project InfinityX Desktop), or by
`IXFM_SHOWCASE=1` for the File Manager alone. The mode belongs to the whole process, so when
the switch flips, the running File Manager exits (open windows close) and the next request
starts it in the new mode.

Limits: the process runs with `HOME` pointing at the demo home (settings, data, caches and
the palette stay in their real places), and applications opened from it inherit that. The
Trash is the real one. Once a drive is opened, its mount path still contains its label.
The Open/Save dialogs of other applications also start in the demo home while the mode is on.

## Tests

```sh
tools/test.sh [path to the infinityx-filemanager binary]    # default: build-dev/infinityx-filemanager
```

The script runs offscreen, in its own process, with private configuration and data
directories and (when available) its own session bus, so it neither shows a window nor
touches a running instance or your settings. It covers batch rename, copy, new folder,
window rendering (including the portal dialog), sorting, the Dropzone and launching
executables.
`tools/bench-open.sh` measures the time to the first frame in a virtual KWin session.

## Repository layout

| Path | Contents |
| --- | --- |
| `src/` | C++ sources (models, file operations, archiver, D-Bus, portal, launcher) |
| `qml/` | QML user interface (QML module `FileManager`) |
| `i18n/` | Translations (`filemanager_ro.ts`) and the table used to fill it |
| `assets/` | Application icon, bundled Material Symbols (`material-symbols/`), MUI icons (`mui/`) |
| `packaging/` | Desktop file, portal description and D-Bus service templates |
| `tools/` | Test and benchmark scripts, helper scripts for the icon sets and translations |

## Credits and licences

Copyright 2026 Project InfinityX Desktop contributors. Licensed under the
[Apache License, Version 2.0](LICENSE).

Bundled third-party material (details in [NOTICE](NOTICE)):

- Google **Material Symbols**, `assets/material-symbols/` - Apache-2.0
- **MUI icons**, `assets/mui/` - MIT

Built on Qt 6 and KDE Frameworks 6, used as system libraries.
