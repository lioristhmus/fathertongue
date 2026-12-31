#!/bin/bash
# Packaging only. The installed app runs without Homebrew, node_modules, or npm.
set -euo pipefail
app="${1:?pass an absolute .app path}"
cd "$(dirname "$0")/.."
[[ "$app" = /* && -d "$app/Contents/MacOS" && "$(uname -m)" = arm64 ]]
name=node-v22.24.0-darwin-arm64
sha=3c50870c74752340f1413be9b5005f1b1d71dbbe8e1a890a9425568614a75b5b
mkdir -p .state/runtime
cd .state/runtime
if [[ ! -f "$name.tar.gz" ]]; then
    curl -fsSL --retry 2 "https://nodejs.org/dist/v22.24.0/$name.tar.gz" -o "$name.part"
    mv "$name.part" "$name.tar.gz"
fi
echo "$sha  $name.tar.gz" | shasum -a 256 -c -
tar xzf "$name.tar.gz" "$name/bin/node" "$name/LICENSE"
dest="$app/Contents/Resources/Browser"
mkdir -p "$dest"
install -m 755 "$name/bin/node" "$app/Contents/MacOS/fathertongue-server"
install -m 644 "$name/LICENSE" "$dest/Node-LICENSE.txt"
cd ../..
node scripts/build.mjs
node_modules/.bin/esbuild server/src/index.ts --bundle --platform=node --target=node22 --format=esm \
    --banner:js='import {createRequire as ftRequire} from "node:module"; const require=ftRequire(import.meta.url);' \
    --outfile="$dest/index.mjs"
for pkg in zod openai jose; do
    install -m 644 "node_modules/$pkg/"LICENSE* "$dest/$pkg-LICENSE.txt"
done
# Preserve the licenses of the SDK's embedded components as well.
install -m 644 node_modules/openai/src/_vendor/partial-json-parser/LICENSE "$dest/partial-json-parser-LICENSE.txt"
install -m 644 node_modules/openai/src/_vendor/zod-to-json-schema/LICENSE "$dest/zod-to-json-schema-LICENSE.txt"
install -m 644 node_modules/openai/src/internal/qs/LICENSE.md "$dest/qs-LICENSE.txt"
install -m 644 dist/server/plamo-worker.py "$dest/"
install -m 755 dist/server/macos-worker "$app/Contents/MacOS/fathertongue-translate"
for file in fathertongue-server fathertongue-translate; do
    codesign --force -s - "$app/Contents/MacOS/$file"
done
