# Sourced by the in-app download scripts. Keep Python private to this user
# and stable across upgrades, even when the app is moved or replaced.
umask 077
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
contents="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
uv="$contents/MacOS/uv"
if [[ -f "$contents/Package.swift" ]]; then
    # Also support developers invoking the source scripts after a local build.
    uv="$contents/build/fathertongue.app/Contents/MacOS/uv"
fi
[[ -x "$uv" ]] || exit 1
export UV_PYTHON_INSTALL_DIR="$HOME/Library/Application Support/fathertongue/Python"
export UV_CACHE_DIR="$HOME/Library/Caches/fathertongue/uv"
export UV_NO_CONFIG=1 UV_NO_PROGRESS=1
unset VIRTUAL_ENV PYTHONPATH PYTHONHOME
prepare_runtime() {
    if [[ ! -x "$1/bin/python" ]]; then
        "$uv" venv --managed-python --allow-existing --python 3.12 "$1"
    fi
}
install_packages() {
    "$uv" pip install --only-binary :all: --python "$@"
}

# Download policies for the MLX and Hub installers. Match exact
# pins, even if the installer was launched outside the app. New revisions
# require an independent review. See scripts/check-model-licenses.py.
check_download_terms() {
    local slug="$1" sha="$2" required receipt
    [[ "$slug" =~ ^[a-zA-Z0-9][a-zA-Z0-9_.-]{0,95}/[a-zA-Z0-9][a-zA-Z0-9_.-]{0,95}$ &&
       "$slug" != *..* && "$slug" != *--* && "$sha" =~ ^[a-f0-9]{40}$ ]] || return 2
    case "$slug@$sha" in
        Supertone/supertonic-3@3cadd1ee6394adea1bd021217a0e650ede09a323) required=openrail-m-0d944a9110fed9a9-v1 ;;
        mlx-community/Qwen3-4B-Instruct-2507-4bit@50d427756c6b1b2fe0c0a10f67fbda1fc8e82c1b) return 0 ;;
        mlx-community/Qwen3.5-0.8B-4bit@da28692b5f139cb0ec58a356b437486b7dac7462) return 0 ;;
        mlx-community/Qwen3.5-0.8B-MLX-4bit@5d894f8cc4ef3e6c88537bf3746ed262f549da6a) return 0 ;;
        mlx-community/Qwen3.5-2B-MLX-4bit@93760be4f1f69842a46bc13dbdc0f19e291392a3) return 0 ;;
        mlx-community/Qwen3.5-4B-MLX-4bit@32f3e8ecf65426fc3306969496342d504bfa13f3) return 0 ;;
        mlx-community/Qwen3.5-9B-MLX-4bit@938d8919941c6e7efd3c7150eff7fe9d12afa631) return 0 ;;
        mlx-community/translategemma-12b-it-4bit@f3dcfd54df14672fbcf0731086fb47a797a943ae) required=gemma-2026-04-01-policy-2024-02-21-v1 ;;
        mlx-community/translategemma-4b-it-4bit@5788ec08c047f3f2e17808101b8d9566ac930d58) required=gemma-2026-04-01-policy-2024-02-21-v1 ;;
        pfnet/plamo-3-translate-0.8b-MLX-4bit@1e4243070fec9e40810240f894b60a86c792fc10) required=plamo-2026-11-17-v1 ;;
        pfnet/plamo-3-translate-2b-MLX-4bit@b37bcfc26711a619f4e58abafc77262a8425483c) required=plamo-2026-11-17-v1 ;;
        pfnet/plamo-3-translate-8b-MLX-4bit@79cbecfbceadb4b330b7e54a73f9a068cfa4e7ba) required=plamo-2026-11-17-v1 ;;
        supertone-oss-archive/supertonic-3@aafc6e32416a594460b32413efc49d7fe4ce6d46) required=openrail-m-0d944a9110fed9a9-v1 ;;
        *) required=external-review-v1 ;;
    esac
    receipt="$HOME/Library/Application Support/fathertongue/Model Agreements/${slug/\//--}@$sha.txt"
    if [[ ! -f "$receipt" ]] || ! printf '%s' "$required" | /usr/bin/cmp -s - "$receipt"; then
        printf 'Review the terms for %s in the Mac model catalog before downloading.\n' "$slug" >&2
        return 1
    fi
}
