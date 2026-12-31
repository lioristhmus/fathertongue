#!/bin/bash
# Developer check after build-app.sh. Needs macOS English speech and English
# to Japanese translation assets. --whisper also fetches Tiny (~78 MB).
set -euo pipefail
cd "$(dirname "$0")/.."
app="$PWD/build/fathertongue.app"
bash scripts/check-runtime.sh "$app"
codesign --verify --deep --strict "$app"
tmp="$(mktemp -d)"
trap 'rm -rf -- "$tmp"' EXIT
home="$tmp/Empty Home"
mkdir -p "$home/tmp"
touch "$home/.test-home"
clean() {
    env -i HOME="$home" CFFIXED_USER_HOME="$home" TMPDIR="$home/tmp/" PATH=/usr/bin:/bin:/usr/sbin:/sbin LANG=en_US.UTF-8 \
        /usr/bin/sandbox-exec -p '(version 1) (allow default)
        (deny file-read* (subpath "/opt/homebrew") (subpath "/usr/local")
                         (subpath "/Library/Developer/CommandLineTools"))' "$@"
}
clean "$app/Contents/MacOS/uv" --version
clean "$app/Contents/MacOS/fathertongue-server" --version
message="I found a new book at the library today."
say -v Samantha -o "$tmp/en.aiff" "$message"
printf '{"target":"ja","segments":[{"sourceLanguage":"en","parts":[{"id":0,"text":"%s"}]}]}' "$message" |
    clean "$app/Contents/MacOS/fathertongue-translate" | grep -q '図書館'
bin="$(swift build -c release --show-bin-path)"
printf 'module CRing { header "%s/Sources/CRing/include/CRing.h" export * }\n' "$PWD" > "$tmp/module.modulemap"
swiftc -Xcc "-fmodule-map-file=$tmp/module.modulemap" -swift-version 6 -parse-as-library -I "$bin" \
    "$bin/HaasCoreML.o" "$bin/FatherTongueCore.o" "$bin/CRing.o" Tests/Setup/PackagedRecognition.swift -o "$tmp/recognize"
cp "$app/Contents/MacOS/fathertongue-whisper" "$tmp/"
clean "$tmp/recognize" "$tmp/en.aiff"
if [[ "$*" == "--whisper" ]]; then clean "$tmp/recognize" "$tmp/en.aiff" --whisper; fi
