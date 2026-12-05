#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Project InfinityX Desktop contributors
# How long from "infinityx-filemanager <folder>" to the first frame on screen, for any File Manager build.
# Runs in a virtual KWin session with its own D-Bus (nothing shows on the live desktop,
# the running File Manager is not involved). Timing comes from the Wayland protocol log of the
# File Manager process: first buffer commit after each request.
# Usage: tools/bench-open.sh <path to infinityx-filemanager binary>
set -u
bin="$(realpath "$1")"
T=$(mktemp -d); R=$(mktemp -d "${XDG_RUNTIME_DIR:-/tmp}/fmbench.XXXX"); chmod 700 "$R"
cat > "$T/session.sh" <<EOS
#!/bin/bash
now() { date +%s%3N; }
# cold: first launch becomes the session's File Manager
echo "cold \$(now)" >> $T/requests
WAYLAND_DEBUG=1 "$bin" "\$(xdg-user-dir DOCUMENTS)" 2>$T/wl.log &
pid=\$!   # this session's File Manager only: never look processes up by name (the live File Manager has the same one)
sleep 4
for dir in "\$(xdg-user-dir DOWNLOAD)" /usr/share "\$(xdg-user-dir PICTURES)" /etc "\$HOME"; do
    echo "warm \$(now)" >> $T/requests
    t=\$(now); "$bin" "\$dir" 2>/dev/null; echo \$(( \$(now) - t )) >> $T/launcher
    sleep 2
done
grep -E '^(Pss):' /proc/\$pid/smaps_rollup > $T/mem
kill \$pid
EOS
chmod +x "$T/session.sh"
env -i HOME="$HOME" PATH=/usr/bin:/bin LANG="${LANG:-C.UTF-8}" XDG_RUNTIME_DIR="$R" QT_QPA_PLATFORM=wayland \
    timeout -k 3 60 dbus-run-session -- kwin_wayland --virtual --no-lockscreen --socket wl-fmbench \
    --width 1920 --height 1080 --exit-with-session "$T/session.sh" >"$T/kwin.log" 2>&1
python3 -I - "$T" <<'PY'
import re, sys
T = sys.argv[1]
reqs = [(l.split()[0], int(l.split()[1])) for l in open(T + "/requests")]
# WAYLAND_DEBUG stamps are UTC wall-clock "[HH:MM:SS.micro]"
commits, attached = [], set()
for line in open(T + "/wl.log", errors="replace"):
    m = re.match(r"\[(\d+):(\d+):(\d+)\.(\d+)\]\s+(?:\{[^}]*\}\s*)?-> wl_surface[@#](\d+)\.(attach|commit)\((.*)\)", line)
    if not m:
        continue
    h, mi, sec, micro = (int(m.group(i)) for i in range(1, 5))
    stamp = ((h * 60 + mi) * 60 + sec) * 1000 + micro // 1000
    surf, what, args = m.group(5), m.group(6), m.group(7)
    if what == "attach" and not args.startswith("nil"):
        attached.add(surf)
    elif what == "commit" and surf in attached:
        commits.append((stamp, surf))
seen, out = set(), []
for kind, at in reqs:
    at %= 86400000
    first = next(((s, surf) for s, surf in commits if s >= at and surf not in seen), None)
    if first:
        seen.add(first[1])
        out.append(f"{kind} {first[0] - at} ms")
    else:
        out.append(f"{kind} ?")
print("request -> first frame:", ", ".join(out))
print("launcher command ms:", " ".join(open(T + "/launcher").read().split()))
print("memory with 6 windows:", open(T + "/mem").read().strip())
PY
rm -rf "$T" "$R"
