#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/model-runtime.sh"
scripts="$(cd "$(dirname "$0")" && pwd)"
dir="$HOME/Library/Application Support/fathertongue/Laya Multilingual"
mkdir -p "$dir"
cd "$dir"
export HF_HUB_DISABLE_IMPLICIT_TOKEN=1 HF_HUB_DISABLE_TELEMETRY=1
prepare_runtime "$dir/runtime"
install_packages runtime/bin/python 'laya-mlx==0.12.0'
runtime/bin/python -I - <<'PY'
from huggingface_hub import snapshot_download
snapshot_download("aac6fef/laya-multilingual-mlx", revision="f2b4faf51023039425946074e2cf1361d2db11d5", local_dir="model", max_workers=3, token=False)
import hashlib, json
from pathlib import Path
for name, info in json.loads(Path("model/manifest.json").read_text())["files"].items():
    with (Path("model") / name).open("rb") as f:
        if hashlib.file_digest(f, "sha256").hexdigest() != info["sha256"]:
            raise RuntimeError("Laya checksum mismatch")
PY

/usr/bin/sandbox-exec -p '(version 1) (allow default) (deny network*)' "$dir/runtime/bin/python" -I -B -u "$scripts/laya-worker.py" "$dir/model" --check
touch .ready
