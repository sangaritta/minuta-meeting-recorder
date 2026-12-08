# Architecture

Swift package (`swift-tools-version: 6.0`, built in Swift 5 language mode), SwiftUI `MenuBarExtra`, `LSUIElement` app with no Dock icon. No Xcode project: `Scripts/build_app.sh` assembles the `.app` bundle by hand.

## Source map

| File | Role |
|---|---|
| `MinutaApp.swift` | App entry, menu-bar scene, global hotkey `⌃⌥R` (Carbon). Ignores `SIGPIPE`. |
| `AppState.swift` | Single observable state: recording lifecycle, import, transcription queue, history. |
| `Recorder.swift` | Capture. Virtual mode: ScreenCaptureKit (system audio plus `.microphone` output). In-person: `AVAudioEngine` tap. |
| `StemWriter.swift` | Streams each source into its own FLAC through an `ffmpeg` pipe. |
| `Transcriber.swift` | `Media` helpers (ffmpeg/ffprobe wrappers, finalize) and engine dispatch. |
| `AppleSpeech.swift` | Apple `SpeechTranscriber` engine (macOS 26). |
| `Scripts/transcribe.py` | Whisper engine, run in a subprocess. |
| `SpeakerWatcher.swift` | Reads Teams speaker names through accessibility. |
| `Permissions.swift` | Requests every permission at first launch. |
| `Database.swift` | SQLite3 C API: `recordings` and `segments` tables. |

## Recording pipeline and crash safety

1. Each source (system audio, microphone) is written to its **own FLAC file** while recording. FLAC is lossless and tolerates abrupt termination, unlike an `.m4a` whose index is only written on close.
2. A database row with status `recording` is inserted at the start.
3. On stop, the stems are mixed into `reunion.opus`:
   - virtual: stereo Opus, 64 kbps VoIP, **left = microphone ("Yo"), right = system audio ("Otros")**, with each channel delayed by its first-sample offset so they stay aligned;
   - in-person and imports: mono Opus, 32 kbps VoIP.
   The FLAC stems are then deleted.
4. At launch, any row still marked `recording` is finalized from whatever FLAC data reached disk, and queued for transcription.

## Transcription

Whatever the source, audio is first converted to 16 kHz mono WAV (one channel when the file is a stereo virtual recording), then sent to the selected engine. For virtual meetings the left channel is transcribed as "Yo" and the right as the remote speakers; segments are then merged by time. Because the microphone can pick up the remote voices through speakers, `dropEcho` discards a "Yo" segment when most of its words appear in an overlapping remote segment.

Whisper output is filtered against hallucinations on silence: low-confidence segments, segments with no letters, segments whose own audio energy is near zero, and tracks that are silent overall.

## Data layout

```
~/Library/Application Support/Minuta/
  minuta.sqlite          history and transcripts
  audio/<date>_<name>/   reunion.opus (or audio.opus), offsets.json, speakers.jsonl
  venv/                  Whisper engine (only if installed)
```
