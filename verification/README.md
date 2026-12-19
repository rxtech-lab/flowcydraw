# FlowcyDraw verification

[Editing diagram labels in Excalidraw and FlowcyDraw](text-editing.md) includes the interaction walkthrough, before and after screenshots, and regression checks.

## Store signing check, 19 December 2026

The [sandboxed Mac editor](screenshots/mac-sandbox-agent.png) opened a sample drawing with Foundation Models selected. All 91 Xcode tests passed. The Mac App Store package passed the [bundle and signature checks](../scripts/check-mac-store.py) after extraction. The exported iOS package contained a signed Quick Look extension with its own App Store profile for `app.flowcy.draw.thumbnails`. These were local exports. App Store Connect validation remains unverified.

## Original verification

Local run on 17 December 2026 with Xcode 27.2, Apple Swift 6.4.2, XcodeGen 2.45.4, Node 22.19.0 and Go 1.26.3. This is a prototype report. The physical iPad and signed iCloud demonstration remains open.

## Xcode project

The [project](../ios/FlowcyDraw.xcodeproj) passed property-list validation. Xcode reported seven targets and discovered the three shared application schemes. The original run resolved RxAgentSDK at `c32ca7a5edcac5efb16b2694a62ec844be40da02` and Sparkle 2.9.1.

| Run | Observed result |
|---|---|
| FlowcyDrawMac Debug | Locally signed sandbox build launched. Xcode Test passed 14 tests. The same 14 tests passed with Swift Package Manager. |
| FlowcyDrawMobile Debug | Two UI tests passed on each of two dedicated simulators. One drew a rectangle, returned to Projects, terminated, relaunched and reopened the drawing. The other checked the Agent inspector in iPad landscape or the lower sheet on iPhone. |
| Full Release builds | Unsigned arm64 builds passed on Mac and for a generic iOS device with MotionSwift 1.4.0. Both passed the [offline resource check](../scripts/check-welcome.sh). The embedded App Clip excludes the welcome project and MotionSwift resource bundles. |
| FlowcyDrawAppClip | Standalone unsigned Release build contained 10,607,178 bytes. The embedded Release copy contained 10,607,162 bytes. Both are unthinned and below the 15,000,000-byte engineering target. The simulator launched the invitation landing screen. These figures exclude distribution signing and store processing. |

## Automated evidence

| Suite | Scope and observed result |
|---|---|
| Discovery | Generated 200 nested drawings with identical names and distinct content fingerprints. All 200 had independent cards and nonempty previews. Original hashes and modification dates matched. Tests also covered external rename, unrelated replacement, reopening, collection persistence and forgetting a reference without deleting its file. |
| Scale | One SwiftPM run scanned 1,000 small generated files in 1.758 seconds. Opening another SQLite index instance and loading its catalog took 18.8 ms. These are local measurements of index work only. |
| Storage and previews | Checked modified versus visited state, independent duplicates, managed Trash and Restore, overwrite rejection, stale preview detection with a preserved modification date, rotated bounds, deleted shapes, viewport independence, blank scenes, malformed media and future format protection. Cloud metadata ordering, account separation, pending changes and observed removals used local simulations. |
| Edit and exchange | Swift saved a 31-point simulated pointer stroke in a managed copy of each fixture and reopened it in another library instance. Chromium imported three previews into IndexedDB. The official Excalidraw React editor added a rectangle and reopened the edited drawing. Its exported file retained the Swift stroke ID, seed, all 31 points and the unknown root property. The separate native tests exercised stroke undo, bound arrows, agent undo, grouping relationships, embedded images, libraries and nonempty PNG, PDF and SVG output. |
| Browser | TypeScript, all three Node tests, the production Next.js build and the Playwright suite passed. The browser suite exercised welcome playback and skipping, folder import, collection filtering, edit history, persistence, download and live rooms. Opening the imported drawing alone did not register an edit. |
| Collaboration | Go race tests ran against local SQLite. Five concurrent writers submitted 60 batches twice and retrieved consecutive history. Invalid invitations, authorization, view-only access, revocation, paused writes, old epochs and recovery from an encrypted replacement snapshot were tested. Two isolated Chromium profiles used test-only accounts with the Go server. They created and redeemed an invitation, approved a device, exchanged an edit, displayed a named cursor, removed the participant and rotated the key. The removed participant received a 403. |
| Cross-client primitives | A browser-generated envelope decrypted in Swift. A changed scope failed. Swift tests exercised nonce tie breaking, deletion preservation, a deferred interaction, encrypted queue restart, stale acknowledgments and selective undo after a peer edit. These tests do not constitute an independent security review. |
| Agent | A Playwright response fixture supplied three usage meters and two flowchart labels. The editor exported two shapes, two text elements and an arrow with both bindings. No chat call occurred at provider selection. The unconfigured service returned 503 for model and usage requests, exercising Retry. No live model ran in this check. |
| Packaging | Docker Compose configuration and both image builds passed. The isolated network returned 200 for the dashboard, health check, invitation route, icon, video and Apple association file. One idle sample showed 5.69 MiB for Go and 53.95 MiB for Next.js. Actionlint, shell syntax checks and strict kubeconform validation of all six objects passed. No remote deployment ran. |

Use [the root instructions](../README.md#build-and-verify) to repeat the tests. The [action inventory](../shared/parity/actions.json) tracks compatibility separately.

## Visual inspection

The [automated visual comparison](../shared/parity/README.md#visual-regression) passed locally for all 24 cases. Separate runs against altered Swift inputs detected a missing word, a changed fill, removed hatching and a connector drawn through its label at all three scales in both themes.

Screenshots came from the running Mac app, iOS simulators and Chromium. Apple review builds used the three included fixtures and an isolated library. The mobile appearance overrides were local to the review app. The browser account, usage values and generated labels in the Agent demonstration came from the test harness.

| Platform | Projects | Canvas | Agent | Collaboration |
|---|---|---|---|---|
| Mac | [Light](screenshots/mac-projects-light.png) · [Dark](screenshots/mac-projects.png) | [Light](screenshots/mac-canvas-light.png) · [Dark](screenshots/mac-canvas.png) | [Light](screenshots/mac-agent-light.png) · [Dark](screenshots/mac-agent.png) | [Light](screenshots/mac-share-light.png) · [Dark](screenshots/mac-share.png) |
| iPad | [Light](screenshots/pad-projects.png) · [Dark](screenshots/pad-projects-dark.png) | [Light](screenshots/pad-canvas.png) · [Dark](screenshots/pad-canvas-dark.png) | [Landscape](screenshots/pad-agent-landscape.png) · [Portrait](screenshots/pad-agent.png) · [Dark](screenshots/pad-agent-dark.png) | [Light](screenshots/pad-share.png) · [Dark](screenshots/pad-share-dark.png) |
| iPhone | [Light](screenshots/phone-projects.png) · [Dark](screenshots/phone-projects-dark.png) | [Light](screenshots/phone-canvas.png) · [Dark](screenshots/phone-canvas-dark.png) | [Light](screenshots/phone-agent.png) · [Dark](screenshots/phone-agent-dark.png) | [Light](screenshots/phone-share.png) · [Dark](screenshots/phone-share-dark.png) · [App Clip](screenshots/phone-clip.png) |
| Browser | [Light](screenshots/web-projects.png) · [Dark](screenshots/web-dark.png) · [Mobile](screenshots/web-mobile.png) | [Editor](screenshots/web-canvas.png) | [Fixture diagram](screenshots/web-agent-diagram.png) · [Retry](screenshots/web-agent.png) | [Share](screenshots/web-share.png) · [Live room](screenshots/web-room.png) |

![iPad landscape inspector](screenshots/pad-agent-landscape.png)

## Media and preservation

The [layered icon](../ios/Resources/FlowcyDraw.icon) uses the two transparent layers from [the built-in image generator](../ios/Resources/Artwork.md). The [web icon](../web/public/icon.png) was exported from the composition. The full [welcome composition](../web/public/Welcome/src/index.tsx) runs at 24 fps for 30 seconds. The four interactive slides target 60 fps and keep the original 6, 8, 8 and 8 second durations. Each plays once and holds its last frame without playback controls. Reduce Motion shows a still from each scene. MotionSwiftUI renders it on Apple devices and the MotionSwift browser worker samples the same scenes for display in the browser. Both keep localized captions and navigation accessible outside the artwork.

The MotionSwift welcome screen rendered in a [sandboxed Mac review build](screenshots/mac-welcome-motion.png) and on an iPhone 17 Pro simulator. The iPhone capture shows the [pencil drawing](screenshots/iphone-welcome-pencil.png) and the [completed first slide](screenshots/iphone-welcome-motion.png). The offline bundle check rejected test copies missing a PNG or the runtime engine.

The iPad mini simulator test checked that the opening and diagram animations advanced and settled without playback controls, stepped through the four chapters, started a drawing and verified that the properties panel stayed on the left and could be collapsed and reopened. [English](screenshots/ipad-welcome-en.png) · [Simplified Chinese](screenshots/ipad-welcome-zh.png) · [Chinese diagram](screenshots/ipad-welcome-diagram-zh.png) · [Floating properties](screenshots/ipad-floating-properties.png) · [Mac](screenshots/mac-welcome.png) · [Browser](screenshots/web-welcome.png) · [Browser with reduced motion](screenshots/web-welcome-zh.png)

The initial checksum inventory of `motion/Plan` contained 27 files. All 24 outside the three Film Studio SQLite files matched, including the planning video, captions, source, metadata and imported media. The bytes of `Library.store`, `Library.store-shm` and `Library.store-wal` changed. An isolated copy passed SQLite integrity checks. Its one sequence was **First Visit • FlowcyDraw v5** at 1920 × 1080 and 24 fps. Its latest recorded transaction and sequence update were both at 16:05 local time, before the 16:28 baseline. The empty write-ahead log is consistent with a database checkpoint. The cause is unconfirmed. The store was left in place.

## Remaining work

- **Native parity** still needs exact Rough.js and freehand geometry, multiline typography, cropping, advanced selection, command coverage, cache and large-document profiling, and broader visual fixtures. The current native windows use SwiftUI WindowGroup with coordinated file access. The planned DocumentGroup and UIDocument migration and system Quick Look checks remain open.
- **First milestone on hardware** needs a shared provisioned container and a signed Mac to TestFlight exchange. Verify folder permissions, iCloud collection syncing, conflict-version recovery, account transitions and a continuous stroke on both physical iPad trackpads. Pencil switching, real file providers, device icon inspection, the iPhone keyboard and physical App Clip invocation are unverified.
- **Rooms** need independent review, key verification and backup, live Turso concurrency and Redis outage tests, encrypted attachment transfer, personal room collection clients, participant management parity, cross-platform editing and rollback testing. Large scene batches still use encrypted JSON snapshots. The presigned storage endpoint is present, but full asset transport and recovery are incomplete.
- **Agent** currently creates flowcharts. Remaining work includes the full editing, export and sharing tool set, in-process MLX model installation and inference, Apple Intelligence hardware runs, Flowcy registration, token renewal and real billing checks. The Mac Local provider currently uses a loopback endpoint.
- **Release** needs final domains, signing identities, App Clip experience registration, Xcode Cloud, TestFlight, notarization, signed Sparkle distribution and updates, a live Kubernetes deployment and rollback. No production account, release or cluster was modified.
