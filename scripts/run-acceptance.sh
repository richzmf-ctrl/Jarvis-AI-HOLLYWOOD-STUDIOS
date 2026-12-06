#!/usr/bin/env bash
# Runs scripts/acceptance.sh inside the Swift toolchain container with networking disabled.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
docker run --rm --network none -v "$ROOT":/src -w /src "${JARVIS_SWIFT_IMAGE:-jarvis-swift}" bash scripts/acceptance.sh
