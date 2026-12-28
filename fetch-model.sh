#!/bin/bash
# Downloads the pinned English/Persian model and voice activity model (about 35 MB) to models/.
# build.sh verifies their checksums.
set -euo pipefail
cd "$(dirname "$0")"
base=https://huggingface.co/TelegramMessenger/TinyASR/resolve/7a22af6ecb5b28aab96afb92be6b528b079a4d7d/models
mkdir -p models
for file in en-fa.tzf.gz silero_vad.onnx.gz; do
    [[ -f "models/$file" ]] && continue
    curl -fL --progress-bar "$base/$file" -o "models/$file.part"
    mv "models/$file.part" "models/$file"
done
