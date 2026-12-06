#!/usr/bin/env bash
# Runs a swift command for this package inside the Linux Swift toolchain container.
# Usage: scripts/swift-docker.sh build | test | run jarvis-cli ...
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
IMAGE="${JARVIS_SWIFT_IMAGE:-jarvis-swift}"
if ! docker image inspect "$IMAGE" >/dev/null 2>&1; then
  printf 'FROM swift:6.0-noble\nRUN apt-get update && apt-get install -y libsqlite3-dev ffmpeg espeak-ng fonts-dejavu-core python3 && rm -rf /var/lib/apt/lists/*\n' \
    | docker build --network host -t "$IMAGE" -
fi
exec docker run --rm --network none -v "$ROOT":/src -w /src "$IMAGE" swift "$@"
