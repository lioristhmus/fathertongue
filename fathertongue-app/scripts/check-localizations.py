#!/usr/bin/env python3
"""Check the Mac catalogs and install or verify the language resources read by macOS."""
import argparse
from collections import Counter
import json
from pathlib import Path
import plistlib
import re

ROOT = Path(__file__).resolve().parent.parent
RESOURCES = ROOT / "Resources"
PERMISSIONS = (
    "NSMicrophoneUsageDescription", "NSSpeechRecognitionUsageDescription",
    "NSAudioCaptureUsageDescription", "NSScreenCaptureUsageDescription",
)


def check(condition, message):
    if not condition:
        raise SystemExit(message)


def unique(pairs):
    result = {}
    for key, value in pairs:
        check(key not in result, f"Duplicate localization key {key!r}")
        result[key] = value
    return result


def read(name):
    return json.loads((RESOURCES / name).read_text(encoding="utf-8"), object_pairs_hook=unique)


def variables(text):
    return Counter(re.findall(r"\{[a-zA-Z][a-zA-Z0-9]*\}", text))


# Prevent stray fragments in a second script. Latin product names and abbreviations
# are allowed everywhere, and Japanese shares Han characters with Chinese.
SCRIPTS = (
    (re.compile(r"[\u3041-\u30ff]"), {"ja"}),
    (re.compile(r"[\u3400-\u9fff]"), {"ja", "zh-Hans"}),
    (re.compile(r"[\uac00-\ud7a3]"), {"ko"}),
    (re.compile(r"[\u0400-\u04ff]"), {"bg", "ru", "uk"}),
    (re.compile(r"[\u0600-\u06ff]"), {"ar"}),
    (re.compile(r"[\u0900-\u097f]"), {"hi"}),
    (re.compile(r"[\u0370-\u03ff]"), {"el"}),
)
PRODUCTS = re.compile(r"(?<![a-zA-Z])(?:ChatGPT|OpenAI|Supertonic|PLaMo|TranslateGemma|Whisper|Apple Intelligence|fathertongue)(?![a-zA-Z])")


def validate(value, source, locale):
    context = f"{source!r} ({locale})"
    check(isinstance(value, str) and value.strip() and value == value.strip(), f"Empty or untrimmed text in {context}")
    check(not re.search(r"[\x00-\x1f\ufffd]", value), f"Control or invalid character in {context}")
    check(variables(source) == variables(value) and value.count("{") == value.count("}") == sum(variables(source).values()),
          f"Placeholders differ in {context}")
    check(all(locale in languages or not pattern.search(value) for pattern, languages in SCRIPTS),
          f"Unexpected script in {context}")
    check("scripts/setup-" not in value, f"Developer setup instruction in {context}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--install", type=Path, metavar="RESOURCES")
    group.add_argument("--verify", type=Path, metavar="CONTENTS")
    args = parser.parse_args()
    info = plistlib.loads((ROOT / "Info.plist").read_bytes())
    languages = info["CFBundleLocalizations"]
    catalog = read("InterfaceStrings.json")
    system = read("SystemStrings.json")
    check(len(languages) == len(set(languages)) and set(languages) == set(system), "Check the declared bundle languages")
    speech = (ROOT / "Sources/FatherTongueCore/SpeechServices.swift").read_text(encoding="utf-8")
    cases = speech.split("enum SpeechLanguage:", 1)[1].split("public static let listeningLanguages", 1)[0]
    codes = {v.strip().split('"')[1] if '"' in v else v.strip()
             for row in re.findall(r"^\s*case (.*)$", cases, re.M) for v in row.split(",")}
    check(set(languages) == {"zh-Hans" if code == "zh" else code for code in codes}, "Interface language list mismatch")
    for key, row in catalog.items():
        check(set(row) == set(languages), f"Language mismatch in {key!r}: {sorted(set(row) ^ set(languages))}")
        brands = set(PRODUCTS.findall(row["en"]))
        brands.update(set(PRODUCTS.findall(key)) & set(PRODUCTS.findall(row["ja"])))
        # English can name the app as the subject where Japanese omits it.
        if "fathertongue" not in key and "fathertongue" not in row["ja"]:
            brands.discard("fathertongue")
        for code, value in row.items():
            validate(value, key, code)
            for brand in brands:
                check(brand in value, f"Missing {brand} in {key!r} ({code})")
            if "fathertongueで翻訳" in key:
                check(system[code]["NSMenuItem"].casefold() in value.casefold(),
                      f"Services menu name differs from instructions ({code})")

    # Catch new literal view keys and known audio failures before they can fall back to a source string.
    literals = re.compile(r'(?<!\w)(?:t|language\.text|AudioFailure|note|hint|block|box|permissionRow)\("([^"\\]+)"')
    for folder in ["FatherTongueApp", "FatherTongueCore"]:
        for path in (ROOT / "Sources" / folder).glob("*.swift"):
            if path.name == "Validation.swift":  # audio-probe only
                continue
            for key in literals.findall(path.read_text(encoding="utf-8")):
                check(key in catalog, f"{path.name}: unregistered UI key {key!r}")

    default = info["CFBundleDevelopmentRegion"]
    service = info["NSServices"][0]["NSMenuItem"]["default"]
    # OpenClip calls the registered service. Only the action title is localized.
    plugin = ROOT / "Integrations/OpenClip/fathertongue.openclipext/openclip.json"
    action = json.loads(plugin.read_text(encoding="utf-8"), object_pairs_hook=unique)["action"]
    check(action["type"] == "service" and action["serviceName"] == service,
          "OpenClip serviceName must match NSServices NSMenuItem.default")
    fallback = {key: info[key] for key in PERMISSIONS}
    check(system[default] == dict(fallback, NSMenuItem=service), "Base Info.plist text differs from SystemStrings")
    if args.verify:
        bundled = plistlib.loads((args.verify / "Info.plist").read_bytes())
        for key in (*PERMISSIONS, "NSServices", "CFBundleDevelopmentRegion", "CFBundleLocalizations"):
            check(info[key] == bundled[key], f"Stale Info.plist key {key}")
        actual = args.verify / "Resources"
        check((actual / "InterfaceStrings.json").read_bytes() == (RESOURCES / "InterfaceStrings.json").read_bytes(),
              "Stale interface catalog in bundle")
        check({p.stem for p in actual.glob("*.lproj")} == set(languages), "Unexpected bundle language list")
    for code, row in system.items():
        check(set(row) == set(PERMISSIONS) | {"NSMenuItem"}, f"Incomplete system strings for {code}")
        check("fathertongue" in row["NSMenuItem"] and "/" not in row["NSMenuItem"], f"Invalid Services menu item for {code}")
        for key, value in row.items():
            validate(value, key, code)
        tables = {"InfoPlist": {key: row[key] for key in PERMISSIONS}, "ServicesMenu": {service: row["NSMenuItem"]}}
        for table, values in tables.items():
            path = Path(code + ".lproj") / (table + ".strings")
            data = plistlib.dumps(values, fmt=plistlib.FMT_BINARY)
            if args.install:
                target = args.install / path
                target.parent.mkdir(exist_ok=True, parents=True)
                target.write_bytes(data)
            if args.verify:
                check(plistlib.loads((actual / path).read_bytes()) == values, f"Incorrect translations in {path}")
    print(f"Mac UI: {len(languages)} languages × {len(catalog)} keys, {len(languages) * len(PERMISSIONS)} permission strings, {len(languages)} service names")


if __name__ == "__main__":
    main()
