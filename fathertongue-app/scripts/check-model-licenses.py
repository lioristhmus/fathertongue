"""Offline source release check. Never load user settings, models or credentials."""
import hashlib
import re
import shutil
import subprocess
import tempfile
from pathlib import Path

app = Path(__file__).resolve().parents[1]
root = app.parent
core = app / "Sources/FatherTongueCore"
resources = app / "Resources"
inventory = (root / "MODEL_LICENSES.md").read_text()
swift = (core / "ModelLicense.swift").read_text()
pins = re.findall(r'"([\w./-]+)": \("([a-f0-9]{40})", \.(\w+)\)', swift)
versions = dict(re.findall(r'case \.(\w+): "([a-z0-9.-]+)"', swift))
terms = {
    "PLaMo-ja.txt": "835e967f5a744c4a337e474f9f23a4cb879a6ac442fcc3e3a557df07d561c68a",
    "PLaMo-en.txt": "0a91796807d0f1641a0543f2ace9a973190d3acd71a6336251988af410d6c2f7",
    "Supertonic-3.txt": "0d944a9110fed9a9602d60e0423a272903e7bd21ab060490774efc77c2275e9f",
    "Notice.txt": "32ac2e21bc397cf44a98d569dde8229f436f6789ffe91135c0fb8ff664eb0534",
}
labels = {"mit": "MIT", "apache": "Apache-2.0", "bsd": "BSD-3-Clause",
          "plamo": "PLaMo Community License", "gemma": "Gemma Terms of Use", "rail": "Open RAIL-M"}


def check(condition, message):
    if not condition:
        raise SystemExit("Model license check failed — " + message)


for name, digest in terms.items():
    check(hashlib.sha256((root / "ModelTerms" / name).read_bytes()).hexdigest() == digest,
          "review the changed agreement and bump its version before packaging " + name)
check(len(pins) == len(set(repo for repo, _, _ in pins)) == 24, "review the inventory")
check(sum(key in versions for _, _, key in pins) == 7, "review confirmation requirements")
for repo, revision, key in pins:
    check("https://huggingface.co/" + repo + "/tree/" + revision + ") | " + labels[key] + " |" in inventory, repo)

# Keep the catalog and the separate, user-initiated installation paths in sync.
reviewed = {name: sha for name, sha, _ in pins}
whisper = (core / "WhisperSpeech.swift").read_text()
speech = (core / "SpeechServices.swift").read_text()
writing = (core / "WritingModel.swift").read_text()
suggestions = (app / "Sources/FatherTongueApp/ModelSuggestions.swift").read_text()
refs = re.findall(r'repository: "([^"]+)", filename: "[^"]+",\s+revision: "(\w+)"', whisper)
refs += re.findall(r'\("((?:pfnet|mlx-community)/[^"]+)",\s*"(\w+)"', speech)
refs += [("mlx-community/" + repo, sha) for repo, sha in re.findall(r'"([^"\n]+-4bit)", "(\w{40})"', writing)]
check(len(refs) == 18, "recheck built-in models")
for repo, revision in refs:
    check(reviewed.get(repo) == revision, "unexpected built-in revision " + repo)
extra = {"mlx-community/" + repo for repo in re.findall(r'\.chat\("[^"]+", "([^"]+)"', suggestions)}
extra.update(re.findall(r'path: "([\w.-]+/[\w.-]+)"', suggestions))
check(extra.issubset(reviewed), "review the new suggestions")
for path, name in [(app / "scripts/setup-haas.sh", "third-intelligence/Haas-ja-v1.5-CoreML"),
                   (app / "scripts/setup-supertonic.sh", "Supertone/supertonic-3"),
                   (resources / "setup-laya.sh", "aac6fef/laya-multilingual-mlx")]:
    check(name in path.read_text() and reviewed[name] in path.read_text(), name)
server = (root / "fathertongue/server/src/plamo.ts").read_text()
check(versions["plamo"] in server, "bridge agreement version")
snapshots = re.findall(r'models--pfnet--([^/]+)/snapshots/([a-f0-9]{40})', server)
check(len(snapshots) == 2, "review browser snapshots")
for model, sha in snapshots:
    check(reviewed["pfnet/" + model] == sha, model)

# Probe installer decisions using a disposable fake HOME and no network.
# The dummy executable is never used and cannot install packages.
with tempfile.TemporaryDirectory(prefix="model check ") as tmp:
    home = Path(tmp)
    support = home / "Library/Application Support/fathertongue/Model Agreements"
    support.mkdir(parents=True)
    runtime = home / "Resources/model-runtime.sh"
    runtime.parent.mkdir()
    shutil.copyfile(resources / "model-runtime.sh", runtime)
    fake = home / "MacOS/uv"
    fake.parent.mkdir()
    fake.write_text("#!/bin/sh\nexit 99\n")
    fake.chmod(0o700)

    def decision(repo, sha, allow):
        result = subprocess.run(["/bin/bash", "-euo", "pipefail", "-c",
                                 'source "$1"; check_download_terms "$2" "$3"', "--",
                                 str(runtime), repo, sha], env={"HOME": tmp}, capture_output=True, timeout=5)
        check(result.returncode == (0 if allow else 1), repo + " installer check " + str(allow))

    installers = [row for row in pins if row[2] in versions or row[0].startswith("mlx-community/Qwen")]
    installers.append(("example/external", "a" * 40, "unreviewed"))
    for name, rev, rule in installers:
        decision(name, rev, rule not in versions)
        if rule in versions:
            file = support / (name.replace("/", "--") + "@" + rev + ".txt")
            file.write_text("obsolete")
            decision(name, rev, False)
            file.write_text(versions[rule])
            decision(name, rev, True)
        decision(name, "b" * 40, False)

print("Verified catalog, terms, installer checks and bridge for", len(pins), "snapshots")
