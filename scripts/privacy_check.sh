#!/usr/bin/env bash
# TEST 19 (static part): the app target must not contain networking code or remote endpoints.
set -euo pipefail
cd "$(dirname "$0")/.."
pattern='URLSession|NWConnection|NSURLConnection|CFNetwork|WebSocket|https?://|URLRequest\('
if grep -RInE "$pattern" ZMFStudios --include='*.swift'; then
  echo "❌ Networking code or remote URL found in the app target (see above)."
  exit 1
fi
echo "✅ No networking APIs or remote endpoints in ZMFStudios/*.swift"
