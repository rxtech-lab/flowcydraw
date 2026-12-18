# Editing a diagram label

17 December 2026 · [Excalidraw](https://excalidraw.com/) in a private Safari window and FlowcyDraw Debug on macOS. The native comparison uses an isolated copy of [Release roadmap](../shared/fixtures/drawings/Release%20roadmap.excalidraw). Select any screenshot to inspect the full window.

## 1. Give a shape a name

As a diagram author, I want to label a step where I drew it so I can move the step and its name together.

In Excalidraw, press **R**, drag a rectangle, then double-click its empty center. Type **Review** and press **Esc**. The name stays centered. The selected rectangle also advertises **Enter** to add text.

| Draw and select | Commit the first label |
| --- | --- |
| [![Excalidraw rectangle with selection handles and Enter hint](screenshots/text-editing/reference-shape.jpg)](screenshots/text-editing/reference-shape.jpg) | [![Review centered in the rectangle after Escape](screenshots/text-editing/reference-label.jpg)](screenshots/text-editing/reference-label.jpg) |

FlowcyDraw previously required the Text tool and a separate single-line alert. Placing text over a shape created independent text. The new editor binds the first label to its shape. The shape records the label ID and the text records the container ID. Moving the shape carries the label with it.

## 2. Rename an existing step

As a reviewer, I want to double-click **Review** and immediately type a replacement without deleting or repositioning anything.

| Excalidraw | FlowcyDraw before the fix |
| --- | --- |
| [![Review highlighted for replacement in Excalidraw](screenshots/text-editing/reference-edit.jpg)](screenshots/text-editing/reference-edit.jpg) | [![Selection handles around Review and a Properties palette in the old Mac build](screenshots/text-editing/native-before.jpg)](screenshots/text-editing/native-before.jpg) |
| The whole word is selected in a text area. | The second click leaves resize handles. Typing cannot replace the word. |

### FlowcyDraw after the fix

[![FlowcyDraw selecting Review in the diamond with Done and Cancel above the canvas](screenshots/text-editing/native-edit.jpg)](screenshots/text-editing/native-edit.jpg)

With Select active, double-click the text or its linked shape. The editor selects the full label. Start typing to replace it, or place the caret to edit just one word. **Cancel** discards the draft. **Done**, **Esc**, **⌘ Return**, or clicking blank canvas commits it. On Mac, **Return** on a single selected shape or text element opens the same editor.

The sample diamond and its text are separate elements. The editor recognizes text centered within one drawing unit of an unlabelled shape’s center. It leaves the two elements independent. For a linked label, it follows the stored relationship. Both paths update the existing text ID.

## 3. Add a second line and keep the diagram intact

As a reviewer, I want to put a status and a date on separate lines without moving the connectors.

In Excalidraw, double-click **Review**, type **Approved**, press **Return**, type **Today**, then click the canvas outside the rectangle. Both lines stay in the rectangle. The hint above the canvas also offers **Esc** and **⌘ Enter** to finish.

[![Excalidraw shows Approved and Today centered in the same rectangle](screenshots/text-editing/reference-multiline.jpg)](screenshots/text-editing/reference-multiline.jpg)

FlowcyDraw now accepts line breaks and adjusts the text height. A rename commits once. Undo restores the prior label, and Redo restores both lines. Clearing a linked label removes its text and leaves other connections in place.

## 4. Edit by touch

As a phone user, I want to double-tap text, replace the selection with the keyboard, then tap **Done**. A second double-tap should show the replacement.

The first simulator run exposed a separate problem. A finger tap triggered the secondary-click gesture and opened Properties over the keyboard. That gesture now accepts pointer input only.

| Standalone text | Linked label selected | Same rectangle after Done |
| --- | --- | --- |
| [![Review selected on a blank canvas](screenshots/text-editing/iphone-edit.png)](screenshots/text-editing/iphone-edit.png) | [![Review selected inside a rectangle on iPhone](screenshots/text-editing/iphone-bound.png)](screenshots/text-editing/iphone-bound.png) | [![One rectangle with Approved and Today on separate lines](screenshots/text-editing/iphone-saved.png)](screenshots/text-editing/iphone-saved.png) |

## 5. Draw and resize a text box

19 December 2026 · Compared the native editor with the project's installed Excalidraw 0.18.1 implementation. Verified on iPhone 17 Pro and iPad Pro 11-inch simulators running iOS 27.2.

With **Text** active, tap to start a line that grows as you type. Drag horizontally in either direction to set the width before typing. After **Done**, drag a round side handle to change the width or a square corner to scale the text. Enable **Auto width** in Properties to remove the width constraint.

| Drag to set the width | Narrow the box | Enlarge from a corner |
| --- | --- | --- |
| ![Two lines on iPhone](screenshots/text-editing/iphone-text-box.png) | ![Three lines at the same font size](screenshots/text-editing/iphone-text-wrapped.png) | ![Larger text with the same three lines](screenshots/text-editing/iphone-text-scaled.png) |

The editor preserves typed line breaks in `originalText` and saves the wrapped lines in `text`. Double-tap to edit the original. Compare a continuous string [while typing on iPhone](screenshots/text-editing/iphone-text-long-edit.png) and [after saving on iPad](screenshots/text-editing/ipad-text-long.png).

[TextBoxTests.swift](../ios/Tests/TextBoxTests.swift) covers wrapping, Unicode, both sides, all four corners, rotated anchors, connected arrows, serialization and undo. [ProjectsUITests.swift](../ios/UITests/ProjectsUITests.swift) exercises the touch gestures and reopens the result.

## 6. Rotate a text box

Select one standalone text box. Drag the round handle above its top edge to rotate around the center. Hold **Shift** while dragging to snap to 15° increments. The **Rotate** button in Properties also turns the text 15° at a time. Attached arrow endpoints follow the text, and Undo reverses the whole drag.

| iPhone simulator | iPad simulator | macOS editor view |
| --- | --- | --- |
| [![Rotated text on iPhone](screenshots/text-editing/iphone-text-rotated.png)](screenshots/text-editing/iphone-text-rotated.png) | [![Rotated text on iPad](screenshots/text-editing/ipad-text-rotated.png)](screenshots/text-editing/ipad-text-rotated.png) | [![Rotated text on Mac](screenshots/text-editing/mac-text-rotated.png)](screenshots/text-editing/mac-text-rotated.png) |

The mobile screenshots come from the text box gesture test. The Mac capture uses the native Board view in an isolated window with simulated mouse input.

## Evidence and limits

- **Desktop walkthrough.** Computer Use captured the live Excalidraw rectangle workflow and the Mac sample before and after the double-click change. The reference uses light appearance and the Mac uses dark appearance. Compare the interaction and selection state across these images.
- **Mac tests.** [WorkflowTests.swift](../ios/Tests/WorkflowTests.swift) checks the focused native text view, replacement, standalone text, binding, multiline sizing, clearing, undo, redo, saved JSON, protected elements and arrow labels.
- **iPhone simulator.** The first passing run exercised standalone text. The [retained UI test](../ios/UITests/ProjectsUITests.swift) draws a rectangle, double-taps to add a label, reopens it, replaces the selection with two lines and checks the saved value by reopening it again. It expects exactly two visible elements.
- **Scope.** The web client already embeds Excalidraw. The resize walkthrough covers standalone text. Full [action inventory](../shared/parity/actions.json) parity, automatic shape growth for bound labels, physical devices and live collaboration remain unverified.
