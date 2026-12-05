#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Project InfinityX Desktop contributors
"""Fill i18n/filemanager_ro.ts from a {source: translation} table (path given as argv[1]).

Usage: lupdate … && python3 tools/fill_ro.py table.py — reports anything left untranslated.
"""
import importlib.util, sys, xml.etree.ElementTree as ET
from pathlib import Path

spec = importlib.util.spec_from_file_location("table", sys.argv[1])
table = importlib.util.module_from_spec(spec); spec.loader.exec_module(table)
ts = Path(__file__).resolve().parents[1] / "i18n" / "filemanager_ro.ts"
tree = ET.parse(ts); missing = []
for m in tree.iter("message"):
    src = m.find("source").text; tr = m.find("translation")
    if tr.get("type") not in ("unfinished", None) or (tr.text and tr.get("type") is None and len(tr) == 0):
        continue
    if m.get("numerus") == "yes":
        forms = table.PLURAL.get(src)
        if not forms: missing.append(src); continue
        for c in list(tr): tr.remove(c)
        tr.text = None
        for f in forms: ET.SubElement(tr, "numerusform").text = f
    elif src in table.RO:
        tr.text = table.RO[src]
    else:
        missing.append(src); continue
    tr.attrib.pop("type", None)
tree.write(ts, encoding="utf-8", xml_declaration=True)
print("untranslated:", len(missing)); [print("  ", s) for s in missing]
