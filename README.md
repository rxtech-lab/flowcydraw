# FlowcyDraw

Open [ios/FlowcyDraw.xcodeproj](ios/FlowcyDraw.xcodeproj) to run the native prototype. The Mac, iPhone and iPad apps use SwiftUI and a shared Swift package. The web editor uses Excalidraw with Next.js. Next.js runs the Go API for account sessions, collaboration and the Flowcy proxy.

[Verification and screenshots](verification/README.md) · [Compatibility inventory](shared/parity/README.md) · [Room protocol](shared/protocol/README.md) · [Live welcome composition](web/public/Welcome/src/index.tsx)

## Run with Xcode

Use a toolchain that supports Swift tools 6.3 and the macOS 26 and iOS 26 SDKs or newer. Xcode resolves the pinned dependencies when the project opens. The generated project and four application schemes are included.

| Scheme | Destination | What to run |
|---|---|---|
| FlowcyDrawMac | My Mac | Run the sandboxed desktop app or archive it for the Mac App Store. Test for the shared engine and storage tests. |
| FlowcyDrawDirect | My Mac | Run the Developer ID edition with local CLI agents and Sparkle. It runs outside App Sandbox. |
| FlowcyDrawMobile | iPhone or iPad device or simulator | Run for the full mobile app. Test for drawing, restart and Agent layout. |
| FlowcyDrawAppClip | iPhone or iPad | Build the invitation client separately. A real invitation requires signing, the associated domain and a registered Flowcy client. |

Both Mac editions and FlowcyDrawMobile embed Quick Look (`app.flowcy.draw.thumbnails`). The mobile target also embeds the App Clip. Xcode uses automatic signing with RxLab Limited (`T7GYB573Y6`). The full apps enable iCloud in Debug and Release. The editor API uses `http://localhost:3000` in Debug and `https://draw.flowcy.app` in Release. Both builds use `https://auth.rxlab.app` for sign-in, registration and token refresh. Device installs and iCloud builds require your team, profiles and matching service registrations. The bundle identifiers start with `app.flowcy.draw` and the provisional container is `iCloud.app.flowcy.draw`.

After skipping or completing the welcome, select **Add Folder** and choose [the three sample drawings](shared/fixtures/drawings). Opening a file in place can save subsequent edits to the source. Use **Import as Copy** to leave it independent. The Projects index, recent visits, labels and activity stay outside the drawing JSON. For a temporary sample library you can set the Debug launch argument `-Review`. Add `-Canvas` and optionally `-Agent` or `-Share` to go directly to the corresponding view. Use `-Review -SignIn` or `-Review -JoinRoom` to inspect either sheet. Review mode uses an isolated library and keeps auth tokens in memory.

Make permanent target changes in [ios/project.yml](ios/project.yml), then run `make generate` with XcodeGen. The Swift package manifest in [ios/Package.swift](ios/Package.swift) defines the nine shared modules. The full apps bundle `web/public/Welcome/src/index.tsx` and render it offline with MotionSwiftUI. The Mac and simulator builds require Apple silicon. English and Simplified Chinese follow the system or browser language.

## iCloud collections

Sign in to iCloud and enable iCloud Drive. Turn on **Sync with iCloud** when creating a collection, or right-click or long-press a local collection and choose **Move to iCloud**. You can also use **More** inside the collection. Local drawings move with the collection, including drawings that also appear in other collections. External files are copied and their originals stay in place. Trashed drawings stay in Trash and leave the collection. New drawings started in the synced collection use iCloud Drive. Use **Refresh** to retry pending changes.

## Mac tabs

Press **⌘T** to open Projects in a new tab. Choose **Open in New Tab** from a drawing’s **…** menu to keep Projects visible in the [same tab bar](verification/screenshots/mac-grouped-tabs.png). Clicking the drawing itself opens it in the current tab. Press **⌘W** to close the active tab.

## Drawing styles

In a drawing on Mac, iPhone or iPad, select the drawing name in the toolbar to open the File menu, then choose **Drawing Styles**. You can also use **Settings → Drawing Styles** on Mac or **More → Drawing Styles** in Projects. In the web editor, use the palette button. Choose a card to set the default for new shapes, text and agent flowcharts. Classic restores the original defaults. Presets are local to the app or browser. Existing drawings store the resulting Excalidraw properties, so recipients can view them without installing a preset. To restyle a selection in the native editor, use **Properties → Style**.

Choose **New Style** to customize stroke, fill, roughness, corners, font, size and text color. The preview uses a three-step flowchart. You can also ask Agent to “Save a style preset called Ocean with teal outlines, pale blue fills and navy Helvetica text.” Agent saves the preset without switching your default. Select it in Drawing Styles when ready.

Use the preset’s **Export** action to share a single `.flowcystyle` file. Double-click the file on a Mac with FlowcyDraw installed, open it in Files on iPhone or iPad, or use **Import** in Drawing Styles. Review the generated preview, choose whether to make it the default and select **Install Style**. Name conflicts create numbered copies. Try [Mulberry](shared/fixtures/styles/Mulberry.flowcystyle).

Use **Node shape** to change rectangle nodes into hexagons, chevrons or tickets. On Mac, iPhone and iPad choose **Edit outline** to drag, add or remove points. Ask the agent to design a polygon and choose an installed font, for example “Create a Honeycomb style with hexagonal nodes and Georgia text.” Try [Honeycomb](shared/fixtures/styles/Honeycomb.flowcystyle). The optional `outline` stores 3–24 vertices as alternating x and y percentages from 0 to 100. The optional `fontName` references a locally installed font. Choose a fallback for devices missing that font. Third-party editors may show native custom nodes as rectangles and use the fallback typeface.

The version 1 file is a UTF-8 JSON object limited to 16 KiB. A name has 1–48 Unicode scalars. Colors use `#RRGGBB` with `transparent` also allowed for the background. Stroke width is 1–6, roughness 0–2 and text size 12–36. Font identifiers are 1 for Virgil, 2 for Helvetica, 3 for monospace and 5 for Excalifont. The app generates the preview locally. No drawing data, embedded images or fonts are exchanged.

## Run the web app and API

Move any existing `web/.env` to the repository root before setup. Use Node 22.19 or newer and Go 1.26.3. From the repository root run

```sh
test -f .env || cp .env.example .env
cd web
npm ci
npm run dev
```

Visit [localhost:3000](http://localhost:3000). The web editor and Apple Debug builds use this origin for rooms, model discovery and chat. Apple builds always fetch usage directly from `https://www.flowcy.dev/api/v1/agent/usage`, even when the local server is offline. Next.js 16.5.3 uses Turbopack and the experimental [Go route convention](https://nextjs.org/docs/app/api-reference/file-conventions/route-go). The entry point is `web/app/api/[...path]/route.go`. The dev and build scripts download Go dependencies before compilation. For production builds run `npm run build` then `npm start` on the same OS and architecture.

The first API request applies embedded SQL migrations. With the example settings, SQLite uses `web/flowcydraw.db` or an existing `web/api/flowcydraw.db`. Set `LOCAL_DATABASE_PATH` to override the fallback. From the repository root, `make migrate` runs migrations directly and `make dev` starts the combined app with Redis and a named SQLite volume using Docker Compose.

Personal projects and labels use IndexedDB. Open the downloaded file in Excalidraw to continue editing. For an excalidraw.com drawing stored only in that site's browser data, use **Save to disk** first.

## Account and shared rooms

Select **Sign In** at the bottom of the sidebar. On iPhone, open **Collections** to find the same account control above the tab bar. **Join Room** accepts an invitation link and continues into the room after sign-in. Each new device needs the room owner’s approval.

The Apple apps use RxAuthSwift’s native sign-in view. The web app uses OAuth with PKCE. They share the public client `client_1253bc874fa448c29090dfee3c5b6a9e` and require no OAuth client secret. Register `flowcydraw://signed-in`, `http://localhost:3000/api/callback` and `https://draw.flowcy.app/api/callback` for that client. For native passkeys, the [RxLab association file](https://rxlab.app/.well-known/apple-app-site-association) must list `T7GYB573Y6.app.flowcy.draw` (Mac and iOS) and `T7GYB573Y6.app.flowcy.draw.Clip` (App Clip) under `webcredentials.apps`.

Set a random `SESSION_SECRET` of at least 32 bytes in the ignored repository-root `.env` for local web sessions and in deployment secrets on servers. Set `FLOWCY_BASE_URL` for Flowcy models. The API verifies native bearer tokens with the RxAuth public keys and checks the issuer, expiration, public client and OpenID scope. The web callback stores a separate encrypted session cookie.

Open **Agent** and click the model beside Send to choose Foundation Models (on device) or Flowcy (account and usage in the inspector header). The app sends the prompt to the selected provider and inserts editable steps if the drawing has not changed.

For **Local**, run **FlowcyDrawDirect**. Open **Settings** or the inspector gear and choose **Catalog** to install Codex, Claude Code or an ACP client. **Installed** provides account management and update checks. Choose the agent and model in the composer. Reasoning and Fast mode appear when supported. Local clients run as your macOS user and can contact their own providers. Only install trusted clients. The app uses a separate cache directory for CLI requests. Clients that support MCP receive only the drawing tools for the current turn.

The [drawing tool definitions](web/lib/agent/drawing-tools.json) supply both the web editor and the Swift package. Ask **Connect all** to chain unlocked shapes and free text from left to right, then top to bottom for ties. **Connect the selection** limits this to selected nodes. **Connect world to every hello** attaches a separate arrow to each matching destination. Repeating a connection skips existing arrows.

## Build and verify

| Command | Result |
|---|---|
| `make setup` | Install dependencies, initialize the environment file if absent and regenerate the Xcode project |
| `make mac` | Build an ad hoc signed sandboxed Debug app without cloud sync. Verify its signature, sandbox permissions, category, Quick Look and offline welcome resources. |
| `make ios`, `make ios-device` | Build the unsigned Debug iOS Simulator or Release iOS device app and verify the bundled MotionSwift runtime, compiler and welcome artwork |
| `make clip` | Build the unsigned Release App Clip and check its size |
| `make test` | Swift, TypeScript, browser library and Go race tests |
| `make test-projects`, `make test-project-sync`, `make test-collaboration` | Focused suites for the library, metadata and rooms |
| `make test-visual` | Compare Swift with Excalidraw in Chromium at three scales in both themes. [Review the images and limits](shared/parity/README.md#visual-regression) |
| `make parity` | Run visual comparisons, then save edited Swift scenes and load them with the pinned React editor in Chromium |
| `make test-browser` | Playwright against a production Next.js build on port 3147 with encrypted test sessions and an isolated SQLite database |
| `make onboarding` | Validate the live welcome composition with the MotionSwift CLI |
| `make docker` | Build the Next.js image with the compiled Go API |
| `make release-mac` | Archive, sign, notarize and validate a DMG using supplied credentials |

Install Chromium first with `cd web && npx playwright install chromium`. Browser tests refresh images in `verification/screenshots`. Set `BUILD_ROOT` to an absolute path for temporary Xcode and browser outputs. Set `MOTIONSWIFT` to your CLI executable for the composition check. The browser uses the MotionSwift worker installed by `npm ci`. The original 30-second composition remains available as `Welcome`. The app plays its four scenes separately, with **Next** on slides 1–3 and **Start Drawing** on slide 4.

## Deployment prerequisites

The [Kubernetes manifest](deploy/kubernetes/flowcydraw.yaml) expects a published web image, nginx ingress, Turso, Redis and a locally provisioned Secret named `flowcydraw-config`. Follow the [one-time cluster setup](deploy/README.md#one-time-local-setup) to enable automatic Let's Encrypt certificates with cert-manager.

Serve [the invitation association file](web/public/.well-known/apple-app-site-association) at `https://draw.flowcy.app/.well-known/apple-app-site-association`. Apply and verify the migration job before rolling out services. Production refuses the development SQLite fallback. Use the external host for the public URL. Route all traffic to the web service on port 3000 and disable buffering for the event stream at `/api/events`. The migration job runs `/draw/migrate` from the same image. Keep the session secret, database token and object store credentials server-side.

Configure Developer ID, provisioning and a notary profile before using the Mac release workflow. Sparkle activates only in FlowcyDrawDirect Release with a valid public key and HTTPS feed. Publish a signed appcast as part of release qualification. The Xcode Cloud scripts require a configured workflow, App Store Connect records, iCloud entitlements and the private CloudKit record type `DrawingChange` with a bytes field `payload`.

The repository contains a development prototype. Read the [outstanding checks](verification/README.md#remaining-work) before using real collaboration data or distributing a build. Third-party notices are in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
