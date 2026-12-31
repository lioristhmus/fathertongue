#!/bin/bash
set -euo pipefail

source "$(dirname "$0")/model-runtime.sh"
export HF_HUB_DISABLE_TELEMETRY=1 HF_HUB_DISABLE_IMPLICIT_TOKEN=1
export HF_HUB_CACHE="$HOME/.cache/huggingface/hub"
repository="$1"
revision="$2"
model_dir="$3"
marker="$4"
runtime="$5"
family="$6"
check_download_terms "$repository" "$revision"
python="$runtime/bin/python"
prepare_runtime "$runtime"
# Existing inference workers can keep using the runtime during a weights download.
if [[ "$family" == plamo ]]; then
    "$python" -I -c 'import mlx_lm, numba' >/dev/null 2>&1 ||
        install_packages "$python" 'mlx-lm==0.32.2' 'numba==0.68.1'
else
    "$python" -I -c 'import mlx_lm' >/dev/null 2>&1 ||
        install_packages "$python" 'mlx-lm==0.32.2'
fi
if [[ "$family" == writing ]]; then
    export HF_HUB_DISABLE_XET=1 HF_HUB_DOWNLOAD_TIMEOUT=60
fi
"$python" -I - "$repository" "$revision" "$model_dir" "$marker" "$family" <<'INSTALL'
from pathlib import Path
import sys
from huggingface_hub import snapshot_download

repository, revision, directory, marker, family = sys.argv[1:]
patterns = ["*.safetensors", "*.json", "*.jsonl", "*.model", "*.jinja", "LICENSE*"]
if family == "plamo":
    patterns += ["modeling_plamo_mlx.py", "tokenization_plamo.py", "LICENSE/en", "LICENSE/ja"]
if family == "writing":
    patterns = ["model.safetensors", "config.json", "tokenizer.json", "tokenizer_config.json",
                "chat_template.jinja", "model.safetensors.index.json", "vocab.json", "merges.txt", "LICENSE*"]
    if repository == "mlx-community/Qwen3.5-9B-MLX-4bit":
        patterns += ["model-00001-of-00002.safetensors", "model-00002-of-00002.safetensors"]
snapshot_download(repository, revision=revision, local_dir=directory,
                  allow_patterns=patterns, token=False)
Path(marker).write_text(revision, encoding="ascii")
INSTALL
