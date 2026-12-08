# Privacy

Minuta is designed so that your meetings never leave your Mac.

## Stays on your Mac

- Audio recordings, transcripts and history (`~/Library/Application Support/Minuta/`).
- Transcription, with either engine.
- Speaker names read from Teams.

Minuta has no account, no telemetry, no analytics and no server component.

## Touches the network

- **Whisper model download**, once, from Hugging Face when you run `Scripts/setup.sh`. After that the app launches Python with `HF_HUB_OFFLINE=1`.
- **Apple speech model download**, once, handled by macOS the first time you transcribe in a language.
- Building from source downloads Swift and Python dependencies as usual.

## Permissions and why

| Permission | Used for |
|---|---|
| Microphone | Recording your voice. |
| Screen and system audio recording | Capturing meeting audio (ScreenCaptureKit; the tiny video stream is discarded). |
| Accessibility | Reading who is speaking in Teams. Only the Teams window is read. |

## Your responsibility

Recording a conversation can require the consent of everyone in it, depending on where you live. Tell participants you are recording.
