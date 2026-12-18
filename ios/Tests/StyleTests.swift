import DrawingCore
import DrawingEditor
import DrawingRenderer
import Foundation
import Testing

@testable import DrawingAgent

@Test func styleFile() throws {
  let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appending(path: "../../shared/fixtures/styles/Lagoon.flowcystyle")
  let sample = try DrawingStyle(data: Data(contentsOf: url))
  #expect(sample == DrawingStyle())
  for style in DrawingStyle.starters {
    let bytes = try style.data()
    #expect(try DrawingStyle(data: bytes) == style)
    #expect(try DrawingAction.tool("save_style_preset", arguments: bytes) == .saveStyle(style))
    let preview = DrawingStyle.preview(style)
    #expect(preview.visible.count == 8)
    #expect(Ink.render(preview, size: CGSize(width: 800, height: 180)) != nil)
    #expect(preview.visible.first?.s("backgroundColor") == style.backgroundColor)
    #expect(preview.visible[1].n("fontSize") == Double(style.fontSize))
    #expect(preview.visible[2].s("strokeStyle") == style.strokeStyle)
    #expect(try Scene(data: preview.data()) == preview)
  }
  let original = try sample.data()
  for (key, value): (String, Any) in [
    ("version", 2), ("strokeColor", "url(bad)"), ("backgroundColor", "#zzz"),
    ("fontSize", 999), ("name", "../bad"), ("fontFamily", 4), ("strokeWidth", -1),
    ("roughness", 9), ("strokeStyle", "x"), ("fillStyle", "x"),
  ] {
    var object = try #require(JSONSerialization.jsonObject(with: original) as? [String: Any])
    object[key] = value
    let bytes = try JSONSerialization.data(withJSONObject: object)
    #expect(throws: DrawingStyle.Failure.invalid) { try DrawingStyle(data: bytes) }
  }
  #expect(throws: DrawingStyle.Failure.invalid) { try DrawingStyle(data: Data(count: 16385)) }
}

@Test @MainActor func styleLifecycle() async throws {
  let suite = UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let store = StyleLibrary(defaults: defaults)
  let draft = Draft()
  try await draft.create(DrawingStyle())
  try await draft.save("Ocean")
  guard case .saveStyle(var value) = try await draft.action() else {
    Issue.record("No style saved")
    return
  }
  try store.save(value)
  #expect(store.active == nil)
  store.select(value)
  let reopened = StyleLibrary(defaults: defaults)
  #expect(reopened.active == value)
  #expect(throws: DrawingStyle.Failure.duplicate) { try reopened.save(value) }
  #expect(reopened.unique(value).name == "Ocean (2)")
  let old = value
  value.name = "Pacific"
  try reopened.save(value, replacing: old)
  #expect(reopened.active == value)
  reopened.delete(value)
  #expect(StyleLibrary(defaults: defaults).active == nil)
}

@Test @MainActor func styledDrawing() throws {
  let editor = Editor(scene: Scene())
  let style = DrawingStyle.starters[1]
  editor.style = style
  editor.tool = .rectangle
  editor.begin(.init(.zero))
  editor.drag(.init(.init(x: 80, y: 50)))
  editor.end()
  editor.insertLabel("Hello", at: .zero)
  #expect(editor.scene.visible[0].raw["roundness"] == .null)
  #expect(editor.scene.visible[1].s("strokeColor") == style.textColor)
  editor.insertFlow(["Design", "Build"])
  let previous = editor.scene
  let box = previous.visible[2]
  editor.selected = [box.id]
  editor.applyStyle(DrawingStyle())
  #expect(editor.scene.visible[3].n("fontFamily") == 2)
  #expect(editor.scene.visible[4] == previous.visible[4])
  editor.undo()
  #expect(editor.scene == previous)
}

@Test func customStyleExchange() throws {
  let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appending(path: "../../shared/fixtures/styles/Honeycomb.flowcystyle")
  let bytes = try Data(contentsOf: url)
  let style = try DrawingStyle(data: bytes)
  #expect(try DrawingAction.tool("save_style_preset", arguments: bytes) == .saveStyle(style))
  #expect(try DrawingStyle(data: style.data()) == style)
  let preview = DrawingStyle.preview(style)
  let restored = try Scene(data: preview.data())
  var box = restored.elements[0]
  #expect(box.styleOutline?.count == 6)
  let vertex = try #require(box.styleOutline?.first)
  #expect(abs(Double(vertex.x) - box.n("width") * 0.14) < 0.000001)
  box.raw["width"] = .number(300)
  #expect(box.styleOutline?[0].x == 42)
  #expect(Ink.family(restored.elements[1]).contains("Georgia"))
  var other = style
  other.fontName = "MissingFlowcyFont123"
  other.outline = nil
  other.apply(to: &box)
  #expect(box.styleOutline == nil)
  #expect(Ink.family(DrawingStyle.preview(other).elements[1]) == "Helvetica")
  other.fontName = "bad\"font"
  #expect(!other.valid)
  for invalid in [
    [1, 2], [0, 0, 0, 0, 0, 0], [0, 0, 100, 0, 0, 101], Array(repeating: 1, count: 50),
  ] {
    #expect(!DrawingStyle.validOutline(invalid))
  }
}
