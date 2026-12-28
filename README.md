# TinyASR Dictation for macOS

A native menu-bar app for English and Persian dictation. It uses AppKit and AVFoundation, with no background server, Electron, Python, FFmpeg, or network calls at runtime. The packaged [TinyASR](https://huggingface.co/TelegramMessenger/TinyASR) model runs on the CPU while you speak. Live words come from a second local helper that streams the recording. The final pass uses the entire recording held in memory. The app does not save audio or transcript history to disk.

## Use

1. Open **TinyASR Dictation** in `~/Applications`. Click the microphone icon in the menu bar and choose **Enable Pasting…**. Allow it in **System Settings → Privacy & Security → Accessibility**. Quit and reopen the app if macOS asks.
2. Press **Control–Shift–L** between recordings to switch languages, or select **English** or **فارسی** in the menu. The menu bar shows **EN** or **FA**. Focus the field where you want text and press **Control–Shift–Space** to start. On first use, allow microphone access, then press the shortcut again.
3. The glass panel shows input levels and elapsed time. Words appear as you speak, updating about every 0.3 seconds, and can change until you stop. The pasted text comes from a separate, more accurate pass over the whole recording. Turn off **Show Live Preview** to hide the words and reduce CPU use.
4. Press **Control–Shift–Space** again to stop and paste the complete transcript once. A take stops automatically at 90 seconds, and the clock counts down through the last 10. If you connect or disconnect a microphone while recording, the app continues with the new default input. If none is available, it transcribes what it has. If pasting isn’t possible, for example because focus moved, the panel shows the transcript with a **Copy** button for 12 seconds. Press **Esc** while recording to discard it. The menu also has **Cancel Recording** and **Copy Last Transcript** if pasting is unavailable.

The app checks that the original app and any identifiable focused field or window are still active before pasting. It blocks pasting into secure fields and uses the system clipboard briefly for normal pasting. It then restores the previous clipboard contents, unless something else changed the clipboard meanwhile. If the previous contents are larger than 64 MB, the transcript is still pasted, but it stays on the clipboard instead. The transcript is marked as transient so clipboard managers that support the marker skip it. Others may still save it. Pressing **Copy Last Transcript** intentionally replaces the clipboard. The last transcript is held in memory until another successful recording or until you quit.

Choose **Settings…** in the menu to change either shortcut. A shortcut needs Control, Option, or Command, unless it is a function key. Turn on **Hold the dictation shortcut to talk** to record only while you hold the keys. A tap shorter than 0.3 seconds is discarded. **Open at login** starts the installed app when you log in.

## Build locally

Requires macOS 13+, Xcode or Command Line Tools, Rust, and the TinyASR CLI adapter built using the **TinyASR (optional)** section of `~/pi/pi-voice/README.md`. The helper is `~/.local/bin/pi-voice-tinyasr` by default; set `PI_VOICE_TINYASR_PATH` to override it. `build.sh` uses the same Hugging Face model cache as Pi Voice. To populate the cache, select TinyASR in Pi Voice, or fetch the two pinned assets into a separate directory:

```sh
mkdir -p models
base=https://huggingface.co/TelegramMessenger/TinyASR/resolve/7a22af6ecb5b28aab96afb92be6b528b079a4d7d/models
curl -fL "$base/en-fa.tzf.gz" -o models/en-fa.tzf.gz
curl -fL "$base/silero_vad.onnx.gz" -o models/silero_vad.onnx.gz
export TINYASR_MODELS_DIR="$PWD/models"
```

```sh
./setup-signing.sh      # once per Mac, before the first build
./build-live-helper.sh  # optional: build.sh runs it when needed (Rust, network on first run)
./build.sh --install     # omit --install to build without copying to ~/Applications
./smoke-test.sh         # checks file transcription, audio levels and live words
```

The app uses a local self-signed code-signing certificate in your login Keychain. Keep that identity across rebuilds and launch the installed copy in ~/Applications. Switching from the old ad-hoc signature may require granting Accessibility once more. The app is not notarized. TinyASR runtime source: [`dkaraush/tinyasr` at `39021c5`](https://github.com/dkaraush/tinyasr/tree/39021c5372df3d311c9968583c60331e03ab097b). TinyASR, the CLI adapter, and the language pack are GPL-3.0-or-later; this build is for personal use, not a distribution package.
