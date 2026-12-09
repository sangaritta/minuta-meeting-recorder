# AGENTS.md

Guidance for AI coding agents working in this repository.

## What this is
Minuta: a macOS menu-bar app (Swift package, SwiftUI `MenuBarExtra`) that records meetings and transcribes them on-device. Apple Silicon only. See `README.md` and `docs/architecture.md`.

## Build and run
- Build and install: `./Scripts/build_app.sh --install` (assembles `build/Minuta.app`; there is no Xcode project).
- Compile only: `swift build -c release`.
- Optional Whisper engine: `./Scripts/setup.sh` (needs `uv`; downloads about 3 GB once).
- Runtime dependency: `ffmpeg`/`ffprobe` from Homebrew (`/opt/homebrew/bin`).
- There is no automated test suite yet. Verify changes by building and, for audio or transcription changes, running the app on a short recording.

## Conventions
- Swift 6 toolchain in Swift 5 language mode; deployment target macOS 15. APIs from macOS 26 (`SpeechTranscriber`) must stay behind `@available(macOS 26.0, *)` / `#available`.
- User-facing strings are in Spanish.
- Everything stays local: do not add network calls, telemetry or cloud services. The only allowed downloads are the speech models.
- Recording must stay crash-safe: audio is streamed to FLAC while recording and finalized later. Don't change this to a format that is only valid after close.

## Privacy rules for contributions
- Never commit recordings, transcripts, `.vtt`, `.har` files or accessibility dumps (they contain real names). `.gitignore` blocks the common ones.
- Benchmarks may be published as numbers only, never with meeting text.
