#!/bin/bash
# Build tools run on the packager's Mac only. No system libraries from the build
# machine or package managers are needed by an end user.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
tools="$root/.build/model-tools"
out="${1:?pass an absolute helper executable path}"
[[ "$out" = /* && "$(uname -m)" = arm64 ]]
mkdir -p "$tools" "$(dirname "$out")"
fetch() {
    local file="$tools/$1" url="$2" sha="$3"
    if [[ ! -f "$file" ]]; then
        curl -fsSL --retry 2 --connect-timeout 20 --max-time 300 "$url" -o "$file.part"
        echo "$sha  $file.part" | shasum -a 256 -c -
        mv "$file.part" "$file"
    fi
    echo "$sha  $file" | shasum -a 256 -c -
}

version=1.9.2
fetch "whisper-$version.tar.gz" "https://github.com/ggml-org/whisper.cpp/archive/refs/tags/v$version.tar.gz" \
    a6abd064fcca8b85e794d205abf328c522e9451db43a3eadc178b883b7d0e9cd
tar xzf "$tools/whisper-$version.tar.gz" -C "$tools"
source="$tools/whisper.cpp-$version"
build="$tools/build-$version"
cmake -S scripts/whisper -B "$build" -DWHISPER_SOURCE="$source" \
    -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=26.0
cmake --build "$build" --target fathertongue-whisper --parallel 3
install -m 755 "$build/fathertongue-whisper" "$out"

# Standalone recognition tests only need the executable.
if [[ $# -eq 1 ]]; then exit 0; fi
dest="$2"
mkdir -p "$dest"
# Include the explicit MIT attribution in ggml's CPU and Metal implementations.
{
    cat "$source/LICENSE"
    printf '\n'
    grep -F 'MIT licensed. Copyright' "$source/ggml/src/ggml-cpu/ops.cpp" | sed -e 's|^// ||'
} > "$dest/whisper-ggml-LICENSE.txt"
grep -q 'Quesnelle' "$dest/whisper-ggml-LICENSE.txt"

# Use the arm64 release verbatim before signing. Never copy uv from the PATH.
version=0.11.14
fetch "uv-$version.tar.gz" "https://github.com/astral-sh/uv/releases/download/$version/uv-aarch64-apple-darwin.tar.gz" \
    4333af5c0730d94323a7819bbdf87ce92dd07fc857d67fff0059e0fca31b5c02
fetch "uv-$version-LICENSE" "https://raw.githubusercontent.com/astral-sh/uv/$version/LICENSE-MIT" \
    860e3d7a86b84e6a7012c7a635fc64df475cebc6cce34dfeb73a5982ec58176c
tar xzf "$tools/uv-$version.tar.gz" -C "$tools" uv-aarch64-apple-darwin/uv
install -m 755 "$tools/uv-aarch64-apple-darwin/uv" "$(dirname "$out")/uv"
install -m 644 "$tools/uv-$version-LICENSE" "$dest/uv-LICENSE.txt"
install -m 644 Resources/model-runtime.sh "$dest/"
