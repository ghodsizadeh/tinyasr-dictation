<div align="center">

<img src="Assets/AppIcon.png" width="128" alt="TinyASR Dictation icon">

# TinyASR Dictation

**Press a shortcut, talk, and your words appear in whatever app you're using.**
Private, offline dictation for macOS in English and Persian (فارسی).

![macOS 13+](https://img.shields.io/badge/macOS-13%2B-black)
![Swift](https://img.shields.io/badge/Swift-AppKit-F05138)
![License: GPL v3](https://img.shields.io/badge/license-GPL--3.0-blue)

</div>

- **Offline.** Speech recognition runs on your Mac's CPU. The app makes no network calls, and it never saves audio or transcripts to disk.
- **Free to run.** No account, API key or subscription.
- **Small.** The speech model is 33 MB, and the whole app is about 41 MB. No Electron, Python or background server.
- **Fast.** Words appear while you speak. The final transcript of a 6-second recording took 0.29 seconds on an M1.
- **Bilingual.** Switch between English and Persian with a shortcut. Persian text runs right to left.

Speech recognition is by [TinyASR](https://github.com/dkaraush/tinyasr), a compact open-source model and runtime.

## Install

There is no prebuilt download yet, so you build the app yourself. You need macOS 13 or later, the Xcode Command Line Tools (`xcode-select --install`) and [Rust](https://rustup.rs).

```sh
git clone https://github.com/ghodsizadeh/tinyasr-dictation.git
cd tinyasr-dictation
./fetch-model.sh        # download the model, about 35 MB
./setup-signing.sh      # once per Mac: create a local signing certificate
./build.sh --install    # build, then copy to ~/Applications
```

Then set up the app:

1. Open **TinyASR Dictation** from `~/Applications`. A microphone icon appears in the menu bar.
2. Click it, choose **Enable Pasting…**, and allow the app in **System Settings → Privacy & Security → Accessibility**. Reopen the app if macOS asks.
3. Press the dictation shortcut once and allow microphone access.

## Use

| Action | Default shortcut |
| --- | --- |
| Start dictating, or stop and paste | <kbd>Control</kbd> <kbd>Shift</kbd> <kbd>Space</kbd> |
| Switch between English and Persian | <kbd>Control</kbd> <kbd>Shift</kbd> <kbd>L</kbd> |
| Discard the recording | <kbd>Esc</kbd> |

Click where you want the text, press the shortcut and talk. Press it again to paste.

The words you see while speaking are a quick draft and may change. The pasted text comes from a second, more accurate pass over the whole recording. A recording stops by itself after 90 seconds.

In **Settings…** you can change the shortcuts, turn on hold-to-talk, or open the app at login. Turn off **Show Live Preview** in the menu to hide the draft and use less CPU.

### If the text isn't pasted

The app pastes only if the field you started in is still active, and never into password fields. Otherwise it shows the transcript with a **Copy** button for 12 seconds. You can also choose **Copy Last Transcript** from the menu.

## Privacy

- Audio stays in memory and is discarded after transcription.
- Only the last transcript is kept, in memory, until your next recording or until you quit.
- Pasting uses the clipboard briefly and then restores what was there. If that was larger than 64 MB, the transcript stays on the clipboard instead.
- The transcript is marked as transient so clipboard managers can skip it. Some may still save it.

## How it works

```
microphone ─► 16 kHz audio in memory ─┬─► tinyasr-live ──────► draft words while you speak
                                      └─► pi-voice-tinyasr ──► final transcript ─► paste
```

The app is written in Swift with AppKit and AVFoundation. Two small C helpers link the TinyASR runtime and run as separate processes.

| Path | Purpose |
| --- | --- |
| `Sources/` | The menu-bar app |
| `native/` | The two TinyASR helpers |
| `build-helpers.sh` | Builds the helpers; `build.sh` runs it when needed |
| `smoke-test.sh` | Checks file transcription, audio levels and live words |

### Build options

- `./build.sh` without `--install` leaves the app in `build/`. Run `./smoke-test.sh` to test it.
- `TINYASR_MODELS_DIR` sets another folder for the model files. By default the build looks in the Hugging Face cache, then in `models/`.
- `PI_VOICE_TINYASR_PATH` uses an existing `pi-voice-tinyasr` helper instead of building one.

The app is signed with a certificate created on your Mac and is not notarized. Keep the certificate between builds so macOS remembers the Accessibility permission.

## License

[GPL-3.0-or-later](LICENSE), the same license as the TinyASR runtime.
