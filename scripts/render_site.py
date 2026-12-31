"""Render the eight self-contained pages with the same markup and links."""
import argparse
from html import escape
import json
from pathlib import Path
import plistlib
import re
from string import Template
from zipfile import ZIP_DEFLATED, ZipFile

ROOT = Path(__file__).resolve().parents[1]
WEB = ROOT / "website"
PLUGIN = ROOT / "fathertongue-app/Integrations/OpenClip/fathertongue.openclipext"
MANIFEST = json.loads((PLUGIN / "openclip.json").read_text(encoding="utf-8"))
if not re.fullmatch(r"\d+\.\d+\.\d+", MANIFEST["version"]):
    raise ValueError("Check the OpenClip plugin version")
PLUGIN_ZIP = ROOT / "docs/downloads" / f'fathertongue-openclip-{MANIFEST["version"]}.zip'
LANGUAGES = {
    "en": ("English", "en-us"), "ja": ("日本語", "ja-jp"),
    "zh": ("简体中文", "zh-cn"), "ko": ("한국어", "ko-kr"),
    "es": ("Español", "es-es"), "fr": ("Français", "fr-fr"),
    "de": ("Deutsch", "de-de"), "pt": ("Português", "pt-br"),
}
TAGS = {"zh": "zh-Hans", "pt": "pt-BR"}


def package_files(version):
    return {"mac": f"fathertongue-{version}-mac-arm64.zip",
            "extension": f"fathertongue-extension-{version}.zip",
            "openclip": PLUGIN_ZIP.name}


def prepare_openclip(check=False):
    """Ship the same two-file plugin on the static site and in release assets."""
    files = [PLUGIN / "icon.svg", PLUGIN / "openclip.json"]
    if any(path.is_symlink() or not path.is_file() for path in files):
        raise ValueError("Check the OpenClip manifest and icon")
    action = MANIFEST["action"]
    info = plistlib.loads((ROOT / "fathertongue-app/Info.plist").read_bytes())
    if (action["type"] != "service" or action["icon"] != "icon.svg" or
            action["serviceName"] != info["NSServices"][0]["NSMenuItem"]["default"]):
        raise ValueError("Check the OpenClip translation service")
    icon = ROOT / "docs/assets/openclip.svg"
    if not check:
        icon.write_bytes(files[0].read_bytes())
        PLUGIN_ZIP.parent.mkdir(exist_ok=True)
        with ZipFile(PLUGIN_ZIP, "w", ZIP_DEFLATED) as archive:
            for path in files:
                archive.write(path, path.relative_to(PLUGIN.parent))
    expected = {path.relative_to(PLUGIN.parent).as_posix(): path.read_bytes() for path in files}
    with ZipFile(PLUGIN_ZIP) as archive:
        if (sorted(archive.namelist()) != sorted(expected) or icon.read_bytes() != files[0].read_bytes()
                or any(archive.read(name) != data for name, data in expected.items())):
            raise SystemExit("Refresh the OpenClip files with python3 scripts/render_site.py")


def filename(code):
    return "index.html" if code == "en" else code + ".html"


def choices(active):
    for code, (name, _) in LANGUAGES.items():
        tag = TAGS.get(code, code)
        here = ' aria-current="page"' if code == active else ""
        yield f'<a href="{filename(code)}" lang="{tag}" hreflang="{tag}"{here}>{name}</a>'


def pages(version, url=None):
    template = Template((WEB / "page.html").read_text(encoding="utf-8"))
    alternates = "\n  ".join(
        f'<link rel="alternate" hreflang="{TAGS.get(code, code)}" href="{filename(code)}">'
        for code in LANGUAGES
    )
    required = set()
    for code, (name, apple) in LANGUAGES.items():
        strings = json.loads((WEB / "locales" / (code + ".json")).read_text(encoding="utf-8"))
        if not required:
            required = set(strings)
        if set(strings) != required:
            raise ValueError(f"{code}: check keys {set(strings) ^ required}")
        for key, value in strings.items():
            if not value.strip():
                raise ValueError(f"{code}: missing {key}")
        text = {k: escape(v) for k, v in strings.items()}
        links = {**package_files(version), "checksums": "SHA256SUMS.txt"}
        for kind, path in links.items():
            text[kind + "_file"] = path
            base = url or ("downloads" if kind == "openclip" else None)
            target = f'href="{escape(base)}/{path}" download' if base else 'href="#assets"'
            text[kind + "_link"] = f'data-package="{kind}" {target}'
        # Only insert links and icons at named positions in the escaped translations.
        for key, token, html in [
            ("local_translation", "{llm}", f'<a href="#models">{text["llm"]}</a>'),
            ("openclip_install_body", "{plugin}", f"<code>{PLUGIN.name}</code>"),
            ("openclip_use", "{icon}", '<img class="action-icon" src="assets/openclip.svg" width="20" height="20" alt="">'),
        ]:
            if text[key].count(token) != 1:
                raise ValueError(f"{code}: check {token} in {key}")
            text[key] = text[key].replace(token, html)
        if url:
            text["get_mac"] = text["download_mac"]
            text["get_extension"] = text["download_extension"]
        text["checksum"] = "<code>SHA256SUMS.txt</code>"
        if url:
            text["checksum"] = f'<a {text["checksums_link"]}>{text["checksum"]}</a>'
        yield filename(code), template.substitute(
            text, code=code, tag=TAGS.get(code, code), label=name, apple=apple, version=version,
            openclip_version=MANIFEST["version"], openclip_min=escape(MANIFEST["minOpenClipVersion"]),
            alternates=alternates, choices="\n          ".join(choices(code)),
        )


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="Verify the web pages in docs")
    args = parser.parse_args()
    prepare_openclip(check=args.check)
    with (ROOT / "fathertongue-app/Info.plist").open("rb") as file:
        current = plistlib.load(file)["CFBundleShortVersionString"]
    for name, contents in pages(current):
        dest = ROOT / "docs" / name
        if args.check:
            if dest.read_text(encoding="utf-8") != contents:
                raise SystemExit(f"{name} needs updating. Run python3 scripts/render_site.py")
        else:
            dest.write_text(contents, encoding="utf-8")
        print(name)
