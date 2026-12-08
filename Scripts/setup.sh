#!/bin/bash
# Instala el motor de transcripcion (mlx-whisper) y descarga el modelo large-v3 (el más preciso).
# Despues de esto TODO corre en el equipo (la app arranca Python con HF_HUB_OFFLINE=1).
set -euo pipefail
SUPPORT="$HOME/Library/Application Support/Minuta"
mkdir -p "$SUPPORT"
[ -x "$SUPPORT/venv/bin/python" ] || uv venv --python 3.12 "$SUPPORT/venv"
uv pip install --python "$SUPPORT/venv/bin/python" mlx-whisper huggingface_hub
"$SUPPORT/venv/bin/python" - <<'PY'
from huggingface_hub import snapshot_download
p = snapshot_download("mlx-community/whisper-large-v3-mlx")
print("Modelo listo en", p)
PY
echo "OK: motor de transcripcion instalado"
