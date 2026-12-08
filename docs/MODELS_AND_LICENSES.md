# Models, dependencies and licences

## AI models bundled inside the IPA
The GitHub Actions build downloads these **on the runner** (`scripts/fetch_models.sh`) and copies them into
`ZMFStudios.app/BundledModels/`. The app never downloads anything and has no networking code (`scripts/privacy_check.sh`).
Everything runs on the iPhone, offline, with no accounts, credits or fees.

| Model | Folder | Size (approx.) | Licence | Use |
|---|---|---|---|---|
| Kyutai **Pocket TTS** int8 (sherpa-onnx export `sherpa-onnx-pocket-tts-int8-2026-01-26`) | `PocketTTS/` | ~190 MB | Weights **CC-BY-4.0** (Kyutai); export & code Apache-2.0 | Zero-shot voice cloning (English) from a 5–15 s authorised reference |
| Apple Core ML **Stable Diffusion** (first available of `apple/coreml-stable-diffusion-2-1-base-palettized`, `…-v1-5-palettized`, …; *split_einsum* compiled) | `StableDiffusion/` | ~1–1.5 GB | **CreativeML Open RAIL(++)-M** — use restrictions apply | Headshots, storyboards, posters (512 px stills) |
| Apple on-device Foundation Model | — (part of iOS 26 + Apple Intelligence) | — | Apple iOS licence | Screenwriting, ideas, analysis |

`BundledModels/bundle-info.json` records the exact source and licence of the build you installed; the Model Manager shows it.
Attribution: *Pocket TTS © Kyutai, CC-BY-4.0.*

### Built-in language model (V0.2.0)

| | |
|---|---|
| Model | Qwen3 4B Instruct 2507, GGUF Q4_K_M (≈2.5 GB), first available of `unsloth/Qwen3-4B-Instruct-2507-GGUF`, `bartowski/Qwen_Qwen3-4B-Instruct-2507-GGUF`, `Qwen/Qwen3-4B-GGUF` |
| Licence | Apache-2.0 (Alibaba Cloud Qwen team) |
| Runtime | llama.cpp prebuilt XCFramework, release `b6500` (MIT), Metal GPU offload |
| Context | 6,144 tokens; long plans/books are condensed chunk by chunk, never truncated silently |
| Memory | ≈2.5 GB weights (memory-mapped) + ≈0.9 GB KV cache; unloaded before image generation and filming |

### Demo actor reference voices
`Resources/DemoVoices/demo_*.wav` are **synthetic** voices of the ten **fictional** demo actors. They were generated with
KittenTTS micro v0.8 (Apache-2.0) and pitch-shifted (`scripts/voice_tools/`). No real person's voice was recorded or cloned.

## Compiled-in dependencies (pinned in `project.yml`)
| Package | Version | Licence | Use |
|---|---|---|---|
| [apple/ml-stable-diffusion](https://github.com/apple/ml-stable-diffusion) | commit `ea2805dc` | MIT (code) | Core ML text-to-image / image-to-image pipeline |
| ↳ huggingface/swift-transformers | pinned by the above | Apache-2.0 | Tokenizer support used by the pipeline |
| [k2-fsa/sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) | 2.0.3 (static xcframework) | Apache-2.0 | On-device TTS / voice-cloning runtime |
| ↳ onnxruntime (csukuangfj/onnxruntime-libs) | 1.28.2 | MIT | Inference runtime used by sherpa-onnx |
| [weichsel/ZIPFoundation](https://github.com/weichsel/ZIPFoundation) | 0.9.21 | MIT | DRM-free EPUB unpacking, backups, release packages |

Apple system frameworks used: SwiftUI, SwiftData, FoundationModels (iOS 26+), Core ML, Vision, NaturalLanguage, Speech,
AVFoundation (incl. Personal Voice), Core Image, Accelerate, PDFKit, PencilKit, PhotosUI, BackgroundTasks.

## Honest limits
| Capability | Status |
|---|---|
| Photorealistic video generation (text/image-to-video), lip-sync, facial reenactment | **Not available.** No model fits iPhone 16 Pro memory/thermals at usable quality. Final cuts use filmed or imported footage. |
| Voice cloning | **Available**, English only, approximation of timbre/accent; consent required; all output labelled synthetic. |
| Actor "evolution" | Career XP and skills are bookkeeping; measured quality is reported separately and never inflated. |
| Music generation | Not available. |

## Evaluated, not integrated
| Project | Why |
|---|---|
| mlx-swift-lm / llama.cpp | A second ~1–2 GB LLM would push the IPA past GitHub's 2 GiB release-asset limit; Apple's Foundation Model already runs on iPhone 16 Pro. |
| ZipVoice (sherpa-onnx) | Larger than Pocket TTS for similar English cloning quality. |
| Video diffusion models | None verified on-device. |
