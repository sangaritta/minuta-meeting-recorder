# Transcription engines

Choose the engine from the **Motor** picker in the menu. The default is Apple on macOS 26; if Apple fails and the Whisper engine is installed, Minuta falls back to Whisper automatically.

## Apple `SpeechTranscriber`

- Requires macOS 26. The language model is downloaded once by the system (`AssetInventory`).
- Locales available during testing: `es-MX`, `es-US`, `es-ES`, `es-CL` (Spanish) plus English.
- Does **not** detect the language. In Minuta, "Auto" maps to `es-MX`; choose English explicitly for English audio.
- Returns long blocks. Minuta splits them at pauses longer than 0.8 s, at sentence ends, or at about 20 s, using per-word time ranges.
- No speaker labels.

## Whisper large-v3 (MLX)

- Model `mlx-community/whisper-large-v3-mlx` (about 3 GB), installed by `Scripts/setup.sh`, run on the Apple GPU. Override with the environment variable `MINUTA_MODEL`.
- Audio is decoded and transcribed in 10-minute blocks with a 5-second overlap, with the GPU cache cleared between blocks. A first version that loaded a 105-minute recording in one go exhausted the system's memory; the block design keeps usage flat.
- The app launches it with `HF_HUB_OFFLINE=1`, so it never touches the network.

## Measurements

One recording: a 106-minute, two-person, mono Teams call in Latin American Spanish, with Teams' own transcript as the reference. Teams' transcript is not ground truth, so figures below measure agreement with it, not true word error rate. Overlapping speech is the main source of disagreement because the file is a single mixed channel.

| | Apple | Whisper large-v3 |
|---|---|---|
| Time, first 10 min | 11 s | 95 s |
| Peak memory, first 10 min | 21 MB | 3.8 GB |
| Agreement with Teams, first 10 min (coverage / precision) | 86.9 % / 92.7 % | 85.1 % / 93.0 % |
| Whole call (106 min) | 29 s, 85.4 % / 91.3 % | not run |

Apple's agreement stayed between 80 % and 88 % in every 20-minute stretch of the call. Both engines missed short interjections that overlap the other speaker, and both do better on Minuta's own stereo recordings, where each person is on a separate channel.

Method: words are lowercased and tokenized, and agreement is the size of the matching blocks from Python's `difflib.SequenceMatcher` divided by the reference word count (coverage) or the hypothesis word count (precision).
