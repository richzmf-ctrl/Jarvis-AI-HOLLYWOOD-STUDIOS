# Installing the IPA

## 1. Download from GitHub
Actions → **Build ZMF Studios IPA** → latest successful run → *Artifacts* → **ZMFStudios-IPA**. Unzip it to get
`ZMFStudios-0.1.0-<build>-unsigned.ipa`. (Artifacts expire after 90 days; tagged releases do not.)

## 2. Sign and install (Signulous or similar)
1. Upload the `.ipa` to your signing service and sign it with your registered device certificate.
2. Install on the iPhone 16 Pro and trust the profile if asked (Settings › General › VPN & Device Management).

Notes:
- The workflow builds **unsigned** (`CODE_SIGNING_ALLOWED=NO`). The bundle id is `com.zmfhollywood.studios`; signing services usually rewrite it.
- The app requests the `increased-memory-limit` entitlement for image models. Whether it is granted depends on your certificate/provisioning profile. Without it, use **Eco** or **Balanced** profile and a 6-bit palettized image model.
- No entitlement for networking, iCloud or push is needed or used.

## 3. First launch checklist
- Settings › Apple Intelligence & Siri → turn on Apple Intelligence (enables the on-device language model; iOS 26+).
- Settings › Accessibility › Spoken Content › Voices → download an *Enhanced* or *Premium* English voice for table reads.
- Optional: import a Core ML Stable Diffusion folder in **Studio › Model Manager** (see MODELS_AND_LICENSES.md).
- Your files are visible in **Files › On My iPhone › ZMF Studios** (backups, exports, release packages).
