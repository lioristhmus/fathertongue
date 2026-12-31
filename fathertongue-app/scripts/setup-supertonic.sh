#!/bin/bash
set -euo pipefail
umask 077
scripts="$(dirname "$0")"
if [[ -f "$scripts/model-runtime.sh" ]]; then
    source "$scripts/model-runtime.sh"
else
    source "$scripts/../Resources/model-runtime.sh"
fi

repository="Supertone/supertonic-3"
revision="3cadd1ee6394adea1bd021217a0e650ede09a323"
check_download_terms "$repository" "$revision"
destination="$HOME/Library/Application Support/fathertongue/Supertonic 3"
mkdir -p "$destination"
prepare_runtime "$destination/runtime"
python="$destination/runtime/bin/python"
install_packages "$python" 'supertonic==1.3.1' 'onnxruntime==1.27.0'

export HF_HUB_DISABLE_TELEMETRY=1 HF_HUB_DISABLE_IMPLICIT_TOKEN=1 HF_XET_NUM_CONCURRENT_RANGE_GETS=4
"$python" -I - "$destination/model" "$repository" "$revision" <<'PY'
from huggingface_hub import snapshot_download
import sys

snapshot_download(sys.argv[2], revision=sys.argv[3],
                  allow_patterns=["onnx/*", "voice_styles/*", "config.json", "LICENSE"],
                  max_workers=3, local_dir=sys.argv[1], token=False)
PY
printf 'Supertonic 3 is ready.\n'
