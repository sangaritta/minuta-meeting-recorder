# Minuta: private, on-device meeting recorder and transcriber for macOS

[Español](README.es.md)

Minuta is a lightweight **menu-bar app for Apple Silicon Macs** that records your meetings and transcribes them **entirely on your machine**. No cloud, no account, no audio ever leaves your Mac.

- **Virtual meetings** (Teams, Zoom, Meet…): records system audio and your microphone on separate channels.
- **In-person meetings**: records the microphone only.
- **Import** any audio or video file and transcribe it.
- **Searchable history** in a local SQLite database, with export to `.txt`.
- **Two transcription engines**: Apple's on-device `SpeechTranscriber` (fast) or Whisper large-v3 on the Apple GPU through MLX (maximum accuracy).
- **Crash-safe recordings**: audio is written to disk continuously; if the app or Mac dies mid-meeting, the recording is recovered at next launch.
- **Real speaker names on Microsoft Teams calls**, read from the desktop app through the macOS accessibility API.
- Global shortcut `⌃⌥R`, microphone chooser, low idle CPU and memory.

## Why Minuta

Meeting recorders usually upload your audio to a server. Minuta doesn't: recording, transcription and storage all happen locally, which matters for confidential calls, legal or health conversations, and anything under an NDA. The only network use is the one-time download of the transcription models.

## Requirements

- Mac with **Apple Silicon**
- **macOS 26** for the Apple engine (macOS 15 or later runs with the Whisper engine only)
- [Homebrew](https://brew.sh) `ffmpeg` (`brew install ffmpeg`)
- Swift toolchain (Xcode or Command Line Tools) to build
- [`uv`](https://docs.astral.sh/uv/) only if you want the Whisper engine

## Download

Grab the latest `Minuta-*-arm64.zip` from [Releases](https://github.com/sangaritta/minuta-meeting-recorder/releases/latest), unzip it and move `Minuta.app` to `/Applications`. The build is ad-hoc signed and not notarized, so macOS will block the first launch: right-click the app, choose **Open**, then confirm. To use the Whisper engine, build from source.

## Build from source

```bash
git clone https://github.com/sangaritta/minuta-meeting-recorder.git
cd minuta-meeting-recorder

# optional: Whisper engine (downloads ~3 GB model once; everything afterwards runs offline)
./Scripts/setup.sh

# build, sign and install to /Applications
./Scripts/build_app.sh --install
```

If you have a code-signing certificate in your keychain the script uses it, so macOS permissions survive rebuilds; otherwise it signs ad-hoc. On first launch Minuta asks for the permissions it needs: microphone, screen and system audio recording (to capture meeting audio), and accessibility (to read Teams speaker names).

## Usage

1. Click the menu-bar icon, choose **Virtual** or **Presencial** (in person), pick a microphone and press **Iniciar grabación** (or `⌃⌥R`).
2. Press stop. Minuta finalizes the audio and transcribes it in the background.
3. Open **Historial** to read, search, copy or export the transcript.
4. To transcribe a file, drag it onto the menu window or use **Importar audio/video…**.

Use headphones in virtual meetings: if the remote voices play through speakers, your microphone picks them up too. Minuta removes most of that echo in software, but headphones are cleaner.

## Engines

| Engine | Speed (measured) | Memory (measured) | Notes |
|---|---|---|---|
| Apple `SpeechTranscriber` | 106 min of audio in 29 s | ~25 MB | Good punctuation. Does not auto-detect language (defaults to Spanish for "Auto"). |
| Whisper large-v3 (MLX) | ~95 s per 10 min of audio | ~3.8 GB peak | Processes audio in 10-minute blocks so memory stays flat on long meetings. |

On one 106-minute Spanish (Latin American) call, compared against Microsoft Teams' own transcript, Apple's engine covered 85.4 % of Teams' words with 91.3 % precision; Whisper scored similarly over the first 10 minutes. That is a single recording, not a benchmark. Details and caveats in [docs/engines.md](docs/engines.md).

## Documentation

- [Architecture](docs/architecture.md): recording pipeline, formats, data layout.
- [Engines](docs/engines.md): measurements and how to choose.
- [Teams speaker names](docs/teams-speaker-names.md): how names are read, and its limits.
- [Privacy](docs/privacy.md): what stays on your Mac and what touches the network.
- [Project page](https://sangaritta.github.io/minuta-meeting-recorder/)

## Known limitations

- Speaker names work only with the **new Teams desktop app** and were verified with an **English** interface. Two people talking at once appear as one speaker.
- The interface is currently in Spanish.
- Microsoft Teams recordings that live in OneDrive or SharePoint can't be fetched automatically yet; download the file and import it.
- A Linux/CUDA port is planned but not started.

## License

[MIT](LICENSE)
