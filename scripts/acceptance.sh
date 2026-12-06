#!/usr/bin/env bash
# End-to-end acceptance run for JarvisCore + jarvis-cli. Intended to run inside a container started
# with `--network none` (no network interface at all) to prove offline operation:
#   scripts/swift-docker.sh is not used here; see scripts/run-acceptance.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c debug >/dev/null
CLI=.build/debug/jarvis-cli
OUT=test-output; R=$OUT/studio; M=$OUT/media
rm -rf "$OUT"; mkdir -p "$M"
step() { printf '\n=== %s ===\n' "$*"; }
J() { "$CLI" "$@" --root "$R"; }

step "0. Environment"
echo "network interfaces:"; (ls /sys/class/net 2>/dev/null || true) | tr '\n' ' '; echo
getent hosts example.com >/dev/null 2>&1 && echo "DNS: available" || echo "DNS: unavailable (offline)"
ffmpeg -version | head -1

step "1. Create and reopen a production project"
J init
J template --content Productions/SynchronisedMotion-UnderTheMistletoe
J projects
P=$(J projects | grep "Under the Mistletoe" | cut -d' ' -f1)
echo "reopened in a new process → project id $P"

step "2. Import and analyse source material (EPUB book + DOCX script)"
J import --project "$P" Tests/JarvisCoreTests/Fixtures/sample.epub
J import --project "$P" Tests/JarvisCoreTests/Fixtures/sample.docx

step "3. Local AI request (JARVIS command routing, on-device rules engine)"
J ask --project "$P" "JARVIS, turn this book into a Christmas movie."
J ask --project "$P" "JARVIS, add Oliver to the scene I just filmed."

step "4. Structured scene breakdown"
J breakdown --project "$P"

step "5. JARVIS — BEGIN PRODUCTION"
J ask --project "$P" "JARVIS — BEGIN PRODUCTION"

step "6. Record/import live-action footage (synthetic green-screen takes with dialogue audio)"
for n in 1 2 3 4 5 6 7 8 9; do
  ffmpeg -nostdin -v error -y -f lavfi -i "color=c=0x00FF00:s=1280x720:r=24:d=6" -f lavfi -i "color=c=0xC85A46:s=200x460:r=24:d=6" \
    -f lavfi -i "sine=frequency=$((220 + n * 30)):duration=6:sample_rate=48000" \
    -filter_complex "[0][1]overlay=x='240+t*40':y=170[v]" -map "[v]" -map 2:a -c:v libx264 -pix_fmt yuv420p -c:a aac -shortest "$M/scene$n.mp4"
  J take --project "$P" --scene $n --circle "$M/scene$n.mp4"
done
J run-jobs

step "7. Digital co-star layers + virtual set plates"
J shots --project "$P" --needs-costar | while read -r id slate rest; do
  ffmpeg -nostdin -v error -y -f lavfi -i "color=c=0x00FF00:s=480x720:r=24:d=6" -f lavfi -i "color=c=0x3C64C8:s=180x600:r=24:d=6" \
    -filter_complex "[0][1]overlay=x=150:y='80+10*sin(t*2)'[v]" -map "[v]" -c:v libx264 -pix_fmt yuv420p "$M/costar-$id.mp4"
  J costar --project "$P" --shot "$id" "$M/costar-$id.mp4"
done
for loc in "UNIVERSITY CAMPUS" "AQUATIC CENTER - POOL DECK" "DORMITORY - BEAU'S ROOM" "AQUATIC CENTER" "AQUATIC CENTER - LOCKER ROOM" "CAMPUS QUAD - CHRISTMAS TREE LIGHTING"; do
  f="$M/plate-$(echo "$loc" | tr -c 'A-Za-z0-9' '_').png"
  ffmpeg -nostdin -v error -y -f lavfi -i "color=c=0x14284B:s=1280x720" -vf "drawbox=x=0:y=500:w=1280:h=220:color=0x2E5C8A:t=fill,drawbox=x=900:y=120:w=180:h=380:color=0xF2D16B@0.8:t=fill" -frames:v 1 "$f"
  J plate --project "$P" --location "$loc" "$f"
done

step "8. Subject segmentation + compositing + VFX + assembly + mix + QC (pipeline resumes)"
J run-jobs

step "9. Edit multiple clips (split, trim, cross-dissolve, subtitle) and add music"
ffmpeg -nostdin -v error -y -f lavfi -i "sine=frequency=196:duration=90:sample_rate=48000" -af "volume=0.4,tremolo=f=2:d=0.6" -c:a aac "$M/music.m4a"
J music --project "$P" "$M/music.m4a"
J edit-split --project "$P" --at 8

step "10. Approve the cut and export (pipeline step 18) + explicit exports"
J approve --project "$P"
J run-jobs
J export --project "$P" --resolution 720p --codec HEVC --name first-cut-720p-hevc.mp4
J export --project "$P" --resolution 1080p --codec H.264 --name first-cut-1080p-h264.mp4   # sources are 720p → must be labelled upscaled
EXP=$(ls "$R"/"$P"/exports/first-cut-720p-hevc.mp4)
ffprobe -v error -show_entries stream=codec_type,codec_name,width,height,r_frame_rate -show_entries format=duration -of compact "$EXP"
echo "decode check (full decode, errors only):"; ffmpeg -v error -i "$EXP" -f null - && echo "decoded OK"
ffmpeg -nostdin -v error -y -ss 3 -i "$EXP" -frames:v 1 "$OUT/export-frame-3s.png"
ffmpeg -nostdin -v error -y -ss 20 -i "$EXP" -frames:v 1 "$OUT/export-frame-20s.png"

step "11. Swift reference compositor on a real frame (chroma segmentation + composite + snow)"
ffmpeg -nostdin -v error -y -ss 2 -i "$M/scene2.mp4" -frames:v 1 -vf scale=320:180 -c:v ppm "$OUT/fg.ppm"
ffmpeg -nostdin -v error -y -i "$(ls "$M"/plate-AQUATIC_CENTER___POOL_DECK*.png)" -vf scale=320:180 -c:v ppm "$OUT/plate.ppm"
J composite-frame "$OUT/fg.ppm" "$OUT/plate.ppm" "$OUT/swift-composite.ppm" --snow
ffmpeg -nostdin -v error -y -i "$OUT/swift-composite.ppm" "$OUT/swift-composite.png"

step "12. Interrupted job: kill -9 mid-render, then recover"
"$CLI" crash-demo --root "$R" & PID=$!      # the jarvis-cli process itself (not a wrapper shell)
sleep 3.4; kill -9 $PID; wait $PID 2>/dev/null || true
echo "jarvis-cli process $PID killed with SIGKILL mid-render"
ps -p $PID >/dev/null 2>&1 && echo "STILL RUNNING (test invalid)" || echo "confirmed: process $PID is gone"
J jobs | grep "Crash-recovery"
sleep 2.2
J recover
J run-jobs
J jobs --events | grep -A12 "Crash-recovery"

step "13. Skill Forge: detect gap → design → test → approve → resume task"
J forge-demo --approve

step "14. Privacy audit"
J privacy-audit

step "15. Production dashboard (measured)"
J status --project "$P"
