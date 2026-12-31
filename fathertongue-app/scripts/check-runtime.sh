#!/bin/bash
# Fail packaging if any shipped executable silently picks up a build-host
# dependency or cannot start on the minimum system declared in Info.plist.
set -euo pipefail
contents="${1:?pass an app path}/Contents"
python3 "$(dirname "$0")/check-localizations.py" --verify "$contents"
minimum="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$contents/Info.plist")"
for name in fathertongue fathertongue-whisper fathertongue-translate fathertongue-server uv; do
    path="$contents/MacOS/$name"
    test -x "$path"
    lipo -verify_arch arm64 "$path"
    otool -arch arm64 -L "$path" | awk -v name="$name" '
        NR > 1 && $1 !~ /^\/(System\/Library|usr\/lib)\// {print name ": external library " $1 > "/dev/stderr"; exit 1}'
    otool -arch arm64 -l "$path" | awk -v minimum="$minimum" -v name="$name" '
        function version(s, v) {split(s,v,"."); return v[1]*10000 + v[2]*100 + v[3]}
        $1 == "minos" || (old && $1 == "version") {os=$2}
        $2 == "LC_VERSION_MIN_MACOSX" {old=1}
        END {if (!os || version(os) > version(minimum)) {print name ": minimum macOS " os " exceeds " minimum > "/dev/stderr"; exit 1}}'
done
for resource in LICENSE.txt THIRD_PARTY_NOTICES.md MODEL_LICENSES.md VIDEO_POLICY{,.ja}.md ModelTerms/{PLaMo-en,PLaMo-ja,Supertonic-3,Notice}.txt \
                Browser/{Node,zod,jose,openai,partial-json-parser,zod-to-json-schema,qs}-LICENSE.txt \
                Browser/{index.mjs,plamo-worker.py} {supertonic,laya,writing,translategemma}-worker.py \
                {whisper-ggml,uv,Haas}-LICENSE.txt model-runtime.sh setup-{haas,hub,laya,supertonic,translategemma}.sh; do
    test -s "$contents/Resources/$resource"
done
