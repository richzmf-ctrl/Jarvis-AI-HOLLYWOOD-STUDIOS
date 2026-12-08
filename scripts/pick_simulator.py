#!/usr/bin/env python3
"""Reads `xcrun simctl list devices available -j` from stdin and prints the best iPhone simulator UDID."""
import json, sys
data = json.load(sys.stdin)["devices"]
best = None
for runtime, devices in data.items():
    if "iOS" not in runtime:
        continue
    for d in devices:
        name = d.get("name", "")
        if not name.startswith("iPhone"):
            continue
        score = (("16 Pro" in name) * 10 + ("Pro" in name) * 2, runtime)
        if best is None or score > best[0]:
            best = (score, d["udid"], name, runtime)
if not best:
    sys.exit("No iPhone simulator available")
print(best[1])
print(f"Using {best[2]} ({best[3]})", file=sys.stderr)
