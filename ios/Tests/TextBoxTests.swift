import DrawingCore
@testable import DrawingEditor
import Foundation
import Testing

@MainActor @Test func textRotationUsesTheGrabPointAndPreservesLayout() throws {
  var label = Element.label("Hello\nworld", at: CGPoint(x: 40, y: 70), width: 160)
  label.raw["height"] = .number(50)
  label.raw["angle"] = .number(.pi / 6)
  let editor = Editor(scene: Scene())
  editor.scene.elements = [label]
  editor.selected = [label.id]
  editor.zoom = 2
  editor.offset = CGPoint(x: 53, y: -37)
  editor.grid = true
  let original = editor.scene
  let center = CGPoint(x: 120 * 2 + 53, y: 95 * 2 - 37)
  // The grip sits 24 screen points beyond the six-point selection padding.
  let grab = Sample(CGPoint(x: center.x + 46, y: center.y - 69), source: .touch)
  let end = Sample(CGPoint(x: center.x + 69, y: center.y + 46), source: .touch)
  for cancel in [true, false] {
    editor.begin(grab)
    editor.drag(Sample(center))
    #expect(editor.scene == original)
    editor.drag(end)
    #expect(editor.committedScene == original)
    editor.end(cancel: cancel)
    if cancel { #expect(editor.scene == original && !editor.canUndo) }
  }
  let rotated = try #require(editor.scene.visible.first)
  #expect(abs(rotated.n("angle") - 2 * .pi / 3) < 0.00001)
  #expect(rotated.origin == label.origin && rotated.localBounds == label.localBounds)
  #expect(rotated.s("text") == label.s("text") && rotated.n("fontSize") == 20)
  #expect(editor.hit(rotated.bounds.origin) == nil)
  #expect(editor.hit(CGPoint(x: 120, y: 95))?.id == label.id)
  let saved = try Scene(data: editor.scene.data())
  #expect(saved.elements == [rotated])
  editor.undo()
  #expect(editor.scene == original)
  editor.redo()
  #expect(editor.scene.elements == [rotated])
}

@MainActor @Test func textRotationSnapsAndCarriesBoundEndpoint() throws {
  let label = Element.label("Test", at: .zero, width: 100)
  let editor = Editor(scene: Scene())
  editor.scene.elements = [label]
  let free = CGPoint(x: 200, y: 14)
  editor.tool = .arrow
  editor.begin(Sample(free))
  editor.drag(Sample(CGPoint(x: 100, y: 14)))
  editor.end()
  editor.selected = [label.id]
  let original = editor.scene
  editor.begin(Sample(CGPoint(x: 50, y: -30), modifiers: 1))
  editor.drag(Sample(CGPoint(x: 61, y: -30), modifiers: 1))
  editor.end()
  let rotated = editor.scene.elements[0]
  #expect(abs(rotated.n("angle") - .pi / 12) < 0.00001)
  let arrow = try #require(editor.scene.visible.last)
  let tip = try #require(arrow.endpoints.last)
  let expected = CGPoint(x: 100, y: 14).applying(rotated.transform)
  #expect(hypot(tip.x - expected.x, tip.y - expected.y) < 0.00001)
  #expect(arrow.endpoints.first == free)
  editor.undo()
  #expect(editor.scene == original)
  editor.selected = [label.id]
  editor.rotateSelection()
  #expect(editor.scene.elements.last?.endpoints == arrow.endpoints)
}

@MainActor @Test func textBoxDrawEditAndUndo() throws {
  let editor = Editor(scene: Scene())
  editor.zoom = 2
  editor.offset = CGPoint(x: 10, y: 50)
  editor.tool = .text
  let start = Sample(CGPoint(x: 310, y: 150), source: .touch)
  let end = Sample(CGPoint(x: 110, y: 230), source: .touch)
  editor.begin(start)
  editor.drag(end)
  #expect(!editor.editingText)
  #expect(editor.marquee == CGRect(x: 50, y: 50, width: 100, height: 25))
  editor.end(cancel: true)
  #expect(!editor.editingText && !editor.canUndo && editor.marquee == nil)
  editor.begin(start)
  editor.drag(end)
  editor.end()
  #expect(editor.editingText && editor.scene.visible.isEmpty)
  let source = "A long line with some words\n\nHelloWorldWithoutAnySpaces\n你好世界👩🏽‍🎨你好世界\n"
  editor.text = source
  editor.finishText()
  let label = try #require(editor.scene.visible.first)
  #expect(label.origin == CGPoint(x: 50, y: 50))
  #expect(label.n("width") == 100)
  #expect(label.raw["autoResize"] == .flag(false))
  #expect(label.s("originalText") == source)
  #expect(label.s("text").contains("\n\n"))
  #expect(label.s("text").hasSuffix("\n"))
  #expect(label.s("text").contains("👩🏽‍🎨"))
  #expect(!label.s("text").contains("HelloWorldWithoutAnySpaces"))
  let lines = label.s("text").components(separatedBy: "\n")
  #expect(label.n("height") == 25 * Double(lines.count))
  #expect(editor.selected == [label.id])
  let saved = try Scene(data: editor.scene.data())
  #expect(saved.elements == [label])
  editor.begin(Sample(CGPoint(x: 180, y: 170)), clickCount: 2)
  #expect(editor.text == source)
  editor.text = "Short"
  editor.finishText()
  #expect(editor.scene.elements[0].n("height") == 25)
  #expect(editor.scene.elements[0].n("width") == 100)
  editor.undo()
  #expect(editor.scene.elements == [label])
  editor.undo()
  #expect(editor.scene.visible.isEmpty)
  editor.redo()
  #expect(editor.scene.elements == [label])
}

@MainActor @Test func textSideHandlesReflowFromSource() throws {
  let editor = Editor(scene: Scene())
  editor.tool = .text
  editor.begin(Sample(.zero, source: .touch))
  editor.drag(Sample(CGPoint(x: 3, y: 2), source: .touch))
  editor.end()
  let source = "Hello world from the drawing board"
  editor.text = source
  editor.finishText()
  let original = try #require(editor.scene.visible.first)
  #expect(original.raw["autoResize"] == .flag(true))
  #expect(original.s("text") == source)
  let right = original.bounds.maxX
  let grip = Sample(CGPoint(x: right, y: original.bounds.midY), source: .touch)
  editor.begin(grip)
  editor.drag(Sample(CGPoint(x: 110, y: 50)))
  editor.end()
  let narrow = editor.scene.elements[0]
  #expect(narrow.n("width") == 110 && narrow.origin == .zero)
  #expect(narrow.n("fontSize") == 20 && narrow.n("height") > 25)
  #expect(narrow.raw["autoResize"] == .flag(false))
  #expect(narrow.s("text").contains("\n"))
  #expect(narrow.s("originalText") == source)
  editor.begin(Sample(CGPoint(x: 0, y: narrow.bounds.midY)))
  editor.drag(Sample(CGPoint(x: -500, y: 0)))
  editor.end()
  let wide = editor.scene.elements[0]
  #expect(wide.bounds.maxX == narrow.bounds.maxX && wide.n("width") == 610)
  #expect(wide.s("text") == source && wide.n("height") == 25)
  editor.setAutoWidth(true)
  #expect(editor.scene.elements[0].raw["autoResize"] == .flag(true))
  #expect(editor.scene.elements[0].n("width") == original.n("width"))
}

@MainActor @Test func textScaleAllCornersAndRotatedAnchors() {
  for angle in [0.0, Double.pi / 3] {
    for x in [0.0, 100.0] {
      for y in [0.0, 50.0] {
        var label = Element.label("Test\nText", at: .zero, width: 100)
        label.raw["height"] = .number(50)
        label.raw["angle"] = .number(angle)
        let editor = Editor(scene: Scene())
        editor.scene.elements = [label]
        editor.selected = [label.id]
        let anchor = CGPoint(x: 100 - x, y: 50 - y).applying(label.transform)
        let grip = CGPoint(x: x, y: y).applying(label.transform)
        editor.begin(Sample(grip, source: .touch))
        editor.drag(Sample(CGPoint(x: 2 * grip.x - anchor.x, y: 2 * grip.y - anchor.y)))
        editor.end()
        let result = editor.scene.elements[0]
        let fixed = CGPoint(x: 200 - 2 * x, y: 100 - 2 * y).applying(result.transform)
        #expect(hypot(fixed.x - anchor.x, fixed.y - anchor.y) < 0.001)
        #expect(abs(result.n("fontSize") - 40) < 0.001)
        #expect(abs(result.n("width") - 200) < 0.001)
        #expect(abs(result.n("height") - 100) < 0.001)
        #expect(result.s("text") == label.s("text"))
      }
    }
  }
}

@MainActor @Test func textReflowMovesBoundArrowAndCancelsCleanly() throws {
  let editor = Editor(scene: Scene())
  editor.insertLabel("A row of words to wrap", at: CGPoint(x: 20, y: 40))
  let label = try #require(editor.scene.visible.first)
  let tip = CGPoint(x: label.bounds.maxX, y: label.bounds.midY)
  let free = CGPoint(x: tip.x + 160, y: tip.y)
  editor.tool = .arrow
  editor.begin(Sample(free))
  editor.drag(Sample(tip))
  editor.end()
  let original = editor.scene
  editor.selected = [label.id]
  for cancel in [true, false] {
    editor.begin(Sample(tip, source: .touch))
    editor.drag(Sample(CGPoint(x: 130, y: tip.y), source: .touch))
    editor.drag(Sample(CGPoint(x: 100, y: tip.y), source: .touch))
    #expect(editor.committedScene == original)
    editor.end(cancel: cancel)
    if cancel { #expect(editor.scene == original) }
  }
  let resized = editor.scene.elements[0]
  #expect(resized.bounds.height > label.bounds.height)
  let arrow = try #require(editor.scene.visible.last)
  #expect(arrow.endpoints == [free, CGPoint(x: 100, y: resized.bounds.midY)])
  editor.undo()
  #expect(editor.scene == original)
}
