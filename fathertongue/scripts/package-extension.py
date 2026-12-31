"""Build a reproducible Chrome extension archive from an explicit set of files."""
import json
import re
import stat
import zipfile
from pathlib import Path

root = Path(__file__).resolve().parents[1]
dist = root / "dist"
ext = dist / "extension"
version = json.loads((ext / "manifest.json").read_text())["version"]
if (not re.fullmatch(r"[0-9]+(?:\.[0-9]+){2}", version)
        or version != json.loads((root / "package.json").read_text())["version"]):
    raise SystemExit("Extension and package versions must match")

licenses = {
    "LICENSE.txt": root.parent / "LICENSE",
    "THIRD_PARTY_NOTICES.txt": root / "node_modules/zod/LICENSE",
}
for name, original in licenses.items():
    data = (ext / name).read_bytes()
    if data != original.read_bytes() or b"Permission is hereby granted" not in data:
        raise SystemExit(f"Missing or stale license: {name}")

files = [
    "manifest.json", "INSTALL.txt", "options.html", "popup.html", "ui.css", "popup.css", "player.css", "player.html",
    "appearance.html", "appearance.js", "background.js", "content.js", "captions.js", "options.js", "popup.js", "player.js", *licenses,
]
for state in ("brand", "error", "hidden", "idle", "translated", "watching", "working"):
    for size in ((16, 32, 48, 128) if state == "brand" else (16, 32)):
        files.append(f"icons/{state}-{size}.png")
        if state != "brand":
            files.append(f"icons/{state}-dark-{size}.png")

archive = dist / f"fathertongue-extension-{version}.zip"
staging = archive.with_suffix(".zip.tmp")
with zipfile.ZipFile(staging, "w") as out:
    for name in sorted(files):
        path = ext / name
        if not path.is_file() or path.resolve() != path or not path.stat().st_size:
            raise SystemExit(f"Not a regular non-empty build output: {name}")
        entry = zipfile.ZipInfo(f"extension/{name}")
        entry.create_system = 3
        entry.external_attr = (stat.S_IFREG | 0o644) << 16
        out.writestr(entry, path.read_bytes(), compress_type=zipfile.ZIP_DEFLATED)
staging.replace(archive)
print(archive.name)
