#!/bin/bash
# Requires Whisper Large v3 Turbo (Q5) and the local voices in AutomaticLanguages.tsv.
# Optional argument: a previously synthesized directory containing <case>.aiff.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
fixtures="$PWD/Tests/Dictation/AutomaticLanguages.tsv"
samples="$tmp"
if [[ $# -gt 0 ]]; then
    samples="$(cd "$1" && pwd)"
else
    # These F1 test clips are AI-generated. Require the normal catalog review.
    (
        source Resources/model-runtime.sh
        check_download_terms "Supertone/supertonic-3" "3cadd1ee6394adea1bd021217a0e650ede09a323"
    )
    supertonic="$HOME/Library/Application Support/fathertongue/Supertonic 3"
    while IFS=$'\t' read -r key voice sentence; do
        if [[ "$voice" == "F1" ]]; then
            python3 -c 'import json,sys; print(json.dumps(dict(language=sys.argv[1], text=sys.argv[2], voice="F1")))' "$key" "$sentence" |
                "$supertonic/runtime/bin/python" -B Resources/supertonic-worker.py "$supertonic/model" "$tmp/$key.aiff"
        else
            rate=160
            if [[ "$key" == short* ]]; then rate=143; fi
            say -v "$voice" -r "$rate" -o "$tmp/$key.aiff" "$sentence"
        fi
    done < "$fixtures"
fi
swift build -c release -j 3 --product fathertongue
bin="$(swift build -c release --show-bin-path)"
bash scripts/build-whisper-worker.sh "$tmp/fathertongue-whisper"
test -x "$tmp/fathertongue-whisper"
printf 'module CRing { header "%s/Sources/CRing/include/CRing.h" export * }\n' "$PWD" > "$tmp/module.modulemap"
swiftc -Xcc "-fmodule-map-file=$tmp/module.modulemap" -swift-version 6 -parse-as-library -I "$bin" \
    "$bin/HaasCoreML.o" "$bin/FatherTongueCore.o" "$bin/CRing.o" Tests/Dictation/AutomaticRecognition.swift -o "$tmp/test"
NSUnbufferedIO=YES "$tmp/test" "$samples" "$fixtures"
