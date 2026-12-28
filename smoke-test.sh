#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app=${1:-build/TinyASR Dictation.app}

plutil -lint "$app/Contents/Info.plist"
codesign --verify --deep --strict "$app"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
say -o "$work/spoken.aiff" 'Hello, this is a local transcription test.'
text=$("$app/Contents/MacOS/TinyASRDictation" --transcribe-file en "$work/spoken.aiff")
printf '%s\n' "$text"
grep -Eiq 'local transcription test' <<< "$text"
draft_test=$("$app/Contents/MacOS/TinyASRDictation" --test-draft en "$work/spoken.aiff")
[[ "$draft_test" == "$text" ]]
echo 'Input levels, early draft and unchanged final transcript verified.'
