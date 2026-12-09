# Minuta: grabador y transcriptor de reuniones privado, 100 % en tu Mac

[English](README.md)

Minuta es una app ligera de **barra de menú para Macs con Apple Silicon** que graba tus reuniones y las transcribe **por completo en tu equipo**. Sin nube, sin cuenta, y el audio nunca sale de tu Mac.

- **Reuniones virtuales** (Teams, Zoom, Meet…): graba el audio del sistema y tu micrófono en canales separados.
- **Reuniones presenciales**: solo el micrófono.
- **Importar** cualquier audio o video y transcribirlo.
- **Historial con búsqueda** en una base SQLite local, con exportación a `.txt`.
- **Dos motores**: `SpeechTranscriber` de Apple (rápido) o Whisper large-v3 en la GPU de Apple vía MLX (máxima precisión).
- **Grabaciones a prueba de fallos**: el audio se escribe al disco de forma continua; si la app o el Mac se apagan en plena reunión, la grabación se recupera al abrir.
- **Nombres reales de los hablantes en Teams**, leídos de la app de escritorio con la API de accesibilidad de macOS.
- Atajo global `⌃⌥R`, selector de micrófono, poco CPU y memoria en reposo.

## Requisitos

- Mac con **Apple Silicon**
- **macOS 26** para el motor de Apple (con macOS 15 o posterior solo funciona Whisper)
- `ffmpeg` de Homebrew (`brew install ffmpeg`)
- Herramientas de Swift (Xcode o Command Line Tools)
- [`uv`](https://docs.astral.sh/uv/) solo si quieres el motor Whisper

## Descarga

Baja el `Minuta-*-arm64.zip` más reciente desde [Releases](https://github.com/sangaritta/minuta-meeting-recorder/releases/latest), descomprímelo y mueve `Minuta.app` a `/Applications`. La app tiene firma ad-hoc y no está notarizada, así que macOS bloqueará el primer arranque: clic derecho, **Abrir** y confirma. Para usar Whisper, compila desde el código.

## Compilar desde el código

```bash
git clone https://github.com/sangaritta/minuta-meeting-recorder.git
cd minuta-meeting-recorder

# opcional: motor Whisper (descarga ~3 GB una vez; después todo corre sin red)
./Scripts/setup.sh

# compila, firma e instala en /Applications
./Scripts/build_app.sh --install
```

Si tienes un certificado de firma en el llavero, el script lo usa para que los permisos de macOS sobrevivan a cada compilación; si no, firma ad-hoc. Al abrirla, Minuta pide los permisos que necesita: micrófono, grabación de pantalla y audio del sistema, y accesibilidad (para leer los nombres en Teams).

## Uso

1. Clic en el icono de la barra de menú, elige **Virtual** o **Presencial**, el micrófono, y pulsa **Iniciar grabación** (o `⌃⌥R`).
2. Detén la grabación. Minuta cierra el audio y lo transcribe en segundo plano.
3. En **Historial** lees, buscas, copias o exportas la transcripción.
4. Para transcribir un archivo, arrástralo a la ventana del menú o usa **Importar audio/video…**.

En reuniones virtuales usa audífonos: si las voces remotas suenan por bocinas, tu micrófono también las capta. Minuta elimina casi todo ese eco por software, pero con audífonos queda más limpio.

## Motores

| Motor | Velocidad (medida) | Memoria (medida) | Notas |
|---|---|---|---|
| `SpeechTranscriber` de Apple | 106 min de audio en 29 s | ~25 MB | Buena puntuación. No detecta idioma (en "Auto" usa español). |
| Whisper large-v3 (MLX) | ~95 s por cada 10 min de audio | ~3,8 GB de pico | Procesa en bloques de 10 min para mantener la memoria estable. |

En una llamada de 106 minutos en español latino, contra la transcripción propia de Teams, el motor de Apple cubrió el 85,4 % de las palabras de Teams con 91,3 % de precisión. Es una sola grabación, no un benchmark; los detalles están en [docs/engines.md](docs/engines.md).

## Documentación

- [Arquitectura](docs/architecture.md)
- [Motores](docs/engines.md)
- [Nombres de hablantes en Teams](docs/teams-speaker-names.md)
- [Privacidad](docs/privacy.md)

## Limitaciones conocidas

- Los nombres solo funcionan con la **app nueva de Teams para escritorio** y se verificaron con interfaz **en inglés**. Dos personas hablando a la vez aparecen como una.
- Las grabaciones de Teams en OneDrive o SharePoint aún no se descargan solas: baja el archivo e impórtalo.
- El port a Linux/CUDA está planeado pero no iniciado.

## Licencia

[MIT](LICENSE)
