#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

configuration=release
if (( $# > 0 )); then configuration="$1"; fi
if (( $# > 2 )) || [[ "$configuration" != debug && "$configuration" != release ]] || [[ -n "${2:-}" && "${2:-}" != --ad-hoc ]]; then
    printf 'Usage: %s [debug|release] [--ad-hoc]\n' "$0" >&2
    exit 2
fi
# Keep a local checkout path out of compiler-generated diagnostics in the app.
prefix="$(pwd -P)=fathertongue-app"
swift build -c "$configuration" -j 3 --product fathertongue \
    -Xswiftc -file-prefix-map -Xswiftc "$prefix" -Xcc "-ffile-prefix-map=$prefix"
binary_dir="$(swift build -c "$configuration" --show-bin-path)"
app="$PWD/build/fathertongue.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 644 Resources/FatherTongue.icns Resources/StatusFace.png Resources/InterfaceStrings.json Resources/ITVocabulary.tsv Resources/supertonic-worker.py Resources/translategemma-worker.py Resources/setup-translategemma.sh Resources/setup-laya.sh Resources/laya-worker.py scripts/setup-supertonic.sh "$app/Contents/Resources/"
install -m 755 "$binary_dir/fathertongue" "$app/Contents/MacOS/fathertongue"
if [[ "$configuration" == release ]]; then
    # The linker retains source and object paths (N_SO/N_OSO) after prefix mapping.
    # Strip only the staged executable, then sign the complete app below.
    xcrun strip -S "$app/Contents/MacOS/fathertongue"
fi
/bin/bash scripts/bundle-runtime.sh "$app"
install -m 644 Info.plist "$app/Contents/Info.plist"
/bin/bash scripts/check-runtime.sh "$app"
# Pin one identity across updates. Never silently fall back if a configured
# certificate is unavailable. The optional file contains only an identity name.
identity_file="$HOME/Library/Application Support/fathertongue/signing-identity"
identity="${FATHERTONGUE_SIGN_IDENTITY:-}"
if [[ "${2:-}" == --ad-hoc ]]; then
    identity=-
elif [[ -f "$identity_file" ]]; then
    pinned="$(cat "$identity_file")"
    if [[ -z "$pinned" || "$pinned" == - || ( -n "$identity" && "$identity" != "$pinned" ) ]]; then
        echo "Invalid or conflicting signing identity. Check $identity_file before rebuilding." >&2
        exit 1
    fi
    identity="$pinned"
fi
if [[ -n "$identity" && "$identity" != - ]]; then
    for helper in "$app/Contents/MacOS/"fathertongue-* "$app/Contents/MacOS/uv"; do
        codesign --force --sign "$identity" "$helper"
    done
else
    echo "Signing with an ad hoc identity." >&2
fi
codesign --force --sign "${identity:--}" "$app"
codesign --verify --deep --strict "$app"
if [[ "$identity" =~ ^[0-9A-Fa-f]{40}$ ]]; then
    for file in "$app/Contents/MacOS/"fathertongue-* "$app/Contents/MacOS/uv" "$app"; do
        codesign --verify --strict -R="certificate leaf = H\"$identity\"" "$file"
    done
fi
printf '%s\n' "$app"
