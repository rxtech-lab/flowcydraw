# Excalidraw compatibility

The reference is [Excalidraw v0.18.1](https://github.com/excalidraw/excalidraw/tree/a2ec2889babf7d2295469c6d90ebe77fae57df84) with the official React package 0.18.1. The web lockfile pins React 19.3.1, Rough.js 4.6.4 and perfect-freehand 1.2.0. The browser installs local fonts from that package. Native rendering includes Virgil and Excalifont and uses platform fallbacks.

[actions.json](actions.json) lists the 98 upstream action names. Each record points to the action directory and a drawing in [fixtures](../fixtures/drawings). The Apple column covers the full apps, with a smaller edit surface for the App Clip. The statuses are unimplemented, partial, verified and documented platform adaptation. Partial includes actions available from the React editor that still need an individual behavior check. A successful build does not establish parity.

| Dimension | Status | Evidence and outstanding comparison |
|---|---|---|
| Documents | partial | Swift round trips the fixtures and draws a 31-sample pointer stroke. Chromium imports all three, edits Release roadmap, persists the new rectangle and exports the original stroke ID, points, seed and unknown top-level property. Run additional legacy, frame, binding and attachment fixtures. |
| Visual | partial | Compare 24 rendered images against Excalidraw at 50%, 100% and 200%. Exact path geometry, pressure outlines, embedded images and multiline text still need visual coverage. |
| Interaction | partial | UI tests cover drawing and reopening on iOS and Agent placement. Simulated pointer samples exercise continuous stroke undo and redo. Physical trackpads, Pencil switching and command coverage remain open. |
| Performance | partial | The local suite scans 1,000 small scenes and reopens the index. Scrolling, memory, high-density documents and latency under load remain unmeasured. |
| Browser persistence | documented platform adaptation | IndexedDB plus explicitly selected files. The browser cannot discover the private iCloud library on its own. |

## Visual regression

On macOS, run `(cd web && npm ci && npx playwright install chromium)` once, then `make test-visual` from the repository root. The same comparison runs in `make parity` and the Apple CI job. Plain `swift test` skips the browser-dependent test.

[The browser script](../../web/tests/visual.mjs) uses the pinned package’s `exportToCanvas` and local fonts to render the three sample drawings and [a bound arrow label](Arrow%20label.excalidraw) in light and dark mode. [The Swift test](../../ios/Tests/VisualTests.swift) loads the original files and calls `Ink.draw` with the same origin, scale and canvas size. This checks the shared drawing renderer independently of app controls and thumbnail fitting.

Inspect the matching `-excalidraw.png`, `-swift.png` and `-diff.png` files under `.build/visual/` or in the CI failure artifact `visual-comparison`. The diff amplifies absolute channel differences fourfold. Black indicates a match.

Each case has two limits in the browser script. The first bounds mean absolute RGB error per pixel. The second compares mean colors in 8-point squares so missing strokes or fills remain detectable despite differences in hatch spacing. Both measurements allow two levels of rounding per channel on a 0–255 scale. Each label also needs at least 65% of the reference contrast, measured by the standard deviation of summed RGB values inside its box.

The initial limits allow the observed differences in rough outlines, arrowheads, hatching and text baselines. Review all three images before changing a limit or upgrading the reference package. When adding a fixture, use stable seeds, add limits for both themes at all three scales and confirm that a deliberate change fails. The tests never update limits automatically.
