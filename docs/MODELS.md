# Local AI models

JARVIS works with **no downloaded models**: built-in Apple frameworks plus deterministic engines (rules, parsers,
planners, compositors). Optional models are **never downloaded automatically**.

## Built in (nothing to install)
| ID | Task | Notes |
|---|---|---|
| apple.foundation-models.system | Language | iOS 26 and an Apple Intelligence device (iPhone 16 Pro qualifies). Apple Intelligence must be on in Settings. |
| apple.vision.person-segmentation | Segmentation | Video-stable person matte for co-star compositing |
| apple.vision.foreground-instance-mask | Segmentation | Any salient subject (iOS 17+) |
| apple.vision.body-pose, object-tracking, face-landmarks | Analysis | Capture QC; no face synthesis |
| apple.speech.on-device | Speech recognition | `requiresOnDeviceRecognition`; refuses rather than falling back to a server |
| apple.avspeech.system-voices | Temp voices | Synthetic temporary voices; no voice cloning |

## Optional: you supply the file and its SHA-256
| ID | License | Status |
|---|---|---|
| gguf.llama-3.2-3b-instruct-q4km | Llama 3.2 Community License | Catalogue entry and verified import only. **The llama.cpp runtime is not linked in V0.1.0.** |
| gguf.qwen2.5-1.5b-instruct-q4km | Apache-2.0 | Same as above |
| coreml.depth-anything-v2-small | Apache-2.0 | Catalogue entry only; no inference wired up |

### Installing optional weights offline
1. On a computer, download the file from the model's official page. Record the SHA-256 published there, or compute it on a copy you trust.
2. Move the file to the iPhone with AirDrop, USB (Finder → Files) or the Files app.
3. In JARVIS, go to **Settings → Model Factory → Import weights from Files…**, enter the SHA-256 and pick the file.
   - Import is refused if the hash is missing or does not match, or if there is not enough disk space.

Downloading directly on the device is blocked unless you authorise the host under **Settings → Privacy**. Every request is logged.

## Companion language model
Run an OpenAI-compatible server on your own computer, for example `llama-server -m model.gguf --host 0.0.0.0 --port 8080`.
Then pair it under Settings using its LAN IP address or `.local` name. Public hostnames are refused.
