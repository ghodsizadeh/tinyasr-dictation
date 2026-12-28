#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

revision=7a22af6ecb5b28aab96afb92be6b528b079a4d7d
cache=${HF_HUB_CACHE:-${HF_HOME:-$HOME/.cache/huggingface}/hub}
assets=${TINYASR_MODELS_DIR:-}
if [[ -z "$assets" ]]; then
    assets=$cache/models--TelegramMessenger--TinyASR/snapshots/$revision/models
    if [[ ! -r "$assets/en-fa.tzf.gz" || ! -r "$assets/silero_vad.onnx.gz" ]]; then assets=models; fi
fi
helper=${PI_VOICE_TINYASR_PATH:-build/pi-voice-tinyasr}
live=build/tinyasr-live
app='TinyASR Dictation.app'

if [[ ! -x "$live" || native/tinyasr-live.c -nt "$live" ||
      ( -z "${PI_VOICE_TINYASR_PATH:-}" && ( ! -x "$helper" || native/tinyasr-cli.c -nt "$helper" ) ) ]]; then
    ./build-helpers.sh
fi
if [[ ! -x "$helper" || ! -r "$assets/en-fa.tzf.gz" || ! -r "$assets/silero_vad.onnx.gz" ]]; then
    printf '%s\n' 'Missing TinyASR helper or language pack. Run ./fetch-model.sh first. See README.md.' >&2
    exit 1
fi
if [[ $("$helper" --version) != 'pi-voice-tinyasr 1 (TinyASR API 10)' ]]; then
    printf '%s\n' 'Incompatible helper. Run ./build-helpers.sh.' >&2
    exit 1
fi

if [[ $("$live" --version) != 'tinyasr-live 1 (TinyASR API 10)' ]]; then
    printf '%s\n' 'Incompatible live helper. Run ./build-helpers.sh.' >&2
    exit 1
fi

verify() {
    local digest
    digest=$(shasum -a 256 "$1")
    if [[ ${digest%% *} != "$2" ]]; then
        printf 'Model checksum mismatch: %s\n' "$1" >&2
        exit 1
    fi
}
verify "$assets/en-fa.tzf.gz" 026ec5da9f9eede7619f2c18e1fe2766a389dd6368f998572d2edc7cb9e36411
verify "$assets/silero_vad.onnx.gz" 4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13

identity=$(security find-identity -p codesigning "$HOME/Library/Keychains/login.keychain-db" |
    awk '/"TinyASR Dictation Local Signing"/ {print $2}')
if [[ ! "$identity" =~ ^[[:xdigit:]]{40}$ ]]; then
    echo "Expected exactly one TinyASR signing identity. Run ./setup-signing.sh once." >&2
    exit 1
fi
requirement='identifier "local.tinyasr.dictation" and certificate leaf = H"'"$identity"'"'

mkdir -p build
stage=$(mktemp -d build/stage.XXXXXX)
trap 'rm -rf "$stage"' EXIT
contents="$stage/$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"
cp Info.plist "$contents/Info.plist"
icons="$stage/AppIcon.iconset"
mkdir "$icons"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" Assets/AppIcon.png --out "$icons/icon_${size}x${size}.png" >/dev/null
    sips -z "$((size * 2))" "$((size * 2))" Assets/AppIcon.png --out "$icons/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$icons" -o "$contents/Resources/AppIcon.icns"
cp "$helper" "$contents/MacOS/pi-voice-tinyasr"
cp "$live" "$contents/MacOS/tinyasr-live"
gzip -dc "$assets/en-fa.tzf.gz" > "$contents/Resources/en-fa.tzf"
gzip -dc "$assets/silero_vad.onnx.gz" > "$contents/Resources/silero_vad.onnx"

xcrun swiftc -swift-version 5 -target "$(uname -m)-apple-macos13.0" -Osize \
    Sources/*.swift -o "$contents/MacOS/TinyASRDictation"
codesign --force --sign - --timestamp=none "$contents/MacOS/pi-voice-tinyasr"
codesign --force --sign - --timestamp=none "$contents/MacOS/tinyasr-live"
codesign --force --sign "$identity" --timestamp=none -r="designated => $requirement" "$stage/$app"
codesign --verify -R="$requirement" "$stage/$app"
codesign --verify --deep --strict "$stage/$app"
rm -rf "build/$app"
mv "$stage/$app" "build/$app"
printf 'Built %s/build/%s\n' "$PWD" "$app"

if [[ ${1:-} == --install ]]; then
    mkdir -p "$HOME/Applications"
    if /usr/bin/pgrep -u "$(id -u)" -x TinyASRDictation >/dev/null; then
        printf '%s\n' 'Quit TinyASR Dictation before installing the new build.' >&2
        exit 1
    fi
    rm -rf "$HOME/Applications/$app"
    ditto "build/$app" "$HOME/Applications/$app"
    printf 'Installed %s/Applications/%s\n' "$HOME" "$app"
fi
