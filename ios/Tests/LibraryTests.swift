import CoreGraphics
import DrawingDocuments
import DrawingEditor
import DrawingRenderer
import DrawingThumbnails
import Foundation
import Testing

@testable import DrawingAgent
@testable import DrawingCore
@testable import DrawingProjects

func directory() throws -> URL {
  let d = FileManager.default.temporaryDirectory.appending(path: "flowcydraw-" + UUID().uuidString)
  try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
  return d
}

@Test func discoveryAndReopen() async throws {
  let dir = try directory()
  let input = dir.appending(path: "old")
  var scene = Scene()
  scene.appendFlow(["Discover", "Draw"], at: CGPoint(x: -400, y: -500))
  scene.meta["unrecognized"] = .string("keep")
  let original = try scene.data()
  var dates = [String: Date]()
  for i in 0..<200 {
    var bytes = original
    bytes.append(Data(repeating: 32, count: i))
    let folder = input.appending(path: "folder\(i)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appending(path: "Untitled scene.excalidraw")
    try bytes.write(to: url)
    dates[url.resolvingSymlinksInPath().path] = try url.resourceValues(forKeys: [
      .contentModificationDateKey
    ]).contentModificationDate
  }
  let lib = try Library(root: dir)
  let label = CollectionLabel(name: "Study")
  try await lib.label(label)
  let cards = try await lib.discover(input)
  #expect(Set(cards.map(\.id)).count == 200)
  for p in cards {
    let image = try await Previews.shared.preview(
      url: p.url, id: p.id, revision: p.revision, dark: false, width: 180)
    #expect(image != nil)
    #expect(try digest(Data(contentsOf: p.url)) == p.revision)
    #expect(
      try p.url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        == dates[p.url.resolvingSymlinksInPath().path])
  }
  let old = cards[0]
  let other = cards[1]
  let new = old.url.deletingLastPathComponent().appending(path: "Moved.excalidraw")
  try FileManager.default.moveItem(at: old.url, to: new)
  let updated = try await lib.discover(input)
  #expect(updated.first { $0.url.path == new.path }?.id == old.id)
  try await lib.assign(old.id, label.id, true)
  let restarted = try Library(root: dir)
  let (p, loaded) = try await restarted.open(old.id)
  #expect(p.edited == nil && p.opened != nil)
  #expect(loaded.meta["unrecognized"] == .string("keep"))
  #expect(try await restarted.catalog().contains(old.id, in: label.id))
  var unrelated = Scene()
  unrelated.appendFlow(["Different"], at: .zero)
  try unrelated.data().write(to: other.url)
  await #expect(throws: DrawingError.changed) { try await restarted.open(other.id) }
  try await restarted.forget(old.id)
  #expect(FileManager.default.fileExists(atPath: new.path))
}
@Test func syncMembership() async throws {
  let a = Membership(project: "P", label: "L")
  let b = Membership(project: "P", label: "L")
  let remove = Membership(project: "P", label: "L", removes: [a.id])
  #expect(Membership.active([remove, b, a, remove]).map(\.id) == [b.id])
  let dir = try directory()
  let lib = try Library(root: dir)
  let p = try await lib.create("Demo")
  var l = CollectionLabel(name: "Test")
  try await lib.label(l)
  try await lib.assign(p.id, l.id, true)
  try await lib.trash(p.id)
  try await lib.trash(p.id, restore: true)
  #expect(try await lib.catalog().contains(p.id, in: l.id))
  l.deleted = true
  try await lib.label(l)
  #expect(try await lib.catalog().projects.count == 1)
}
@MainActor @Test func strokeAndBinding() throws {
  let ed = Editor(scene: Scene())
  ed.tool = .freedraw
  ed.begin(Sample(.zero, source: .pointer))
  for n in 1...30 { ed.drag(Sample(CGPoint(x: n, y: n), source: .pointer)) }
  ed.end()
  #expect(ed.scene.visible.first?.points.count == 31)
  ed.undo()
  #expect(ed.scene.visible.isEmpty)
  ed.redo()
  #expect(ed.scene.visible.count == 1)
  ed.insertFlow(["One", "Two"])
  #expect(ed.scene.visible.count == 6)
  let box = ed.scene.elements[1]
  let x = ed.scene.elements[3].origin.x
  ed.scene.move([box.id], by: CGPoint(x: 42, y: 0))
  #expect(ed.scene.elements[3].origin.x == x + 42)
  ed.undo()
  #expect(ed.scene.visible.count == 1)
}
@MainActor @Test func parity() async throws {
  var rng = Rough(seed: 42, roughness: 1)
  #expect(rng.next() == Double(42 * 48271) / 2147483648.0)
  let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent().appending(
      path: "shared/fixtures/drawings")
  for file in try FileManager.default.contentsOfDirectory(
    at: fixtures, includingPropertiesForKeys: nil) where file.pathExtension == "excalidraw"
  {
    let data = try Data(contentsOf: file)
    let scene = try Scene(data: data)
    #expect(try Scene(data: scene.data()) == scene)
    #expect(scene.bounds.minX < 0)
    for width in [300, 600, 1200] {
      #expect(Ink.render(scene, size: CGSize(width: width, height: width / 2)) != nil)
    }
    for fmt in Files.Format.allCases { #expect(try !Files.export(scene, fmt).isEmpty) }
    let root = try directory()
    let library = try Library(root: root)
    let project = try await library.create(
      file.deletingPathExtension().lastPathComponent, data: data)
    let editor = Editor(scene: try await library.open(project.id).1)
    editor.tool = .freedraw
    editor.color = "#12845f"
    editor.width = 4
    editor.begin(.init(.init(x: 332, y: -9), source: .pointer))
    for i in 1...30 {
      let offset = i <= 9 ? i * 2 : 18 - (i - 9) * 2
      editor.drag(.init(.init(x: 332 + i * 2, y: -9 + offset), source: .pointer))
    }
    editor.end()
    let saved = try await library.save(project.id, scene: editor.scene, expected: project.revision)
    let restarted = try Library(root: root)
    let reloaded = try await restarted.open(saved.id).1
    #expect(reloaded.elements.last?.points.count == 31)
    #expect(reloaded.elements.count == scene.elements.count + 1)
    if let path = ProcessInfo.processInfo.environment["FLOWCY_ROUNDTRIP"] {
      try Files.read(saved.url).write(
        to: URL(fileURLWithPath: path).appending(path: file.lastPathComponent))
    }
    let future = String(decoding: data, as: UTF8.self).replacingOccurrences(
      of: "\"version\": 2", with: "\"version\": 123")
    #expect(throws: DrawingError.protectedFile) { try Scene(data: Data(future.utf8)).data() }
  }
  #expect(Meter.dollars(1_250_000) == "$1.2500")
}

@Test func diagramResponses() throws {
  #expect(try Diagram.labels("```json\n[\" Start \", \"Finish\"]\n```") == ["Start", "Finish"])
  for bad in [
    "[]", "[\"  \"]", "[4]", "[\"\(String(repeating: "a", count: 41))\"]",
    "[" + Array(repeating: "\"x\"", count: 13).joined(separator: ",") + "]",
    "Use this: [\"Step\"]",
  ] {
    #expect(throws: DrawingError.invalid) { try Diagram.labels(bad) }
  }
}

@MainActor @Test func drawingChatPreservesDraftOnUnavailableProvider() {
  let chat = DrawingChat()
  chat.draft = "Order"
  chat.reason = "Unavailable"
  chat.send(revision: 4) { _, _ in Issue.record("Unexpected insertion") }
  #expect(chat.error == "Unavailable")
  chat.source = .flowcy
  chat.send(revision: 4) { _, _ in Issue.record("Unexpected insertion") }
  #expect(chat.sheet == .usage)
  #expect(chat.draft == "Order")
  #expect(chat.messages.isEmpty)
}

#if os(macOS)
  import RxAgentSDK

  @MainActor @Test func groupedLocalModels() {
    let local = LocalAgents()
    let codex = LocalAgents.Group(
      id: .codex, name: "Codex",
      models: [.init(id: "shared", displayName: "A", fastModeDefault: false)],
      fallbackLevels: .levels("high"))
    let other = LocalAgents.Group(
      id: .acp("other"), name: "Other",
      models: [.init(id: "shared", displayName: "B", reasoningLevels: [])],
      fallbackLevels: .levels("low"))
    local.updateGroups([codex])
    #expect(local.modelName == "A")
    #expect(local.levels.first?.id == "high")
    local.effort = "high"
    local.fast = true
    local.updateGroups([codex, other])
    #expect(local.effort == "high" && local.fast == true)

    local.select(other, model: "shared")
    #expect(local.clientID == other.id && local.model == "shared")
    #expect(local.modelName == "B" && local.levels.isEmpty)
    #expect(local.fastDefault == nil && local.fast == nil && local.effort == nil)

    let automatic = LocalAgents.Group(
      id: other.id, name: other.name, models: [], fallbackLevels: .levels("low"))
    local.updateGroups([automatic])
    #expect(local.model == nil && local.levels.first?.id == "low")
    local.updateGroups([codex, other])
    #expect(local.clientID == other.id && local.modelName == "B")
  }

  private struct ScriptedAgent: AgentClient {
    let id = AgentClientID.codex
    let displayName = "Test"
    let provider = AgentProvider.codex
    let capabilities = AgentCapabilities.codexDefaults
    let events: [AgentEvent]
    var hangs = false
    func isAvailable() async -> Bool { true }
    func send(_ request: AgentSendRequest) -> AsyncStream<AgentEvent> {
      AsyncStream { continuation in
        for event in events { continuation.yield(event) }
        if !hangs { continuation.finish() }
      }
    }
    func cancel(turn: UUID) async {}
    func endSession(thread: AgentThreadID) async {}
  }

  @Test func localDiagramTurns() async throws {
    let request = AgentSendRequest(
      threadID: AgentThreadID(), prompt: "Test", workingDirectory: .temporaryDirectory)
    let parts: [AgentEvent] = [
      .thinkingDelta("ignore"), .textDelta("[\"A\","), .textDelta("\"B\"]"),
    ]
    let complete = ScriptedAgent(events: parts + [.turnEnded(TurnResult())])
    let labels = try await LocalAgents.run(complete, request)
    #expect(labels == .diagram(["A", "B"]))
    for end: [AgentEvent] in [[], [.turnEnded(TurnResult(isError: true))], [.failed(.cancelled)]] {
      await #expect(throws: (any Error).self) {
        try await LocalAgents.run(ScriptedAgent(events: parts + end), request)
      }
    }
    let task = Task {
      try await LocalAgents.run(ScriptedAgent(events: parts, hangs: true), request)
    }
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
  }
#endif
