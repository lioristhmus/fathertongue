#!/bin/bash
# Run on a developer Mac using the built app. No changes to the user's models.
set -euo pipefail
app="${1:?pass an absolute .app path}"
[[ "$app" = /* && -x "$app/Contents/MacOS/uv" ]]
root="$(mktemp -d)"
trap 'rm -rf -- "$root"' EXIT
home="$root/Fresh Model User"
mkdir -p "$home/tmp"
policy='(version 1) (allow default)
  (deny file-read* (subpath "/opt/homebrew") (subpath "/usr/local") (subpath "/Library/Developer/CommandLineTools")
        (literal "/usr/bin/python3") (literal "/usr/bin/xcrun") (literal "/usr/bin/swift")
        (literal "/usr/bin/install_name_tool") (literal "/usr/bin/otool")
        (literal "/usr/bin/xcode-select") (literal "/usr/bin/clang") (subpath "/Applications/Xcode.app"))'
clean() {
    env -i HOME="$home" CFFIXED_USER_HOME="$home" TMPDIR="$home/tmp/" PATH=/usr/bin:/bin:/usr/sbin:/sbin LANG=en_US.UTF-8 \
        /usr/bin/sandbox-exec -p "$policy" "$@"
}
resources="$app/Contents/Resources"
private="$home/Library/Application Support/fathertongue/Laya Multilingual/runtime"
test ! -e "$private"
clean /bin/bash -euo pipefail -c '
    source "$1/model-runtime.sh"
    prepare_runtime "$2"
    install_packages "$2/bin/python" "laya-mlx==0.12.0"
' -- "$resources" "$private"
policy+=' (deny network*)'
clean "$private/bin/python" -I -B - <<'PY'
from pathlib import Path
import sys
import laya_mlx
root = (Path.home() / "Library/Application Support/fathertongue").resolve()
assert Path(sys.base_prefix).resolve().is_relative_to(root / "Python")
assert Path(laya_mlx.__file__).resolve().is_relative_to(root / "Laya Multilingual/runtime")
print("Verified private interpreter and Laya under empty home", sys.version.split()[0])
PY
if [[ -n "${2:-}" ]]; then
    clean "$private/bin/python" -I -B "$resources/laya-worker.py" "$2" --check
    echo "Offline inference passed"
fi
