#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Project InfinityX Desktop contributors
# Automated checks for a File Manager build. Everything runs offscreen in its own process
# (--standalone / test hooks): no window appears and the running File Manager is not involved.
# Usage: tools/test.sh [path to infinityx-filemanager binary]   (default: build-dev/infinityx-filemanager)
set -u
bin="$(realpath "${1:-build-dev/infinityx-filemanager}")"
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export QT_QPA_PLATFORM=offscreen
# Own settings: the checks must not depend on (or touch) the user's preferences.
export XDG_CONFIG_HOME="$T/cfg"; mkdir -p "$T/cfg/infinityx"
pass=0; fail=0
ok() { echo "  ok   $1"; pass=$((pass + 1)); }
bad() { echo "  FAIL $1"; fail=$((fail + 1)); }
check() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1 (got: $2 | want: $3)"; fi; }
listing() { (cd "$1" && for f in *; do printf '%s=%s;' "$f" "$(cat "$f")"; done); }
seed() { rm -rf "$1"; mkdir -p "$1"; for f in "x (1).txt" "x (2).txt" zeta.md; do printf '%s' "$f" > "$1/$f"; done; }

echo "batch rename"
D=$T/br; seed "$D"
timeout 5 "$bin" --test-batch-rename "x|keep|$D/x (2).txt|$D/zeta.md|$D/x (1).txt" >/dev/null 2>&1
check "names overlap, contents follow" "$(listing "$D")" "x (1).txt=x (2).txt;x (2).md=zeta.md;x (3).txt=x (1).txt;"
seed "$D"
timeout 5 "$bin" --test-batch-rename "x|undo|$D/x (2).txt|$D/zeta.md|$D/x (1).txt" >/dev/null 2>&1
check "undo restores every name" "$(listing "$D")" "x (1).txt=x (1).txt;x (2).txt=x (2).txt;zeta.md=zeta.md;"
check "no temporary names left" "$(ls -a "$D" | grep -c filemanager-rename)" "0"

echo "copy"
mkdir -p "$T/src" "$T/dst"; head -c 3000000 /dev/urandom > "$T/src/blob.bin"
timeout 6 "$bin" --test-copy "$T/src/blob.bin|$T/dst" >/dev/null 2>&1
check "copied file is identical" "$(sha256sum < "$T/dst/blob.bin" 2>/dev/null)" "$(sha256sum < "$T/src/blob.bin")"
check "source still there" "$(ls "$T/src")" "blob.bin"

echo "windows render"
colors() { python3 -I -c 'import sys
from PIL import Image
print(len(Image.open(sys.argv[1]).convert("RGB").resize((160, 100)).getcolors(20000) or []))' "$1" 2>/dev/null || echo 0; }
mkdir -p "$T/view"; touch "$T/view/a.txt" "$T/view/b.png"
IXFM_SNAPSHOT=$T/main.png IXFM_SNAPSHOT_DELAY=1500 timeout 5 "$bin" --standalone "$T/view" >/dev/null 2>&1
[ "$(colors "$T/main.png")" -gt 30 ] && ok "main window draws" || bad "main window is blank"
IXFM_SNAPSHOT=$T/select.png IXFM_SNAPSHOT_DELAY=1500 timeout 5 "$bin" --standalone --select "$T/view/a.txt" >/dev/null 2>&1
cmp -s "$T/main.png" "$T/select.png" && bad "selection is not shown" || ok "selection changes the picture"
IXFM_PICKER_TEST=save IXFM_SNAPSHOT=$T/picker.png IXFM_SNAPSHOT_DELAY=1500 timeout 5 "$bin" --portal >/dev/null 2>&1
[ "$(colors "$T/picker.png")" -gt 30 ] && ok "file-chooser dialog draws" || bad "file-chooser dialog is blank"

echo "sorting"
mkdir -p "$T/sort"
touch -d 2026-01-01 "$T/sort/a-old.txt"; touch -d 2026-06-01 "$T/sort/b-mid.txt"; touch -d 2026-12-01 "$T/sort/c-new.txt"
shot() { printf '[view]\nsortKey=%s\nsortAscending=%s\n' "$1" "$2" > "$T/cfg/infinityx/filemanager.conf"
         IXFM_SNAPSHOT=$T/full.png IXFM_SNAPSHOT_DELAY=1500 timeout 5 "$bin" --standalone "$T/sort" >/dev/null 2>&1
         # Only the file area: the toolbar names the sort key and would always differ.
         python3 -I -c 'import sys
from PIL import Image
i = Image.open(sys.argv[1]); i.crop((240, 130, i.width, i.height - 40)).save(sys.argv[2])' "$T/full.png" "$T/$3.png"; }
shot 0 true name-up; shot 2 true date-up; shot 2 false date-down; shot 0 false name-down
# Dates were made to follow the names: date order must equal name order, both ways.
cmp -s "$T/name-up.png" "$T/date-up.png" && ok "date ascending = oldest first" || bad "date ascending is wrong"
cmp -s "$T/name-down.png" "$T/date-down.png" && ok "date descending = newest first" || bad "date descending is wrong"
cmp -s "$T/date-up.png" "$T/date-down.png" && bad "saved sort order is ignored" || ok "saved sort order is applied"
rm -f "$T/cfg/infinityx/filemanager.conf"

# From here on: a private session bus when there is one, so KIO's announcements
# (renames, new files) never reach a running File Manager, and private data dirs.
export XDG_DATA_HOME="$T/data"; mkdir -p "$T/data"
iso() { if command -v dbus-run-session >/dev/null; then dbus-run-session -- "$@"; else "$@"; fi; }

echo "new folder"
# A folder named with '%' and spaces, as in a real session. Create, rename at once,
# and open it under its old name while the rename is in flight (a second Enter, a
# double-click): KIO used to abort the whole process on that last step.
# Big enough that the listing is still running when the rename is announced.
NF="$T/Folder %Temp%/with space"; mkdir -p "$NF"
python3 -I -c 'import sys
for i in range(3000): open("%s/f%d.png" % (sys.argv[1], i), "w").close()' "$NF"
QT_FORCE_STDERR_LOGGING=1 timeout 20 bash -c 'source /dev/stdin' > "$T/nf.log" 2>&1 <<EOS
$(declare -f iso)
iso "$bin" --test-new-folder "$NF|New folder|Something else|enter"
EOS
nfrc=$?
check "process survives create + rename + open" "$nfrc" "0"
# (dbus-run-session hides an abort in its own exit status; the log shows it.)
[ -d "$NF/Something else" ] && ok "folder created and renamed" || bad "folder was not created/renamed"
grep -q "HUH\|unexpected happened" "$T/nf.log" && bad "KIO consistency abort in the log" || ok "no KIO abort in the log"

echo "dropzone"
DZ=$T/dz; mkdir -p "$DZ"; touch "$DZ/one.png" "$DZ/Screenshots (1) Über.png"
dz() { rm -f "$T/data/infinityx/filemanager/dropzone.json"
       timeout 8 bash -c 'source /dev/stdin' > /dev/null 2>&1 <<EOS
$(declare -f iso)
iso "$bin" --test-dropzone "$1"
EOS
       cat "$T/data/infinityx/filemanager/dropzone.json" 2>/dev/null; }
check "a dropped file is staged" "$(dz "drop|$DZ/one.png" | grep -c 'one.png')" "1"
check "name with spaces and non-ASCII is staged" "$(dz "drop|$DZ/Screenshots (1) Über.png" | grep -c 'Screenshots')" "1"
check "same file twice in one drop: staged once" "$(dz "drop|$DZ/one.png|$DZ/one.png" | grep -o 'one.png' | wc -l)" "1"
check "a missing file is refused" "$(dz "drop|$DZ/missing.png")" ""
check "a file on the phone (ftp) is staged" "$(dz "drop|ftp://127.0.0.1:2121/DCIM/Screenshots/a.png" | grep -c 'DCIM')" "1"
# A tray saved earlier must refuse the same file again.
mkdir -p "$T/data/infinityx/filemanager"; printf '["%s"]' "$(python3 -c 'import sys,urllib.parse;print("file://"+urllib.parse.quote(sys.argv[1]))' "$DZ/one.png")" > "$T/data/infinityx/filemanager/dropzone.json"
timeout 8 bash -c 'source /dev/stdin' >/dev/null 2>&1 <<EOS
$(declare -f iso)
iso "$bin" --test-dropzone "drop|$DZ/one.png|$DZ/Screenshots (1) Über.png"
EOS
check "saved tray: duplicate refused, new file added" "$(grep -o '\.png' "$T/data/infinityx/filemanager/dropzone.json" | wc -l)" "2"

echo "launching executables"
EX=$T/ex; mkdir -p "$EX"
if command -v gcc >/dev/null; then
  printf '#include <stdio.h>\nint main(void){FILE*f=fopen("%s/witness","w");if(f){fputs("ran",f);fclose(f);}return 0;}\n' "$EX" > "$EX/w.c"
  gcc -o "$EX/Prog.AppImage" "$EX/w.c" && cp "$EX/Prog.AppImage" "$EX/NoBit.AppImage" && chmod -x "$EX/NoBit.AppImage"
  open() { rm -f "$EX/witness"
           timeout 6 bash -c 'source /dev/stdin' >/dev/null 2>&1 <<EOS
$(declare -f iso)
iso "$bin" --test-open "$1"
EOS
           [ -e "$EX/witness" ] && echo ran || echo not-run; }
  check "executable AppImage starts on double-click" "$(open "$EX/Prog.AppImage")" "ran"
  check "without the execute bit nothing runs silently" "$(open "$EX/NoBit.AppImage")" "not-run"
  check "a remote executable never runs" "$(open "ftp://127.0.0.1:1/x/Prog.AppImage")" "not-run"
else
  echo "  skip (no gcc)"
fi

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
