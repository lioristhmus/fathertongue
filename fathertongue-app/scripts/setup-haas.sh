#!/bin/bash
set -euo pipefail
base="$HOME/Library/Application Support/fathertongue/Haas"
model=Haas-ja-v1.5-fp16
mkdir -p "$base"
cd "$base"
if [[ -e "$model" ]]; then echo "Already installed: $base/$model"; exit 0; fi
stage="$(mktemp -d "$base/.download.XXXXXXXX")"
trap 'rm -rf -- "$stage"' EXIT
cd "$stage"
revision=d94a9ea278fe0b23d2e4fcc3c4d5e11d547ee061
fetch() {
    mkdir -p "$(dirname "$1")"
    curl -fsSL --retry 3 --connect-timeout 20 --max-time 1800 "https://huggingface.co/third-intelligence/Haas-ja-v1.5-CoreML/resolve/$revision/$model/$1" -o "$1"
    if [[ ${#2} == 64 ]]; then
        echo "$2  $1" | shasum -a 256 -c -
    else
        [[ "$({ printf 'blob %s\0' "$(stat -f%z "$1")"; cat "$1"; } | shasum -a 1 | cut -d' ' -f1)" == "$2" ]] || exit 1
    fi
}
fetch encoder.mlpackage/Data/com.apple.CoreML/weights/weight.bin 90a686077c009938e203f5c48f3b6889a4b8922805c7f08adc184f615783c4d1
fetch speaker.mlpackage/Data/com.apple.CoreML/weights/weight.bin 13a78a7d6f35498948a22c42b857093723566f12e0dbc90566a7abb5ec9c2fe8
fetch decoder.bin 204b6001f3b2e7b7bd0e1092f74b2ce65eac72ba6fb7016ea93a9c59aa74a02a
fetch encoder.mlpackage/Data/com.apple.CoreML/model.mlmodel d19a17a376bfe932cb9667c9bdeda18fd4c4456f271e476f70c021e78a987309
fetch speaker.mlpackage/Data/com.apple.CoreML/model.mlmodel a7dcf44e354f716258b2173b34988292e579df5144d865e7123b7ba75e202b00
fetch tokenizer.json 10054aabdd1e04ac2dac3785579b00f4a7ce5533
fetch mel_filterbank.f32 eb5cf9eb93b8038062ebc849b14ec85098abe1c915bc22262be8ad336bcf563a
fetch vocab.json 099e9e84cdb6981963a96d12198e277d8310e20e
fetch mel_window.f32 a8d8172ffa08872772c28daae7960ceeab0e6a08
fetch config.json 493f13f144e7d7f16bbd8dd5ce4a3c859c87444a
fetch encoder.mlpackage/Manifest.json b0173ae99b41e7d392bb7559c81d1a38fe39e416
fetch speaker.mlpackage/Manifest.json 3883cdbf6795ed64da37abd7cfc41b29b099a998
cd "$base"
[[ ! -e "$model" ]] && mv "$stage" "$model"
du -sh "$model"
