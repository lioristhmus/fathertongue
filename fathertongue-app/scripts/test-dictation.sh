#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
swiftc -swift-version 6 Sources/FatherTongueApp/DictationMedia.swift Tests/Dictation/PlaybackTests.swift -o "$tmp/playback"
"$tmp/playback"
swift build -c release -j 3 --product fathertongue
bin="$(swift build -c release --show-bin-path)"
printf 'module CRing { header "%s/Sources/CRing/include/CRing.h" export * }\n' "$PWD" > "$tmp/module.modulemap"
# Compile with the same Swift package identity as the core module.
package="$(basename "$PWD" | tr '[:upper:]' '[:lower:]' | tr -c '[:alnum:]_\n' '_')"
swiftc -package-name "$package" -Xcc "-fmodule-map-file=$tmp/module.modulemap" -swift-version 6 -parse-as-library -I "$bin" "$bin/HaasCoreML.o" "$bin/FatherTongueCore.o" "$bin/CRing.o" Sources/FatherTongueApp/Dictation.swift Sources/FatherTongueApp/DictationMedia.swift Sources/FatherTongueApp/DictationLibrary.swift Sources/FatherTongueApp/DictationLearning.swift Sources/FatherTongueApp/DictationReadings.swift Sources/FatherTongueApp/DictationProcessing.swift Sources/FatherTongueApp/ScreenContext.swift Tests/Dictation/LibraryTests.swift Tests/Dictation/LiveRecognition.swift -o "$tmp/test"
cp Resources/ITVocabulary.tsv "$tmp/"
say -v Kyoko -o "$tmp/sample.aiff" 'こんにちは。今日はとてもいい天気です。明日の午後三時に、駅の前で会いましょう。'
say -v Kyoko -r 143 -o "$tmp/trigger.aiff" '仕事の署名'
say -v Kyoko -r 143 -o "$tmp/longer.aiff" '仕事の署名を変えたいです。'
"$tmp/test" "$tmp/sample.aiff" "$tmp/trigger.aiff" "$tmp/longer.aiff" | tee "$tmp/dictation.log"
grep -qx 'Dictation suite completed' "$tmp/dictation.log"
