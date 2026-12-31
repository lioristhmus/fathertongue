#!/bin/sh
set -eu
cd "$(dirname "$0")"
mkdir -p work Mac/FatherTongue.iconset
swiftc -module-cache-path "${SWIFT_MODULECACHE_PATH:-$PWD/work/swift-cache}" -O src/Emboss.swift -o work/emboss
./work/emboss
swiftc -module-cache-path "${SWIFT_MODULECACHE_PATH:-$PWD/work/swift-cache}" -O src/WhiteTile.swift -o work/tile
./work/tile
iconutil -c icns Mac/FatherTongue.iconset -o Mac/FatherTongue.icns
cp Mac/FatherTongue.iconset/icon_512x512@2x.png Mac/fathertongue-B.png
swiftc -module-cache-path "${SWIFT_MODULECACHE_PATH:-$PWD/work/swift-cache}" -O src/Verify.swift -o work/verify
check=$(mktemp -d "$PWD/work/readback.XXXXXXXX")
iconutil -c iconset Mac/FatherTongue.icns -o "$check/Readback.iconset"
./work/verify "$check/Readback.iconset"
