# Teams speaker names

On virtual calls Minuta labels remote speech with the real name of whoever Teams shows as speaking, instead of a generic "Otros".

## How it works

`SpeakerWatcher` polls the **new Microsoft Teams desktop app** (bundle id `com.microsoft.teams2`, process `MSTeams`) through the macOS accessibility API while you record:

1. It sets `AXManualAccessibility` on the app element. Teams is built on WebView2 (Chromium), which only exposes its accessibility tree when asked.
2. The small *Meeting compact view* window contains an `AXDocumentNote` node whose title reads `Nobody is speaking` or `<Name> is speaking` (and `You are speaking is speaking` for yourself).
3. Each change is appended with a timestamp to `speakers.jsonl` in the recording folder.
4. After transcription, each remote segment is assigned the name that was active for most of its duration.

The accessibility permission is requested at first launch. `Scripts/ax_dump.swift` dumps an app's accessibility tree (read-only) if you need to investigate how a different app or Teams version exposes this. Its output contains participant names, so don't share it.

## Limits

- Verified on Teams build 26304 on macOS 26 with an **English** interface. The node titles are localized text, so other languages need their own suffixes; they haven't been verified.
- Only the **desktop** app. The web client and other meeting apps are not read.
- When two people speak at once Teams highlights one, so they appear as one speaker.
- Teams can change this structure at any time. If names stop appearing, transcription still works and falls back to "Otros".
- Another project (pennel) documented a different marker (`vdi-frame-occlusion`) on older builds; it was absent in the build tested here.
