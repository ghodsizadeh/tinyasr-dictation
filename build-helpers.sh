#!/bin/bash
# Builds the two TinyASR helpers in build/: pi-voice-tinyasr makes the final transcript and
# tinyasr-live streams words while you speak. Needs Rust and a C compiler.
set -euo pipefail
cd "$(dirname "$0")"
revision=39021c5372df3d311c9968583c60331e03ab097b
source=build/tinyasr-src

command -v cargo >/dev/null || { echo 'Install Rust first: https://rustup.rs' >&2; exit 1; }
mkdir -p build
if [[ ! -d "$source/.git" ]]; then
    # Skip the models for the other languages, which are over 1 GB.
    git clone --quiet --filter=blob:none --no-checkout https://github.com/dkaraush/tinyasr.git "$source"
    git -C "$source" sparse-checkout set src include
fi
git -C "$source" checkout --quiet "$revision"
MACOSX_DEPLOYMENT_TARGET=13.0 cargo build --quiet --manifest-path "$source/Cargo.toml" --release --features c-api
for helper in tinyasr-cli:pi-voice-tinyasr tinyasr-live:tinyasr-live; do
    cc -O2 -mmacosx-version-min=13.0 -I "$source/include" "native/${helper%:*}.c" \
        "$source/target/release/libtinyasr.a" -o "build/${helper#*:}"
    "build/${helper#*:}" --version
done
