"""Transcribe un audio con mlx-whisper (large-v3) y escribe JSON.
Uso: transcribe.py <audio> <salida.json> [idioma|auto] [segundos_max]
Procesa por bloques para que la memoria sea constante aunque la reunion dure horas.
Todo corre en el equipo; la app lo lanza con HF_HUB_OFFLINE=1."""
import json
import os
import shutil
import subprocess
import sys

import numpy as np
import mlx.core as mx
import mlx_whisper

MODEL = os.environ.get("MINUTA_MODEL", "mlx-community/whisper-large-v3-mlx")
SR = 16000
CHUNK = 600.0     # segundos por bloque
OVERLAP = 5.0     # solapamiento para no cortar frases

audio, out = sys.argv[1], sys.argv[2]
lang = sys.argv[3] if len(sys.argv) > 3 and sys.argv[3] != "auto" else None
limit = float(sys.argv[4]) if len(sys.argv) > 4 else None

FFMPEG = os.environ.get("MINUTA_FFMPEG") or shutil.which("ffmpeg") or "/opt/homebrew/bin/ffmpeg"
FFPROBE = os.path.join(os.path.dirname(FFMPEG), "ffprobe")

try:   # tope de memoria de la GPU: 6 GB, el sistema nunca se ahoga por esto
    mx.set_memory_limit(6 * 1024 ** 3)
except Exception:
    pass


def duration():
    r = subprocess.run([FFPROBE, "-v", "error", "-show_entries", "format=duration",
                        "-of", "default=nw=1:nk=1", audio], capture_output=True, text=True)
    return float(r.stdout.strip() or 0)


def decode(start, length):
    """Un bloque como float32 mono 16 kHz, sin cargar el archivo completo."""
    cmd = [FFMPEG, "-nostdin", "-v", "error", "-ss", f"{start:.3f}", "-t", f"{length:.3f}",
           "-i", audio, "-ac", "1", "-ar", str(SR), "-f", "f32le", "pipe:1"]
    raw = subprocess.run(cmd, capture_output=True, check=True).stdout
    return np.frombuffer(raw, dtype=np.float32)


total = duration()
if limit:
    total = min(total, limit)

segments, language = [], None
t = 0.0
while t < total:
    s0 = max(0.0, t - OVERLAP)
    s1 = min(total, t + CHUNK)
    pcm = decode(s0, s1 - s0)
    if pcm.size > SR and float(np.abs(pcm).max()) >= 0.003:   # bloque silencioso: se salta
        res = mlx_whisper.transcribe(
            pcm, path_or_hf_repo=MODEL, verbose=None, language=lang,
            condition_on_previous_text=False,
        )
        language = language or res.get("language")
        for s in res.get("segments", []):
            text = (s.get("text") or "").strip()
            if not text:
                continue
            if s.get("no_speech_prob", 0) > 0.6 and s.get("avg_logprob", 0) < -1.0:
                continue
            if not any(ch.isalnum() for ch in text):
                continue
            a, b = float(s["start"]), float(s["end"])
            i0, i1 = int(a * SR), int(b * SR)
            chunk = pcm[i0:max(i1, i0 + 1)]
            if chunk.size and float(np.sqrt(np.mean(chunk.astype(np.float64) ** 2))) < 0.004:
                continue
            mid = s0 + (a + b) / 2
            if not (t <= mid < s1 or (s1 >= total and mid >= t)):   # el solape lo cubre el bloque vecino
                continue
            segments.append({"start": s0 + a, "end": s0 + b, "text": text})
    del pcm
    mx.clear_cache()
    print(f"bloque {t / 60:.0f}-{s1 / 60:.0f} min listo, {len(segments)} segmentos", file=sys.stderr, flush=True)
    t += CHUNK

with open(out, "w", encoding="utf-8") as f:
    json.dump({"language": language, "segments": segments}, f, ensure_ascii=False)
