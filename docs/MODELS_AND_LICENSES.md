# Models, dependencies and licences

## Compiled-in dependencies (pinned in `project.yml`)
| Package | Version | Licence | Use |
|---|---|---|---|
| [apple/ml-stable-diffusion](https://github.com/apple/ml-stable-diffusion) | commit `ea2805dc` | MIT (code) | Core ML text-to-image / image-to-image pipeline |
| ↳ huggingface/swift-transformers | 0.1.8 (pinned by the above) | Apache-2.0 | Tokenizer support used by the pipeline |
| [weichsel/ZIPFoundation](https://github.com/weichsel/ZIPFoundation) | 0.9.21 | MIT | DRM-free EPUB unpacking, backups, release packages |

Apple system frameworks used: SwiftUI, SwiftData, FoundationModels (iOS 26+), Core ML, Vision, NaturalLanguage, Speech, AVFoundation, Core Image, Accelerate, PDFKit, PencilKit, PhotosUI.

## Evaluated, not integrated in V0.1.0 (and why)
| Project | Status |
|---|---|
| mlx-swift / mlx-swift-lm | Works on iOS, but v3 requires separate tokenizer/downloader packages and Swift macros; the Apple Foundation Model already provides a free on-device LLM on iPhone 16 Pro. Planned as an optional second LLM backend. |
| llama.cpp | No maintained SwiftPM product; ships XCFrameworks per release. Planned alternative backend. |
| whisper.cpp | Replaced by Apple Speech with `requiresOnDeviceRecognition = true` (no model download needed). |
| sherpa-onnx | Planned for reference-conditioned TTS (V0.5.0). Not enabled: no voice cloning is claimed. |
| Readium Swift Toolkit | Heavy dependency tree; V0.1.0 parses DRM-free EPUB directly (container.xml → OPF spine) and refuses DRM. |
| TAESD | Would speed up diffusion previews; needs a Core ML conversion. Future. |
| Filament | 3D rendering not used: V0.1.0 is live-action only. |
| Video diffusion models | None verified to fit iPhone 16 Pro (8 GB RAM) at usable quality. Reported as **Not available**. |

## Model weights (not bundled — imported by you)
ZMF never downloads or executes code. Weights are imported manually from Files and only loaded by engines compiled into the app.

**Image model (recommended):** a Core ML Stable Diffusion build for iOS, e.g. Apple's
`coreml-stable-diffusion-2-1-base-palettized` (*split_einsum* variant, ~1.0 GB) or `coreml-stable-diffusion-v1-5-palettized`.
Unzip so the folder contains `TextEncoder.mlmodelc`, `Unet.mlmodelc` (or `UnetChunk1/2`), `VAEDecoder.mlmodelc`,
optional `VAEEncoder.mlmodelc` (enables image-to-image), `vocab.json`, `merges.txt`. These weights are licensed under the
**CreativeML OpenRAIL-M** licence (SD 1.x/2.x) — read and follow its use restrictions.

**Language model:** Apple's on-device foundation model — governed by Apple's iOS licence; no download.
