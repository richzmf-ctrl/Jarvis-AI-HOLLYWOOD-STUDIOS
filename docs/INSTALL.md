# Installing the IPA

## 1. Download from GitHub
Actions → **Build ZMF Studios IPA** → latest successful run → *Artifacts* → **ZMFStudios-IPA**. Unzip it to get
`ZMFStudios-0.2.0-<build>-unsigned.ipa`. (Artifacts expire after 90 days; tagged releases do not.)

## 2. Sign and install (Signulous or similar)
1. Upload the `.ipa` to your signing service and sign it with your registered device certificate.
2. Install on the iPhone 16 Pro and trust the profile if asked (Settings › General › VPN & Device Management).

Notes:
- The workflow builds **unsigned** (`CODE_SIGNING_ALLOWED=NO`). The bundle id is `com.zmfhollywood.studios`; signing services usually rewrite it.
- The app requests the `increased-memory-limit` entitlement for image models. Whether it is granted depends on your certificate/provisioning profile. Without it, use **Eco** or **Balanced** profile and a 6-bit palettized image model.
- No entitlement for networking, iCloud or push is needed or used.
- The IPA is large (≈1.2–1.8 GB) because the image model and the voice-cloning model are **inside** it. Allow time for upload/signing and keep ~5 GB free on the iPhone.
- Background processing (`BGTaskScheduler`) is used only by the optional Autonomous Studio; iOS decides when it runs.

## 3. First launch checklist
- Settings › Apple Intelligence & Siri → turn on Apple Intelligence (enables the on-device language model; iOS 26+).
- Settings › Accessibility › Spoken Content › Voices → download an *Enhanced* or *Premium* English voice for table reads.
- **Studio › Model Manager** should list two *built-in* models (Stable Diffusion, Pocket TTS). Run each benchmark once.
- **Talent › Demo Actors** → *Generate demo headshots on-device* (≈20–40 s per actor on iPhone 16 Pro).
- Optional: import a different Core ML Stable Diffusion folder (see MODELS_AND_LICENSES.md).
- Your files are visible in **Files › On My iPhone › ZMF Studios** (backups, exports, release packages).
