import DrawingCore
@testable import DrawingEditor
import DrawingRenderer
import Foundation
import Testing

@testable import DrawingCollaboration

@MainActor @Test func lineEndpointsPreserveBendsAtZoomAndSupportUndo() throws {
  var line = Element(kind: "line", at: CGPoint(x: 30, y: 50))
  line.points = [.zero, CGPoint(x: 35, y: -10), CGPoint(x: -15, y: 100)]
  line.raw["angle"] = .number(.pi / 4)
  let editor = Editor(scene: Scene())
  editor.scene.elements = [line]
  editor.zoom = 2
  editor.offset = CGPoint(x: 75, y: 20)
  editor.selected = [line.id]
  func sample(_ p: CGPoint) -> Sample {
    Sample(CGPoint(x: p.x * 2 + 75, y: p.y * 2 + 20))
  }
  let original = line.points.map { $0.applying(line.transform) }
  let target = CGPoint(x: 101, y: 61)
  editor.begin(sample(original[0]))
  editor.drag(sample(target))
  editor.end()
  let changed = editor.scene.elements[0]
  #expect(changed.points.first == .zero)
  for (p, q) in zip(changed.points, [target, original[1], original[2]]) {
    let actual = p.applying(changed.transform)
    #expect(hypot(actual.x - q.x, actual.y - q.y) < 0.0001)
  }
  editor.begin(sample(changed.endpoints[1]))
  editor.drag(sample(.zero))
  editor.end(cancel: true)
  #expect(editor.scene.elements == [changed])
  editor.undo()
  #expect(editor.scene.elements[0].points == line.points)
  editor.redo()
  #expect(editor.scene.elements[0].points == changed.points)
}

@MainActor @Test func arrowEndpointRebindsWithoutMovingStart() throws {
  let editor = Editor(scene: Scene())
  editor.scene.appendFlow(["A", "B", "C"], at: .zero)
  let arrow = try #require(editor.scene.elements.first { $0.kind == "arrow" })
  let boxes = editor.scene.elements.filter { $0.kind == "rectangle" }
  editor.selected = [arrow.id]
  func dragEnd(to point: CGPoint) throws {
    let current = try #require(editor.scene.elements.first { $0.id == arrow.id })
    editor.begin(Sample(current.endpoints[1], source: .touch))
    editor.drag(Sample(point, source: .touch))
    editor.end()
    let changed = try #require(editor.scene.elements.first { $0.id == arrow.id })
    #expect(changed.endpoints == [arrow.origin, point])
    #expect(changed.raw["startBinding"] == arrow.raw["startBinding"])
  }
  try dragEnd(to: boxes[2].origin)
  let updated = editor.scene.elements.filter { $0.kind == "rectangle" }
  #expect(updated[1].raw["boundElements"]?.items.contains { $0.fields["id"]?.text == arrow.id } == false)
  #expect(updated[2].raw["boundElements"]?.items.contains { $0.fields["id"]?.text == arrow.id } == true)
  try dragEnd(to: CGPoint(x: 10, y: 260))
  #expect(editor.scene.elements.first { $0.id == arrow.id }?.raw["endBinding"] == .null)
}

@MainActor @Test func roomAvatarsUseProfileNamesOncePerApprovedAccount() {
  let room = RoomSession()
  room.members = [
    Member(device: "mac", role: "owner", user_id: "id-1", pub: "", name: "Mia"),
    Member(device: "web", role: "editor", user_id: "id-1", pub: "", name: "Mia"),
    Member(device: "pending", role: "pending", user_id: "id-2", pub: "", name: "Rae"),
    Member(device: "old", role: "viewer", user_id: "id-3", pub: "", name: "id-3"),
  ]
  #expect(room.participants.map(\.device) == ["mac", "old"])
  #expect(room.members[0].displayName == "Mia")
  #expect(room.members[3].displayName != "id-3")
}

@Test func pointerContrastsWithSolidShapeInBothThemes() {
  var scene = Scene()
  let base = "#265dc2"
  var box = Element(kind: "rectangle", at: .zero, size: CGSize(width: 100, height: 100), fill: base)
  box.raw["fillStyle"] = .string("solid")
  scene.elements = [box]
  let center = CGPoint(x: 50, y: 50)
  #expect(Ink.pointerColor(base, over: scene, at: center, zoom: 1, dark: false) == "#ffffff")
  #expect(Ink.pointerColor(base, over: scene, at: center, zoom: 1, dark: true) != base)
  #expect(Ink.pointerColor(base, over: scene, at: CGPoint(x: 200, y: 50), zoom: 2, dark: false) == base)
}

@MainActor @Test func gridSelectionTestsTheActualStrokeBeforeSnapping() {
  for kind in ["line", "arrow"] {
    let editor = Editor(scene: Scene())
    var element = Element(kind: kind, at: CGPoint(x: 10, y: 10))
    element.points = [.zero, CGPoint(x: 120, y: 0), CGPoint(x: 120, y: 100)]
    editor.scene.elements = [element]
    editor.grid = true
    editor.zoom = 2
    editor.offset = CGPoint(x: 13, y: 17)
    for point in [CGPoint(x: 60, y: 10), CGPoint(x: 130, y: 60)] {
      editor.selected = []
      editor.begin(Sample(CGPoint(x: point.x * 2 + 13, y: point.y * 2 + 17)))
      editor.end()
      #expect(editor.selected == [element.id])
      #expect(!editor.canUndo)
    }
    editor.begin(Sample(CGPoint(x: 133, y: 137)))
    editor.end()
    #expect(editor.selected.isEmpty)
  }
}

@MainActor @Test func outlineBindingPreservesPointerAcrossGridMoveAndUndo() throws {
  for pen in [Pen.line, .arrow] {
    let editor = Editor(scene: Scene())
    let a = Element(kind: "rectangle", at: .init(x: 7, y: 10), size: .init(width: 100, height: 80))
    let b = Element(kind: "ellipse", at: .init(x: 249, y: 10), size: .init(width: 100, height: 80))
    editor.scene.elements = [a, b]
    editor.grid = true
    editor.tool = pen
    editor.begin(Sample(.init(x: 111, y: 50)))
    editor.drag(Sample(.init(x: 245, y: 50)))
    let ends = [CGPoint(x: 111, y: 50), CGPoint(x: 245, y: 50)]
    #expect(editor.scene.elements.last?.endpoints == ends)
    #expect(editor.bindingHighlights == [0, 1])
    editor.end()
    #expect(editor.bindingHighlights.isEmpty)
    let connected = editor.scene
    let line = try #require(connected.elements.last)
    #expect(line.kind == pen.rawValue)
    #expect(line.raw["startBinding"]?.fields["elementId"]?.text == a.id)
    #expect(line.raw["endBinding"]?.fields["elementId"]?.text == b.id)
    for key in ["startBinding", "endBinding"] {
      let gap = try #require(line.raw[key]?.fields["gap"]?.num)
      #expect(abs(gap - 4) < 0.1)
    }
    editor.change { $0.move([b.id], by: .init(x: 30, y: 10)) }
    #expect(editor.scene.elements.last?.endpoints == [ends[0], CGPoint(x: 275, y: 60)])
    editor.undo()
    #expect(editor.scene == connected)
    editor.selected = [line.id]
    editor.begin(Sample(ends[1]))
    editor.drag(Sample(.init(x: 201, y: 193)))
    editor.end()
    #expect(editor.scene.elements.last?.endpoints.last == CGPoint(x: 200, y: 200))
    #expect(editor.scene.elements.last?.raw["endBinding"] == .null)
    #expect(editor.scene.elements[1].raw["boundElements"]?.items.isEmpty == true)
    editor.undo()
    #expect(editor.scene == connected)
  }
}

@MainActor @Test func bindingPreviewTracksStandaloneTextAndIgnoresBoundLabels() throws {
  let editor = Editor(scene: Scene())
  let box = Element(kind: "diamond", at: .zero, size: .init(width: 100, height: 80))
  var label = Element.label("Box", at: .init(x: 25, y: 26))
  label.raw["containerId"] = .string(box.id)
  var text = Element.label("Review", at: .init(x: 250, y: 26), width: 100)
  text.raw["angle"] = .number(.pi / 2)
  editor.scene.elements = [box, label, text]
  editor.tool = .arrow
  editor.begin(Sample(.init(x: 96, y: 40)))
  editor.drag(Sample(.init(x: 282, y: 40)))
  #expect(editor.bindingHighlights == [0, 2])
  editor.drag(Sample(.init(x: 180, y: 40)))
  #expect(editor.bindingHighlights == [0])
  editor.end()
  let original = editor.scene
  let end = try #require(original.elements.last?.endpoints.last)
  for cancel in [true, false] {
    editor.begin(Sample(end))
    editor.drag(Sample(.init(x: 282, y: 40)))
    #expect(editor.bindingHighlights == [2])
    editor.end(cancel: cancel)
    #expect(editor.bindingHighlights.isEmpty)
    if cancel { #expect(editor.scene == original) }
  }
  #expect(editor.scene.elements.last?.raw["endBinding"]?.fields["elementId"]?.text == text.id)
}

@MainActor @Test func onlyTheOutlineBindsAndResizeFollowsTheDropPoint() throws {
  let editor = Editor(scene: Scene())
  let box = Element(kind: "rectangle", at: .zero, size: .init(width: 200, height: 100))
  editor.scene.elements = [box]
  editor.tool = .arrow
  let free = CGPoint(x: 100, y: 50)
  let tip = CGPoint(x: 194, y: 25)
  editor.begin(Sample(free))
  editor.drag(Sample(tip))
  #expect(editor.bindingHighlights == [0])
  editor.end()
  let arrow = try #require(editor.scene.elements.last)
  #expect(arrow.endpoints == [free, tip])
  #expect(arrow.raw["startBinding"] == .null)
  #expect(arrow.raw["endBinding"]?.fields["elementId"]?.text == box.id)
  editor.selected = [box.id]
  editor.begin(Sample(.init(x: 200, y: 100)))
  editor.drag(Sample(.init(x: 300, y: 200)))
  editor.drag(Sample(.init(x: 400, y: 200)))
  editor.end()
  #expect(editor.scene.elements.last?.endpoints == [free, CGPoint(x: 388, y: 50)])
  editor.undo()
  #expect(editor.scene.elements.last?.endpoints == [free, tip])
}

@Test func bindingUsesTheRotatedContourAtAnyAspectRatio() {
  var scene = Scene()
  for kind in ["rectangle", "ellipse", "diamond"] {
    var node = Element(kind: kind, at: .zero, size: .init(width: 400, height: 80))
    node.raw["angle"] = .number(.pi / 3)
    scene.elements = [node]
    func target(_ x: CGFloat, _ y: CGFloat) -> Int? {
      scene.connectorTarget(near: CGPoint(x: x, y: y).applying(node.transform), tolerance: 6)
    }
    #expect(target(200, 40) == nil)
    #expect(target(200, -5) == 0)
    #expect(target(200, -8) == nil)
    if kind == "rectangle" { #expect(target(350, -5) == 0) }
    if kind != "rectangle" { #expect(target(0, 0) == nil) }
  }
}
