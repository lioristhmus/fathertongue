#!/bin/bash
set -euo pipefail
umask 077
source "$(dirname "$0")/model-runtime.sh"
export HF_HUB_DISABLE_TELEMETRY=1 HF_HUB_DISABLE_IMPLICIT_TOKEN=1 HF_HUB_DISABLE_XET=1
scripts="$(cd "$(dirname "$0")" && pwd)"
repo=$1 revision=$2 model=$3 marker=$4 runtime=$5 family=$6
shift 6
check_download_terms "$repo" "$revision"
case "$family" in
  voice) deps=('supertonic==1.3.1' 'onnxruntime==1.27.0') ;;
  classification) deps=('laya-mlx==0.12.0') ;;
  *) exit 2 ;;
esac
mkdir -p "$model"
python="$runtime/bin/python"
prepare_runtime "$runtime"
install_packages "$python" "${deps[@]}"
# Only data files named by the app, never paths or scripts from the repository's manifest.
"$python" -I - "$repo" "$revision" "$model" "$@" <<'PY'
from huggingface_hub import snapshot_download
import sys
repo, revision, destination, *names = sys.argv[1:]
snapshot_download(repo, revision=revision, local_dir=destination, allow_patterns=names + ["LICENSE", "LICENSE.txt", "LICENSE.md", "NOTICE", "NOTICE.txt"],
                  max_workers=3, token=False)
PY
export HF_HUB_OFFLINE=1
if [[ "$family" == voice ]]; then
    /usr/bin/sandbox-exec -p '(version 1) (allow default) (deny network*)' "$python" -I -B "$scripts/supertonic-worker.py" "$model" "$model/check.wav" </dev/null
else
    /usr/bin/sandbox-exec -p '(version 1) (allow default) (deny network*)' "$python" -I -B "$scripts/laya-worker.py" "$model" --check
fi
touch "$marker"
