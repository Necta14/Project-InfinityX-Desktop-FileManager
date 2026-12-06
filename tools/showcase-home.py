#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Project InfinityX Desktop contributors
"""Fills the demo home of showcase mode with made-up sample files.

    tools/showcase-home.py            # $XDG_DATA_HOME/infinityx/showcase/home
    tools/showcase-home.py DIR        # another folder

Showcase mode (docs/showcase.md) makes the File Manager browse this folder
instead of the real home. Existing files are never overwritten or removed.
Pictures need Pillow; sounds and the video clip need ffmpeg. What is missing is
skipped with a note.
"""
import json
import os
import random
import shutil
import subprocess
import sys
import zipfile
from pathlib import Path

try:
    from PIL import Image, ImageFilter
except ImportError:
    Image = None


def default_home() -> Path:
    data = os.environ.get("XDG_DATA_HOME") or os.path.expanduser("~/.local/share")
    return Path(data) / "infinityx" / "showcase" / "home"


def write(path: Path, text: str) -> None:
    if path.exists():
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8")


def gradient(seed: int, size=(1920, 1200)):
    """A soft mesh gradient: a few related colours on a tiny grid, scaled up and blurred."""
    rng = random.Random(seed)
    hue = rng.random()
    small = Image.new("HSV", (3, 2))
    for x in range(3):
        for y in range(2):
            h = (hue + rng.uniform(-0.09, 0.09)) % 1.0
            small.putpixel((x, y), (int(h * 255), rng.randint(120, 200), rng.randint(150, 245)))
    big = small.convert("RGB").resize((size[0] // 8, size[1] // 8), Image.Resampling.BICUBIC)
    return big.filter(ImageFilter.GaussianBlur(18)).resize(size, Image.Resampling.BICUBIC)


def picture(path: Path, seed: int, size=(1920, 1200)) -> None:
    if path.exists() or Image is None:
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    img = gradient(seed, size)
    if path.suffix == ".pdf":
        img.resize((1240, 1754)).save(path, "PDF")
    elif path.suffix == ".png":
        img.save(path, "PNG", optimize=True)
    else:
        img.save(path, "JPEG", quality=88)


def ffmpeg(path: Path, *args: str) -> None:
    if path.exists() or not shutil.which("ffmpeg"):
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(["ffmpeg", "-v", "error", "-y", *args, str(path)], check=False)


def main() -> int:
    home = Path(sys.argv[1]) if len(sys.argv) > 1 else default_home()
    home.mkdir(parents=True, exist_ok=True)
    for name in ("Desktop", "Documents", "Downloads", "Music", "Pictures", "Videos", "Projects"):
        (home / name).mkdir(exist_ok=True)

    docs = home / "Documents"
    write(docs / "Meeting notes.md", "# Meeting notes\n\n- Review the release checklist\n- Pick the wallpaper set\n- Plan the next sprint\n")
    write(docs / "Travel plan.md", "# Travel plan\n\n1. Book the train\n2. Reserve the cabin\n3. Pack the camera\n")
    write(docs / "Reading list.txt", "The Design of Everyday Things\nA Pattern Language\nThinking in Systems\n")
    write(docs / "Budget 2026.csv", "month,income,expenses\nJanuary,3200,2100\nFebruary,3200,1950\nMarch,3400,2300\n")
    write(docs / "Recipes" / "Lemon cake.md", "# Lemon cake\n\nFlour, sugar, eggs, butter, two lemons. Bake 40 minutes at 180 °C.\n")
    write(docs / "Recipes" / "Tomato soup.md", "# Tomato soup\n\nTomatoes, onion, garlic, basil. Simmer 25 minutes and blend.\n")
    picture(docs / "Annual report.pdf", 21)
    picture(docs / "Invoices" / "Invoice 0001.pdf", 22)
    picture(docs / "Invoices" / "Invoice 0002.pdf", 23)

    pics = home / "Pictures"
    names = ["Aurora", "Dunes", "Lagoon", "Meadow", "Nebula", "Orchard", "Sunrise", "Tide"]
    for i, name in enumerate(names):
        picture(pics / f"{name}.jpg", 100 + i)
    for i, name in enumerate(["Dawn", "Dusk", "Midnight", "Noon"]):
        picture(pics / "Wallpapers" / f"{name}.jpg", 200 + i, (2560, 1440))
    for i in range(3):
        picture(pics / "Screenshots" / f"Screenshot {i + 1}.png", 300 + i, (1280, 720))

    downloads = home / "Downloads"
    write(downloads / "dataset.json", json.dumps({"items": [{"id": i, "value": i * i} for i in range(8)]}, indent=2) + "\n")
    write(downloads / "release-notes.txt", "Version 1.0\n- First public release\n")
    picture(downloads / "User guide.pdf", 24)
    archive = downloads / "photos.zip"
    if not archive.exists() and Image is not None:
        with zipfile.ZipFile(archive, "w", zipfile.ZIP_DEFLATED) as z:
            for name in names[:3]:
                z.write(pics / f"{name}.jpg", f"{name}.jpg")

    write(home / "Desktop" / "Notes.txt", "Things to try:\n- split view\n- the Dropzone\n- quick preview\n")

    project = home / "Projects" / "website"
    write(project / "README.md", "# Website\n\nA small static site.\n")
    write(project / "index.html", "<!doctype html>\n<title>Hello</title>\n<link rel=\"stylesheet\" href=\"style.css\">\n<h1>Hello</h1>\n")
    write(project / "style.css", "body { font-family: sans-serif; margin: 4rem; }\n")
    write(home / "Projects" / "scripts" / "backup.sh", "#!/bin/sh\n# copy the documents to the backup drive\nrsync -a ~/Documents/ /mnt/backup/Documents/\n")
    write(home / "Projects" / "scripts" / "resize.py", "from PIL import Image\n\nImage.open('in.jpg').resize((800, 500)).save('out.jpg')\n")

    music = home / "Music"
    for i, (name, freq) in enumerate([("Morning", 330), ("Afternoon", 392), ("Evening", 262)]):
        ffmpeg(music / f"{name}.ogg", "-f", "lavfi", "-i", f"sine=frequency={freq}:duration=6", "-c:a", "libvorbis", "-q:a", "2")
    ffmpeg(home / "Videos" / "Gradient loop.mp4", "-f", "lavfi", "-i", "gradients=size=1280x720:duration=6:speed=0.02",
           "-pix_fmt", "yuv420p", "-c:v", "libx264", "-preset", "veryfast")

    if Image is None:
        print("note: Pillow is not installed, so pictures and PDFs were skipped", file=sys.stderr)
    if not shutil.which("ffmpeg"):
        print("note: ffmpeg is not installed, so sounds and the video clip were skipped", file=sys.stderr)
    print(f"demo home ready: {home} ({sum(1 for p in home.rglob('*') if p.is_file())} files)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
