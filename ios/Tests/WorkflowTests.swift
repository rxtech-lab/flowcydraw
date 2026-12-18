import CoreGraphics
import DrawingCore
import DrawingDocuments
import DrawingEditor
import DrawingRenderer
import DrawingThumbnails
import Foundation
import Testing

@testable import DrawingProjects

@Test @MainActor func editAndRestart() async throws {
  let dir = try directory()
  let first = try Library(root: dir)
  var file = try await first.create("My sketch")
  let ed = Editor(scene: try await first.open(file.id).1)
  ed.tool = .freedraw
  ed.begin(.init(CGPoint(x: 20, y: 30), source: .pointer))
  for i in 1...65 { ed.drag(.init(CGPoint(x: 20 + i * 3, y: 40 + i), source: .pointer)) }
  ed.end()
  let previous = file.revision
  file = try await first.save(file.id, scene: ed.scene, expected: file.revision)
  #expect(previous != file.revision)
  let second = try Library(root: dir)
  let (entry, drawing) = try await second.open(file.id)
  #expect(entry.edited != nil)
  #expect(drawing.elements.first?.points.count == 66)
  let copy = try await second.create("My sketch", data: drawing.data())
  #expect(copy.id != entry.id)
  let backup = try Data(contentsOf: entry.url)
  let blank = Scene()
  _ = try await second.save(copy.id, scene: blank, expected: copy.revision)
  #expect(try Data(contentsOf: entry.url) == backup)
  try blank.data().write(to: entry.url)
  await #expect(throws: DrawingError.changed) {
    try await first.save(file.id, scene: drawing, expected: file.revision)
  }
  await #expect(throws: DrawingError.changed) {
    try await Previews.shared.preview(
      url: entry.url, id: entry.id, revision: entry.revision, dark: false)
  }
}
@Test func pastedRelationships() throws {
  var s = Scene()
  s.appendFlow(["Start", "End"], at: .zero)
  let originals = Set(s.elements.map(\.id))
  let pasted = s.paste(s.elements, offset: CGPoint(x: 0, y: 150))
  #expect(originals.isDisjoint(with: pasted))
  let arrow = s.elements.last { $0.kind == "arrow" }!
  #expect(pasted.contains(arrow.raw["startBinding"]!.fields["elementId"]!.text))
  #expect(pasted.contains(arrow.raw["endBinding"]!.fields["elementId"]!.text))
  let svg = try String(decoding: Files.export(s, .svg), as: UTF8.self)
  #expect(svg.contains("<path") && svg.contains("<text") && !svg.contains("data:image/png"))
  let library = try DrawingLibrary(
    data: Data("{\"type\":\"excalidrawlib\",\"version\":2,\"libraryItems\":[]}".utf8))
  #expect(try DrawingLibrary(data: library.data()).libraryItems.isEmpty)
}
@Test func thousandProjectIndex() async throws {
  let dir = try directory()
  let source = dir.appending(path: "Scans")
  try FileManager.default.createDirectory(at: source, withIntermediateDirectories: false)
  var scene = Scene()
  scene.appendFlow(["Index", "Lookup"], at: .zero)
  let bytes = try scene.data()
  for i in 0..<1000 { try bytes.write(to: source.appending(path: "Drawing \(i).excalidraw")) }
  let lib = try Library(root: dir)
  let discover = try await ContinuousClock().measure { _ = try await lib.discover(source) }
  let startup = try await ContinuousClock().measure {
    let other = try Library(root: dir)
    let cards = try await other.catalog()
    #expect(cards.projects.count == 1000)
  }
  print("1,000 small documents · scan \(discover) · SQLite reopen \(startup)")
}

@Test func cloudOrderAndAccountIsolation() async throws {
  let root = try directory()
  let folder = root.appending(path: "Drive")
  let library = try Library(root: root)
  await library.bindCloud("A", folder: folder)
  let id = UUID().uuidString
  let item = CloudIdentity(project: id, name: "Pending", modified: Date(), trashed: nil)
  let event = Change(id: "event", account: "A", identity: item)
  try await library.merge(event)
  try await library.merge(event)
  let first = try await library.catalog()
  #expect(first.projects.count == 1)
  let p = try #require(first.projects.first)
  #expect(p.status == "Waiting for iCloud")
  #expect(!FileManager.default.fileExists(atPath: p.url.path))
  let group = CollectionLabel(name: "Cloud")
  try await library.label(group, cloud: true)
  try await library.assign(id, group.id, true)
  try FileManager.default.createDirectory(
    at: p.url.deletingLastPathComponent(), withIntermediateDirectories: true)
  try Scene().data().write(to: p.url)
  try await library.refresh()
  let ready = try await library.catalog()
  #expect(ready.projects.count == 1 && ready.projects.first?.status == "")
  #expect(ready.contains(id, in: group.id))
  await library.bindCloud("B", folder: folder)
  let other = try await library.catalog()
  #expect(other.projects.isEmpty && other.labels.isEmpty)
  let restart = try Library(root: root)
  await restart.bindCloud("A", folder: folder)
  #expect(try await restart.catalog().contains(id, in: group.id))
  #expect(try await restart.pendingCount() == 2)
}
private extension Library {
  func changesToSend() throws -> [Change] { try db.rows("outbox", Change.self) }

  func rejectLabelWrites(_ reject: Bool) throws {
    try db.exec(reject
      ? "CREATE TRIGGER fail BEFORE INSERT ON labels BEGIN SELECT RAISE(ABORT, 'test'); END"
      : "DROP TRIGGER fail")
  }
}

@Test func cloudCollectionMovesDrawingsAndSyncsMemberships() async throws {
  let root = try directory()
  let drive = root.appending(path: "Drive")
  let lib = try Library(root: root)
  await lib.bindCloud("A", folder: drive)
  let label = CollectionLabel(name: "Design")
  let other = CollectionLabel(name: "Other")
  try await lib.label(label)
  try await lib.label(other)
  let local = try await lib.create("Sketch")
  let cloud = try await lib.create("Sketch", cloud: true)
  let trash = try await lib.create("Deleted")
  let file = root.appending(path: "Outside.excalidraw")
  let bytes = try Scene().data()
  try bytes.write(to: file)
  let external = try #require(try await lib.discover(file).first)
  for p in [local, cloud, external, trash] { try await lib.assign(p.id, label.id, true) }
  try await lib.assign(local.id, other.id, true)
  try await lib.saveChat(local.id, bytes)
  try await lib.trash(trash.id)
  let original = try #require(try await lib.catalog().labels.first { $0.id == label.id })
  try await lib.label(original, cloud: true)
  let after = try await lib.catalog()
  let moved = try #require(after.projects.first { $0.id == local.id })
  #expect(moved.source == .cloud && moved.cloudAccount == "A")
  #expect(try digest(Files.read(moved.url)) == local.revision)
  #expect(!FileManager.default.fileExists(atPath: local.url.path))
  #expect(try await lib.chat(local.id) == bytes)
  #expect(after.contains(local.id, in: other.id))
  #expect(after.contains(cloud.id, in: label.id))
  #expect(!after.contains(trash.id, in: label.id))
  #expect(!after.contains(external.id, in: label.id))
  #expect(try Data(contentsOf: file) == bytes)
  let copy = try #require(after.projects.first { $0.name == "Outside" && $0.source == .cloud })
  #expect(try Files.read(copy.url) == bytes)
  #expect(after.contains(copy.id, in: label.id))
  #expect(after.links.filter { $0.label == label.id }.count == 3)

  let second = try Library(root: root.appending(path: "OtherDevice"))
  await second.bindCloud("A", folder: drive)
  for change in try await lib.changesToSend().reversed() { try await second.merge(change) }
  try await second.refresh()
  let remote = try await second.catalog()
  #expect(remote.labels.map(\.id) == [label.id])
  #expect(remote.projects.count == 3 && remote.links.count == 3)
  for id in [local.id, cloud.id, copy.id] {
    #expect(remote.contains(id, in: label.id))
    #expect(try await second.open(id).0.status.isEmpty)
  }
  let renamed = try #require(after.labels.first { $0.id == label.id })
  await lib.bindCloud("B", folder: drive)
  await #expect(throws: DrawingError.unavailable) { try await lib.label(renamed, cloud: true) }
  #expect(try await lib.pendingCount() == 0)
}

@Test func collectionPickerChangesAreAtomic() async throws {
  let root = try directory()
  let lib = try Library(root: root)
  let one = try await lib.create("One")
  let two = try await lib.create("Two")
  let ids: Set<String> = [one.id, two.id]
  let local = CollectionLabel(name: "Local")
  let cloud = CollectionLabel(name: "Cloud")
  try await lib.updateCollections([:], projects: [one.id], new: local)
  let before = try await lib.catalog()
  #expect(before.collections(for: one.id).map(\.name) == ["Local"])
  #expect(before.collections(for: two.id).isEmpty)
  let drive = root.appending(path: "Drive")
  await lib.bindCloud("A", folder: drive)
  try await lib.updateCollections([local: true], projects: ids, new: cloud, syncNew: true)
  let result = try await lib.catalog()
  #expect(result.links.count == 4)
  #expect(result.projects.allSatisfy { $0.source == .cloud })
  for id in ids {
    #expect(result.collections(for: id).map(\.name) == ["Cloud", "Local"])
    #expect(result.collections(for: id).first?.cloudAccount == "A")
    #expect(result.contains(id, in: local.id))
    #expect(result.contains(id, in: cloud.id))
  }
  let synced = try #require(result.labels.first { $0.id == cloud.id })
  let third = try await lib.create("Three")
  try Data("changed".utf8).write(to: third.url)
  await #expect(throws: DrawingError.changed) {
    try await lib.updateCollections([local: false, synced: true], projects: [third.id, one.id])
  }
  #expect(try await lib.catalog().links.count == 4)
  try await lib.updateCollections([local: false, synced: false], projects: ids)
  let removed = try await lib.catalog()
  #expect(removed.links.isEmpty)
  #expect(removed.collections(for: one.id).isEmpty)
}

@Test func cloudCollectionRollbackAndRetry() async throws {
  let root = try directory()
  let drive = root.appending(path: "Drive")
  let lib = try Library(root: root)
  let local = try await lib.create("One")
  try await lib.label(CollectionLabel(name: "Local"))
  let group = try #require(try await lib.catalog().labels.first)
  try await lib.assign(local.id, group.id, true)
  await lib.bindCloud("A", folder: nil)
  await #expect(throws: DrawingError.unavailable) { try await lib.label(group, cloud: true) }
  await lib.bindCloud("A", folder: drive)
  try await lib.rejectLabelWrites(true)
  await #expect(throws: DrawingError.permission) { try await lib.label(group, cloud: true) }
  let after = try await lib.catalog()
  #expect(after.labels.first?.cloudAccount == nil && after.projects.first?.source == .local)
  #expect(after.contains(local.id, in: group.id))
  #expect(try await lib.pendingCount() == 0)
  #expect(try digest(Files.read(local.url)) == local.revision)
  try await lib.rejectLabelWrites(false)
  try await lib.label(group, cloud: true)
  #expect(try await lib.pendingCount() == 3)
}

@Test func mediaAndOfflineLibrary() throws {
  var s = Scene()
  s.appendFlow(["晨", "🌻"], at: .zero)
  let library = try DrawingLibrary(elements: s.elements)
  #expect(try DrawingLibrary(data: library.data()).scenes().first?.elements == s.elements)
  let image = try Files.export(s, .png)
  try Files.insertImage(image, at: .init(x: 10, y: 120), into: &s)
  let reopened = try Scene(data: s.data())
  #expect(reopened.imageURL(reopened.elements.last!)?.hasPrefix("data:image/png;base64,") == true)
  #expect(Ink.render(reopened, size: .init(width: 640, height: 384), dark: true) != nil)
  var malformed = Data(image.prefix(6))
  malformed.append(Data("not a PNG".utf8))
  #expect(throws: DrawingError.invalid) { try Files.insertImage(malformed, at: .zero, into: &s) }
}

@MainActor @Test func roomUndoPreservesPeerEdits() {
  let editor = Editor(scene: Scene(), shared: true)
  editor.tool = .rectangle
  editor.begin(.init(.zero))
  editor.drag(.init(.init(x: 45, y: 55)))
  #expect(editor.committedScene.elements.isEmpty)
  editor.end()
  let peer = Element(kind: "diamond", at: .init(x: 400, y: 0))
  editor.scene.elements.append(peer)
  editor.undo()
  #expect(editor.scene.elements[0].deleted)
  #expect(editor.scene.visible == [peer])
  editor.redo()
  #expect(editor.scene.visible.count == 2)
  editor.scene.elements[0].origin.x = 100
  editor.scene.elements[0].touch()
  let remote = editor.scene
  editor.undo()
  #expect(editor.scene == remote)
}

@Test func rotatedBoundsAndPreviewRevisions() async throws {
  var scene = Scene()
  var box = Element(
    kind: "rectangle", at: CGPoint(x: -350, y: 200), size: CGSize(width: 200, height: 40))
  box.raw["angle"] = .number(.pi / 2)
  var removed = Element(kind: "diamond", at: CGPoint(x: 8200, y: 3500))
  removed.raw["isDeleted"] = .flag(true)
  scene.elements = [box, removed]
  #expect(abs(box.bounds.width - 40) < 0.001)
  #expect(abs(box.bounds.height - 200) < 0.001)
  #expect(scene.bounds.maxX < 0)
  let bounds = scene.bounds
  scene.meta["appState"] = .object(["scrollX": .number(50000), "scrollY": .number(9000)])
  #expect(scene.bounds == bounds)
  let file = try directory().appending(path: "preview.excalidraw")
  let data = try scene.data()
  try data.write(to: file)
  let cache = Previews()
  let preview = try await cache.preview(
    url: file, id: "rotated", revision: digest(data), dark: false)
  #expect(preview?.width == 560)
  let timestamp = try file.resourceValues(forKeys: [.contentModificationDateKey])
    .contentModificationDate
  let newer = try Scene().data()
  try newer.write(to: file)
  if let timestamp {
    try FileManager.default.setAttributes([.modificationDate: timestamp], ofItemAtPath: file.path)
  }
  await cache.clear()
  await #expect(throws: DrawingError.changed) {
    try await cache.preview(url: file, id: "rotated", revision: digest(data), dark: false)
  }
  #expect(
    try await cache.preview(url: file, id: "rotated", revision: digest(newer), dark: false) == nil)
}

@Test @MainActor func doubleClickBoundText() throws {
  var scene = Scene()
  scene.appendFlow(["Review", "Ship"], at: .zero)
  let editor = Editor(scene: scene)
  editor.offset = CGPoint(x: 25, y: 30)
  editor.zoom = 2
  let insideBox = Sample(CGPoint(x: 53, y: 60))
  editor.begin(insideBox)
  editor.end()
  #expect(!editor.editingText)
  editor.begin(insideBox, clickCount: 2)
  editor.end()
  #expect(editor.editingText && editor.text == "Review")
  editor.text = "Approved\nToday"
  #expect(editor.committedScene == scene)
  editor.finishText()
  let edited = editor.scene
  #expect(edited.elements.count == scene.elements.count)
  let label = try #require(edited.visible.first { $0.kind == "text" })
  #expect(label.id == scene.elements[1].id)
  #expect(label.s("text") == "Approved\nToday")
  #expect(label.s("originalText") == label.s("text"))
  #expect(label.s("containerId") == scene.elements[0].id)
  #expect(label.bounds.midY == scene.elements[0].bounds.midY)
  #expect(edited.elements[0] == scene.elements[0])
  #expect(editor.revision == 1)
  editor.undo()
  #expect(editor.scene == scene)
  editor.redo()
  #expect(editor.scene == edited)
  #expect(try Scene(data: edited.data()).elements == edited.elements)
}

@Test @MainActor func doubleClickStandaloneText() {
  let editor = Editor(scene: Scene())
  let tap = Sample(CGPoint(x: 90, y: 75), source: .touch)
  editor.begin(tap, clickCount: 2)
  editor.text = "Review"
  editor.finishText()
  let before = editor.scene
  editor.begin(tap, clickCount: 2)
  #expect(editor.text == "Review")
  editor.text = "Discard this"
  editor.finishText(cancel: true)
  #expect(editor.scene == before)
  editor.begin(tap, clickCount: 2)
  editor.finishText()
  #expect(editor.revision == 1)
  editor.tool = .text
  editor.begin(tap)
  editor.end()
  editor.text = "A much longer label"
  editor.finishText()
  #expect(editor.scene.visible.count == 1)
  #expect(editor.scene.elements[0].n("width") > before.elements[0].n("width"))
  editor.readOnly = true
  editor.begin(tap, clickCount: 2)
  editor.end()
  #expect(!editor.editingText)
}

@Test @MainActor func addAndClearShapeLabel() throws {
  var scene = Scene()
  var box = Element(kind: "rectangle", at: .zero, size: .init(width: 180, height: 90))
  box.bind(to: "connector", type: "arrow")
  scene.elements = [box]
  let editor = Editor(scene: scene)
  let point = Sample(CGPoint(x: 90, y: 45))
  editor.begin(point, clickCount: 2)
  editor.text = "Review"
  editor.finishText()
  let label = try #require(editor.scene.visible.last)
  #expect(label.s("containerId") == box.id)
  #expect(label.bounds.midX == 90 && label.bounds.midY == 45)
  #expect(editor.scene.elements[0].raw["boundElements"]?.items.last?.fields["id"]?.text == label.id)
  editor.begin(point, clickCount: 2)
  #expect(editor.text == "Review")
  editor.text = ""
  editor.finishText()
  #expect(editor.scene.visible.count == 1)
  #expect(editor.scene.elements[0].raw["boundElements"] == box.raw["boundElements"])
  editor.undo()
  #expect(editor.scene.visible.last == label)
  editor.scene.elements[0].raw["locked"] = .flag(true)
  editor.begin(point, clickCount: 2)
  #expect(!editor.editingText)
}

#if os(macOS)
  import AppKit
  import class SwiftUI.NSHostingView

  @Test @MainActor func labelKeyboardFocus() async throws {
    _ = NSApplication.shared
    var scene = DrawingCore.Scene()
    scene.elements = [.label("Review", at: .zero)]
    let editor = Editor(scene: scene)
    let host = NSHostingView(rootView: Board(editor))
    let window = NSWindow(
      contentRect: CGRect(x: 0, y: 0, width: 800, height: 600),
      styleMask: [.titled], backing: .buffered, defer: false)
    window.contentView = host
    window.alphaValue = 0
    window.makeKeyAndOrderFront(nil)
    defer { window.orderOut(nil) }
    host.layoutSubtreeIfNeeded()
    for _ in 0..<50 where editor.size == .zero {
      try await Task.sleep(for: .milliseconds(20))
    }
    let center = CGPoint(x: editor.size.width / 2, y: editor.size.height / 2)
    editor.begin(.init(center), clickCount: 2)
    #expect(editor.text == "Review")
    for _ in 0..<50 {
      if let input = window.firstResponder as? NSTextView, input.selectedRange().length == 6 {
        input.insertText("Approved", replacementRange: input.selectedRange())
        editor.finishText()
        #expect(editor.scene.visible.first?.s("text") == "Approved")
        return
      }
      try await Task.sleep(for: .milliseconds(20))
    }
    Issue.record("The inline editor did not receive keyboard focus and select the label")
  }
#endif

@Test @MainActor func editCenteredImportedLabelAndArrow() {
  var scene = Scene()
  let shape = Element(kind: "diamond", at: .zero, size: CGSize(width: 160, height: 100))
  let title = Element.label("Review", at: CGPoint(x: 30, y: 36), width: 100)
  var arrow = Element(kind: "arrow", at: CGPoint(x: 180, y: 50))
  arrow.points = [.zero, CGPoint(x: 120, y: 0)]
  scene.elements = [shape, title, arrow]
  let editor = Editor(scene: scene)
  editor.begin(.init(CGPoint(x: 80, y: 20)), clickCount: 2)
  #expect(editor.text == "Review")
  editor.text = "Check"
  editor.finishText()
  #expect(editor.scene.elements.count == 3)
  #expect(editor.scene.elements[1].id == title.id)
  #expect(editor.scene.elements[1].s("containerId").isEmpty)
  let middle = CGPoint(x: 240, y: 50)
  editor.begin(.init(middle), clickCount: 2)
  editor.text = "Yes"
  editor.finishText()
  #expect(editor.scene.visible.last?.s("containerId") == arrow.id)
  #expect(editor.scene.layout.arrowGaps[arrow.id]?.midX == middle.x)
  editor.begin(.init(middle), clickCount: 2)
  #expect(editor.text == "Yes")
  editor.text = "Maybe"
  editor.finishText()
  #expect(editor.scene.visible.count == 4)
  #expect(editor.scene.visible.last?.s("text") == "Maybe")
}
