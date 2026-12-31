#!/bin/bash
# Shared by the SwiftPM packager and the Xcode target.
set -euo pipefail
cd "$(dirname "$0")/.."
app="${1:?pass an absolute app path}"
[[ "$app" = /* && -d "$app/Contents/MacOS" ]]
python3 scripts/check-model-licenses.py
python3 scripts/check-localizations.py --install "$app/Contents/Resources"
install -m 644 Resources/writing-worker.py Resources/setup-hub.sh scripts/setup-haas.sh "$app/Contents/Resources/"
/bin/bash scripts/build-whisper-worker.sh "$app/Contents/MacOS/fathertongue-whisper" "$app/Contents/Resources"
/bin/bash "${FATHERTONGUE_BROWSER_ROOT:-$PWD/../fathertongue}/scripts/bundle-mac.sh" "$app"
install -m 644 ../LICENSE "$app/Contents/Resources/LICENSE.txt"
install -m 644 ../MODEL_LICENSES.md ../VIDEO_POLICY{,.ja}.md "$app/Contents/Resources/"
mkdir -p "$app/Contents/Resources/ModelTerms"
install -m 644 ../ModelTerms/{PLaMo-en,PLaMo-ja,Supertonic-3,Notice}.txt "$app/Contents/Resources/ModelTerms/"
install -m 644 ../THIRD_PARTY_NOTICES.md "$app/Contents/Resources/"
install -m 644 Vendor/HaasCoreML/LICENSE "$app/Contents/Resources/Haas-LICENSE.txt"
install -m 644 Vendor/HaasCoreML/PrivacyInfo.xcprivacy "$app/Contents/Resources/"
