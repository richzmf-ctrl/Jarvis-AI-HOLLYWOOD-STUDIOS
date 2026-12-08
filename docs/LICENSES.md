# License inventory

## Code in this repository
All Swift code (`JarvisCore`, `jarvis-cli`, the iOS app) was written for this project and has **no third-party Swift package dependencies**.
That includes the SHA-256, ZIP/DEFLATE, Fountain parser and compositor, which are implemented from scratch.

## System frameworks (Apple SDK license, part of iOS)
SwiftUI, UIKit, AVFoundation, AVKit, Vision, Core Image, Core ML, Speech, PhotosKit / PhotosUI, PDFKit, FoundationModels (iOS 26), SQLite3 (system library).

## Companion and tooling
| Component | License | Used for |
|---|---|---|
| SQLite (libsqlite3) | Public domain | Linux builds of JarvisCore |
| FFmpeg 6.1 (system package) | LGPL-2.1+ / GPL-2+, depending on the build | Companion probe, composite and render. Invoked as an external program, not linked. |
| Swift toolchain (`swift:6.0-noble` image) | Apache-2.0 with Runtime Library Exception | Building and testing |
| XcodeGen | MIT | Generating the Xcode project on the Mac |

## Optional models (not bundled)
See `docs/MODELS.md`. The Llama 3.2 Community License has its own use and attribution terms; read it before you use those weights.

## Production content
The *Synchronised Motion: Under the Mistletoe* materials in `Productions/` are an adaptation workspace for the owner's own story world.
The underlying characters and story remain the property of their rights holder(s). Holiday elements are marked as proposed creative
additions until they are checked against the original source. Any real person's likeness or voice requires a consent record in the Digital Actor Factory.
