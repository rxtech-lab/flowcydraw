import DrawingAgent
import DrawingCollaboration
import DrawingCore
import DrawingEditor
import Foundation
import Testing

@testable import DrawingUI

@MainActor @Test func agentCreatesThenRenamesWithSeparateUndoSteps() throws {
  let model = Model()
  let editor = Editor(scene: Scene())
  model.editor = editor
  try model.agentEdit(for: editor)(.insert(["Start", "Finish"]), editor.revision)
  let inserted = editor.scene
  #expect(editor.selectedLabels == ["Start", "Finish"])
  #expect(editor.selected == Set(inserted.elements.map(\.id)))

  try model.agentEdit(for: editor)(.rename(["Begin", "End"]), editor.revision)
  let renamed = editor.scene
  #expect(editor.selectedLabels == ["Begin", "End"])
  #expect(editor.revision == 2)
  #expect(renamed.elements.map(\.id) == inserted.elements.map(\.id))
  #expect(renamed.elements.filter { $0.kind != "text" } == inserted.elements.filter { $0.kind != "text" })
  let texts = renamed.elements.filter { $0.kind == "text" }
  #expect(texts.map { $0.s("text") } == ["Begin", "End"])
  #expect(texts.map { $0.s("originalText") } == ["Begin", "End"])
  editor.undo()
  #expect(editor.scene == inserted)
  editor.undo()
  #expect(editor.scene.elements.isEmpty)
  editor.redo()
  editor.redo()
  #expect(editor.scene == renamed)
}

@MainActor @Test func agentLabelContextFollowsVisualOrderAndLimits() throws {
  var scene = Scene()
  scene.elements = [
    .label("Right", at: .init(x: 250, y: 0), width: 120),
    .label("Bottom", at: .init(x: 0, y: 100), width: 120),
    .label(String(repeating: "A", count: 41), at: .zero, width: 120),
  ]
  let editor = Editor(scene: scene)
  editor.selected = Set(scene.elements.map(\.id))
  #expect(editor.selectedLabels == [String(repeating: "A", count: 40), "Bottom", "Right"])
  try editor.renameSelectedLabels(["A", "B", "C"])
  #expect(editor.scene.elements.map { $0.s("text") } == ["C", "B", "A"])

  for i in 0..<10 {
    editor.insertLabel("Extra", at: .init(x: 500, y: CGFloat(i * 40)))
  }
  editor.selected = Set(editor.scene.elements.map(\.id))
  #expect(editor.selectedLabels.count == 12)
  let before = editor.scene
  #expect(throws: (any Error).self) { try editor.renameSelectedLabels(Array(repeating: "X", count: 12)) }
  #expect(editor.scene == before)
}

@MainActor @Test func agentRenamingFailsAtomicallyWhenLabelsAreUnavailable() {
  var scene = Scene()
  scene.appendFlow(["One", "Two"], at: .zero)
  let editor = Editor(scene: scene)
  editor.selected = Set(scene.elements.filter { $0.kind == "rectangle" }.map(\.id))
  #expect(editor.selectedLabels == ["One", "Two"])
  #expect(throws: (any Error).self) { try editor.renameSelectedLabels(["Wrong count"]) }
  #expect(throws: (any Error).self) { try editor.renameSelectedLabels(["First", " "]) }
  #expect(editor.scene == scene)
  for index in [0, 1] {
    editor.scene = scene
    editor.scene.elements[index].raw["locked"] = .flag(true)
    let before = editor.scene
    #expect(throws: (any Error).self) { try editor.renameSelectedLabels(["First", "Second"]) }
    #expect(editor.scene == before)
  }
  #expect(!editor.canUndo)
}

@MainActor @Test func agentEditsRejectStaleContextAndActiveInteraction() {
  var scene = Scene()
  scene.appendFlow(["One", "Two"], at: .zero)
  let model = Model()
  let editor = Editor(scene: scene)
  model.editor = editor
  editor.selected = [scene.elements[0].id]
  let apply = model.agentEdit(for: editor)
  let revision = editor.revision
  #expect(throws: DrawingError.invalid) { try apply(.insert([]), revision) }
  editor.selected = [scene.elements[3].id]
  #expect(throws: (any Error).self) { try apply(.rename(["Third"]), revision) }
  editor.selected = [scene.elements[0].id]
  editor.readOnly = true
  #expect(throws: (any Error).self) { try apply(.insert(["Blocked"]), revision) }
  editor.readOnly = false
  editor.tool = .hand
  editor.begin(.init(.zero))
  #expect(throws: (any Error).self) { try apply(.insert(["Blocked"]), revision) }
  editor.end()
  model.live = RoomSession(editor: editor)
  #expect(throws: (any Error).self) { try apply(.rename(["Blocked"]), revision) }
  model.live = nil
  model.editor = Editor(scene: scene)
  #expect(throws: (any Error).self) { try apply(.insert(["Blocked"]), revision) }
  #expect(editor.scene == scene)
  #expect(!editor.canUndo)
  model.editor = editor
  editor.insertLabel("User edit", at: .zero)
  let edited = editor.scene
  #expect(throws: (any Error).self) { try apply(.rename(["Blocked"]), revision) }
  #expect(editor.scene == edited)
}

@MainActor @Test func agentAddsTextCircleLineStylesSelectionAndInsertsImage() throws {
  let model = Model()
  let editor = Editor(scene: Scene())
  model.editor = editor

  // Plain text with color, size, font
  try model.agentEdit(for: editor)(
    .add(NewElement(kind: .text, text: "Project plan", strokeColor: "#1971c2", fontSize: 32, fontFamily: 2)),
    editor.revision)
  let plainText = try #require(editor.scene.visible.first { $0.kind == "text" })
  #expect(plainText.s("text") == "Project plan")
  #expect(plainText.s("containerId").isEmpty)
  #expect(plainText.s("strokeColor") == "#1971c2")
  #expect(plainText.n("fontSize") == 32)
  #expect(plainText.n("fontFamily") == 2)
  #expect(editor.selected == [plainText.id])

  // Change free text color, font, size via update_selection
  try model.agentEdit(for: editor)(
    .change(ElementChanges(strokeColor: "#e03131", fontSize: 40, fontFamily: 3)),
    editor.revision)
  let restyledText = try #require(editor.scene.visible.first { $0.id == plainText.id })
  #expect(restyledText.s("strokeColor") == "#e03131")
  #expect(restyledText.n("fontSize") == 40)
  #expect(restyledText.n("fontFamily") == 3)

  // Draw a circle with equal width & height and label
  try model.agentEdit(for: editor)(
    .add(NewElement(
      kind: .circle, text: "Start", strokeColor: "#1971c2", backgroundColor: "#a5d8ff",
      strokeWidth: 3, strokeStyle: "dashed", width: 160)),
    editor.revision)
  let circle = try #require(editor.scene.visible.first { $0.kind == "ellipse" })
  #expect(circle.n("width") == 160)
  #expect(circle.n("height") == 160)
  #expect(circle.s("strokeColor") == "#1971c2")
  #expect(circle.s("backgroundColor") == "#a5d8ff")
  #expect(circle.n("strokeWidth") == 3)
  #expect(circle.s("strokeStyle") == "dashed")
  let circleLabel = try #require(editor.scene.visible.first { $0.s("containerId") == circle.id })
  #expect(circleLabel.s("text") == "Start")

  // Change circle color, line, font, size
  try model.agentEdit(for: editor)(
    .change(ElementChanges(
      strokeColor: "#2f9e44", backgroundColor: "#b2f2bb", textColor: "#0b7285",
      strokeWidth: 4, strokeStyle: "dotted", fontSize: 24, fontFamily: 2, width: 240, height: 240)),
    editor.revision)
  let updatedCircle = try #require(editor.scene.visible.first { $0.id == circle.id })
  let updatedLabel = try #require(editor.scene.visible.first { $0.id == circleLabel.id })
  #expect(updatedCircle.s("strokeColor") == "#2f9e44")
  #expect(updatedCircle.s("backgroundColor") == "#b2f2bb")
  #expect(updatedCircle.n("strokeWidth") == 4)
  #expect(updatedCircle.s("strokeStyle") == "dotted")
  #expect(updatedCircle.n("width") == 240)
  #expect(updatedCircle.n("height") == 240)
  #expect(updatedLabel.s("strokeColor") == "#0b7285")
  #expect(updatedLabel.n("fontSize") == 24)
  #expect(updatedLabel.n("fontFamily") == 2)

  // Draw a line and restyle its stroke & scale
  try model.agentEdit(for: editor)(
    .add(NewElement(kind: .line, strokeColor: "#343a40", strokeWidth: 2, strokeStyle: "solid", width: 200, height: 0)),
    editor.revision)
  let line = try #require(editor.scene.visible.first { $0.kind == "line" })
  #expect(line.n("strokeWidth") == 2)
  try model.agentEdit(for: editor)(
    .change(ElementChanges(strokeWidth: 6, strokeStyle: "dashed", scale: 1.5)),
    editor.revision)
  let updatedLine = try #require(editor.scene.visible.first { $0.id == line.id })
  #expect(updatedLine.n("strokeWidth") == 6)
  #expect(updatedLine.s("strokeStyle") == "dashed")
  #expect(updatedLine.bounds.width > 290)

  // Insert an attached PNG image
  let png = try #require(Data(base64Encoded:
    "iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAADklEQVR4nGP4z8DAwMDAxAAABQ0BAVv5/t0AAAAASUVORK5CYII="))
  try model.agentEdit(for: editor)(.image(png, mimeType: "image/png", width: 200), editor.revision)
  let image = try #require(editor.scene.visible.first { $0.kind == "image" })
  #expect(image.n("width") == 200)
  #expect(image.n("height") == 200)
  #expect(editor.scene.imageURL(image)?.hasPrefix("data:image/png;base64,") == true)
  #expect(editor.selected == [image.id])
}

@MainActor @Test func connectAllIgnoresArrowSelectionAndBindsEachEndpointOnce() throws {
  let model = Model()
  let editor = Editor(scene: Scene())
  model.editor = editor
  editor.insertFlow(["Start", "Review"])
  let existing = try #require(editor.scene.visible.first { $0.kind == "arrow" })
  let boxes = editor.scene.visible.filter { $0.kind == "rectangle" }
  let end = Element(kind: "diamond", at: CGPoint(x: 650, y: 100), size: CGSize(width: 100, height: 100))
  var locked = Element(kind: "ellipse", at: CGPoint(x: 525, y: 0), size: CGSize(width: 80, height: 80))
  locked.raw["locked"] = .flag(true)
  editor.scene.elements += [locked, end]
  editor.selected = [existing.id]
  let before = editor.scene
  #expect(throws: (any Error).self) { try editor.connectNodes(.selection) }
  try model.agentEdit(for: editor)(.connect(.all), editor.revision)
  let after = editor.scene
  let arrows = after.visible.filter { $0.kind == "arrow" }
  #expect(arrows.count == 2)
  let arrow = try #require(arrows.last)
  #expect(arrow.raw["startBinding"]?.fields["elementId"]?.text == boxes[1].id)
  #expect(arrow.raw["endBinding"]?.fields["elementId"]?.text == end.id)
  for id in [boxes[1].id, end.id] {
    let node = try #require(after.visible.first { $0.id == id })
    #expect(node.raw["boundElements"]?.items.filter { $0.fields["id"]?.text == arrow.id }.count == 1)
  }
  editor.selected = []
  #expect(try editor.connectNodes(.all) == 0)
  #expect(editor.scene == after)
  editor.undo()
  #expect(editor.scene == before)
  editor.redo()
  #expect(editor.scene == after)
}

@MainActor @Test func agentGraphEditsAndNamedLinksAreAtomic() throws {
  let editor = Editor(scene: Scene())
  editor.insertFlow(["Begin", "End"])
  editor.selected = []
  let edit = NodeEdit(index: 2, label: "Review", backgroundColor: "#abcdef", textColor: "#123456")
  try editor.updateGraph(.lastDiagram, edits: [edit])
  let before = editor.scene
  let label = try #require(before.visible.first { $0.s("text") == "Review" })
  #expect(label.s("strokeColor") == "#123456")
  #expect(before.visible.first { $0.id == label.s("containerId") }?.s("backgroundColor") == "#abcdef")
  let reverse = NodeLink(from: " REVIEW ", to: "begin")
  #expect(throws: (any Error).self) {
    try editor.connectNodes(.labels([reverse, NodeLink(from: "Missing", to: "Review")]))
  }
  #expect(throws: (any Error).self) {
    try editor.updateGraph(.lastDiagram, edits: [NodeEdit(index: 1, label: "New"), NodeEdit(index: 3, label: "Bad")])
  }
  #expect(editor.scene == before)
  #expect(try editor.connectNodes(.labels([reverse, reverse])) == 1)
  editor.undo()
  #expect(editor.scene == before)
}

@MainActor @Test func connectsWorldToEveryHelloRegardlessOfSelection() throws {
  let editor = Editor(scene: Scene())
  let world = try editor.insertElement(NewElement(kind: .rectangle, text: "World"))
  let first = try editor.insertElement(NewElement(kind: .ellipse, text: "Hello"))
  let second = try editor.insertElement(NewElement(kind: .diamond, text: "hello"))
  #expect(editor.selected == Set(second))
  let target = ConnectionTarget.labels([NodeLink(from: "world", to: "hello", allTo: true)])
  #expect(try editor.connectNodes(target) == 2)
  let arrows = editor.scene.visible.filter { $0.kind == "arrow" }
  #expect(arrows.allSatisfy { $0.raw["startBinding"]?.fields["elementId"]?.text == world.first })
  #expect(Set(arrows.compactMap { $0.raw["endBinding"]?.fields["elementId"]?.text }) == [first[0], second[0]])
  #expect(try editor.connectNodes(target) == 0)
  editor.undo()
  #expect(!editor.scene.visible.contains { $0.kind == "arrow" })
}
