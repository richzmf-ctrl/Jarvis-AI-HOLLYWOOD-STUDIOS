#!/usr/bin/env bash
# Downloads the free, local AI models that ship INSIDE the IPA. Runs on the GitHub Actions runner only —
# the app itself never downloads anything. Output: $OUT/{PocketTTS,StableDiffusion,bundle-info.json}
set -euo pipefail
OUT="${1:-models}"
mkdir -p "$OUT"
WORK="$(mktemp -d)"
INFO=()

# 1) Voice cloning: Kyutai Pocket TTS (int8, sherpa-onnx export). Weights CC-BY-4.0, code Apache-2.0.
if [ ! -f "$OUT/PocketTTS/lm_main.int8.onnx" ]; then
  echo "Downloading Pocket TTS…"
  curl -fsSL --retry 4 -o "$WORK/pocket.tar.bz2" \
    https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/sherpa-onnx-pocket-tts-int8-2026-01-26.tar.bz2
  tar -xjf "$WORK/pocket.tar.bz2" -C "$WORK"
  rm -rf "$OUT/PocketTTS" && mkdir -p "$OUT/PocketTTS"
  SRC="$WORK/sherpa-onnx-pocket-tts-int8-2026-01-26"
  for f in lm_flow.int8.onnx lm_main.int8.onnx encoder.onnx decoder.int8.onnx text_conditioner.onnx vocab.json token_scores.json LICENSE README.md; do
    cp "$SRC/$f" "$OUT/PocketTTS/"
  done
fi
INFO+=('{"id":"builtin-pocket-tts","displayName":"Pocket TTS int8 (Kyutai) via sherpa-onnx","source":"github.com/k2-fsa/sherpa-onnx releases · tts-models/sherpa-onnx-pocket-tts-int8-2026-01-26","license":"Weights CC-BY-4.0 (Kyutai, kyutai/pocket-tts); ONNX export & code Apache-2.0"}')

# 2) Image generation: Apple's compiled Core ML Stable Diffusion (split-einsum = Neural Engine). OpenRAIL licences.
if [ ! -d "$OUT/StableDiffusion/TextEncoder.mlmodelc" ]; then
  REPOS="${SD_REPOS:-apple/coreml-stable-diffusion-2-1-base-palettized apple/coreml-stable-diffusion-v1-5-palettized apple/coreml-stable-diffusion-2-1-base apple/coreml-stable-diffusion-v1-5}"
  PICK=""; REPO=""
  for r in $REPOS; do
    if curl -fsSL --retry 3 "https://huggingface.co/api/models/$r" -o "$WORK/api.json"; then
      PICK=$(python3 - "$WORK/api.json" <<'PY'
import json, re, sys
files = [s["rfilename"] for s in json.load(open(sys.argv[1])).get("siblings", [])]
for pat in [r"split_einsum_v2.*compiled\.zip$", r"split_einsum.*compiled\.zip$"]:
    hits = sorted(f for f in files if re.search(pat, f))
    if hits: print(hits[0]); break
PY
)
      if [ -n "$PICK" ]; then REPO="$r"; break; fi
    fi
  done
  if [ -z "$PICK" ]; then echo "::error::No compiled split-einsum Core ML Stable Diffusion found"; exit 1; fi
  echo "Downloading $REPO/$PICK …"
  curl -fSL --retry 4 -o "$WORK/sd.zip" "https://huggingface.co/$REPO/resolve/main/$PICK"
  mkdir -p "$WORK/sd" && unzip -q "$WORK/sd.zip" -d "$WORK/sd"
  DIR=$(dirname "$(find "$WORK/sd" -type d -name TextEncoder.mlmodelc | head -1)")
  rm -rf "$OUT/StableDiffusion" && mkdir -p "$OUT/StableDiffusion"
  cp -R "$DIR"/. "$OUT/StableDiffusion/"
  case "$REPO" in
    *2-1*) LIC="CreativeML Open RAIL++-M (Stability AI SD 2.1 base; Core ML conversion by Apple)";;
    *)     LIC="CreativeML Open RAIL-M (SD 1.5; Core ML conversion by Apple)";;
  esac
  printf '%s\nSource: https://huggingface.co/%s (%s)\nLicence: %s\nUse-based restrictions of the licence apply.\n' "Stable Diffusion (Core ML)" "$REPO" "$PICK" "$LIC" > "$OUT/StableDiffusion/LICENSE.txt"
  echo "$REPO|$PICK|$LIC" > "$OUT/StableDiffusion/.source"
fi
IFS='|' read -r REPO PICK LIC < "$OUT/StableDiffusion/.source"
INFO+=("{\"id\":\"builtin-sd\",\"displayName\":\"Stable Diffusion — $(basename "$REPO") (built-in, Core ML)\",\"source\":\"huggingface.co/$REPO · $PICK\",\"license\":\"$LIC\"}")

# 3) Screenwriter: Qwen3 4B Instruct (2507), GGUF Q4_K_M, run by llama.cpp. Apache-2.0.
if ! ls "$OUT"/LLM/*.gguf >/dev/null 2>&1; then
  LLM_REPOS="${LLM_REPOS:-unsloth/Qwen3-4B-Instruct-2507-GGUF bartowski/Qwen_Qwen3-4B-Instruct-2507-GGUF Qwen/Qwen3-4B-GGUF}"
  LPICK=""; LREPO=""
  for r in $LLM_REPOS; do
    if curl -fsSL --retry 3 "https://huggingface.co/api/models/$r" -o "$WORK/llm.json"; then
      LPICK=$(python3 - "$WORK/llm.json" <<'PY'
import json, re, sys
files = [s["rfilename"] for s in json.load(open(sys.argv[1])).get("siblings", [])]
for pat in [r"Q4_K_M\.gguf$", r"q4_k_m\.gguf$", r"Q4_K_S\.gguf$"]:
    hits = sorted(f for f in files if re.search(pat, f) and "/" not in f)
    if hits: print(hits[0]); break
PY
)
      if [ -n "$LPICK" ]; then LREPO="$r"; break; fi
    fi
  done
  if [ -z "$LPICK" ]; then echo "::error::No Qwen3 4B GGUF found"; exit 1; fi
  echo "Downloading $LREPO/$LPICK …"
  rm -rf "$OUT/LLM" && mkdir -p "$OUT/LLM"
  curl -fSL --retry 4 -o "$OUT/LLM/$LPICK" "https://huggingface.co/$LREPO/resolve/main/$LPICK"
  printf 'Qwen3 4B Instruct (GGUF)\nSource: https://huggingface.co/%s (%s)\nLicence: Apache-2.0 (Qwen3 by Alibaba Cloud)\nRun with llama.cpp (MIT).\n' "$LREPO" "$LPICK" > "$OUT/LLM/LICENSE.txt"
  echo "$LREPO|$LPICK" > "$OUT/LLM/.source"
fi
IFS='|' read -r LREPO LPICK < "$OUT/LLM/.source"
INFO+=("{\"id\":\"builtin-llm\",\"displayName\":\"Qwen3 4B Instruct — $LPICK (built-in, llama.cpp)\",\"source\":\"huggingface.co/$LREPO · $LPICK\",\"license\":\"Apache-2.0 (Qwen3); llama.cpp MIT\"}")

( IFS=,; echo "[${INFO[*]}]" ) > "$OUT/bundle-info.json"
python3 -m json.tool "$OUT/bundle-info.json" >/dev/null
rm -rf "$WORK"
du -sh "$OUT"/* || true
