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
live=$("$app/Contents/MacOS/TinyASRDictation" --test-live en "$work/spoken.aiff")
printf '%s\n' "$live"
(( $(wc -l <<< "$live") >= 3 ))
grep -Eiq 'local transcription' <<< "$live"
echo 'Input levels, live words and final transcript verified.'
