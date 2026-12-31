"""Prepare a GitHub release folder and the corresponding static site on this Mac."""
import argparse
import hashlib
import json
from pathlib import Path
import plistlib
import re
import shutil
import stat
import subprocess
import tempfile
import time
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

from render_site import PLUGIN_ZIP, package_files, pages, prepare_openclip

ROOT = Path(__file__).resolve().parent.parent
MAC = ROOT / "fathertongue-app"
APP = MAC / "build/fathertongue.app"
BROWSER = ROOT / "fathertongue"


def require(ok, message):
    if not ok:
        raise SystemExit(message)


def digest(path):
    sha = hashlib.sha256()
    with path.open("rb") as file:
        for chunk in iter(lambda: file.read(1024 * 1024), b""):
            sha.update(chunk)
    return sha.hexdigest()


def mac_archive(output):
    subprocess.run(["bash", MAC / "scripts/check-runtime.sh", APP], check=True)
    subprocess.run(["codesign", "--verify", "--deep", "--strict", APP], check=True)
    for path in (APP / "Contents/MacOS").iterdir():
        info = subprocess.check_output(["codesign", "-dv", path], stderr=subprocess.STDOUT)
        require(b"Signature=adhoc" in info.splitlines(), f"Rebuild {path.name} with --ad-hoc")
    # Use only regular files in the staged bundle and preserve Finder's execute bits.
    built = time.localtime((APP / "Contents/Info.plist").stat().st_mtime)[:6]
    with ZipFile(output, "x") as archive:
        for path in sorted(APP.rglob("*")):
            require(not path.is_symlink() and not path.name.startswith("."), f"Review {path}")
            if path.is_dir():
                continue
            require(path.is_file(), f"Unexpected app entry {path}")
            entry = ZipInfo(path.relative_to(APP.parent).as_posix(), built)
            entry.create_system = 3
            mode = 0o755 if path.stat().st_mode & 0o111 else 0o644
            entry.external_attr = (stat.S_IFREG | mode) << 16
            entry.compress_type = ZIP_DEFLATED
            with path.open("rb") as src, archive.open(entry, "w") as dst:
                shutil.copyfileobj(src, dst)
    with tempfile.TemporaryDirectory() as folder:
        subprocess.run(["/usr/bin/ditto", "-x", "-k", output, folder], check=True)
        extracted = Path(folder) / APP.name
        subprocess.run(["codesign", "--verify", "--deep", "--strict", extracted], check=True)
        subprocess.run(["diff", "-qr", APP, extracted], check=True)


def site(folder, release, names, repo, version):
    src = ROOT / "docs"
    folder.mkdir()
    (folder / ".nojekyll").touch()
    shutil.copytree(src / "assets", folder / "assets", ignore=shutil.ignore_patterns(".*"))
    if repo:
        url = f"https://github.com/{repo}/releases/download/v{version}"
    else:
        url = "downloads"
        shutil.copytree(release, folder / "downloads")
    for page, html in pages(version, url=url):
        require(all(f'{url}/{name}' in html for name in names.values()), f"Check links in {page}")
        (folder / page).write_text(html, encoding="utf-8")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="A new directory outside the source tree")
    parser.add_argument("--repository", help="owner/repository for GitHub links. Omit for local ZIP links.")
    parser.add_argument("--site-only", action="store_true", help="Link the site to an existing release")
    args = parser.parse_args()
    if args.site_only and not args.repository:
        parser.error("--site-only requires --repository")
    dest = args.output.resolve()
    require(not dest.exists() and ROOT not in dest.parents, "Choose a new folder outside the source tree")
    if args.repository is not None:
        require(re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9_][A-Za-z0-9._-]*", args.repository),
                "Use owner/repository")
    with (MAC / "Info.plist").open("rb") as f:
        version = plistlib.load(f)["CFBundleShortVersionString"]
    require(re.fullmatch(r"\d+\.\d+\.\d+", version), "Check the Mac version")
    names = package_files(version)
    prepare_openclip(check=True)
    if args.site_only:
        with tempfile.TemporaryDirectory(dir=dest.parent) as tmp:
            folder = Path(tmp) / "site"
            site(folder, None, names, args.repository, version)
            folder.rename(dest)
        print(f"v{version} · {dest}")
        return
    with (APP / "Contents/Info.plist").open("rb") as f:
        require(plistlib.load(f)["CFBundleShortVersionString"] == version, "Rebuild the matching Mac app")
    extension = BROWSER / "dist" / names["extension"]
    with ZipFile(extension) as z:
        manifest = json.loads(z.read("extension/manifest.json"))
        require(manifest["version"] == version and z.testzip() is None, "Rebuild the matching extension")
    with tempfile.TemporaryDirectory(dir=dest.parent) as tmp:
        package = Path(tmp) / "package"
        release = package / "release"
        release.mkdir(parents=True)
        mac_archive(release / names["mac"])
        shutil.copyfile(extension, release / names["extension"])
        shutil.copyfile(PLUGIN_ZIP, release / names["openclip"])
        (release / "SHA256SUMS.txt").write_text(
            "".join(f"{digest(release / name)}  {name}\n" for name in names.values()))
        site(package / "site", release, names, args.repository, version)
        package.rename(dest)
    print(f"v{version} · {dest}/release · {dest}/site")


if __name__ == "__main__":
    main()
