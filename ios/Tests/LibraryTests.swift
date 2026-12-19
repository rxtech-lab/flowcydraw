import CoreGraphics
import DrawingDocuments
import DrawingEditor
import DrawingRenderer
import DrawingThumbnails
import Foundation
import RxAgentSDK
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
  #expect(Meter(key: "agent_cost_5h", used: 5, limit: 0, resetsAt: nil).fraction == 1)
  #expect(Meter(key: "agent_cost_30d", used: 5, limit: nil, resetsAt: nil).fraction == 0)
}

@Test func drawingToolArguments() throws {
  let valid = Data(#"{"labels":[" Start ","Finish"]}"#.utf8)
  #expect(try DrawingAction.tool("create_elements", arguments: valid) == .diagram(["Start", "Finish"]))
  #expect(try DrawingAction.tool("rename_selected", arguments: valid) == .rename(["Start", "Finish"]))
  #expect(throws: DrawingError.invalid) { try DrawingAction.tool("other", arguments: valid) }
  for bad in [
    "[]", "[\"  \"]", "[4]", "[\"\(String(repeating: "a", count: 41))\"]",
    "[" + Array(repeating: "\"x\"", count: 13).joined(separator: ",") + "]",
    #"["Step"],"extra":true"#,
  ] {
    let args = Data("{\"labels\":\(bad)}".utf8)
    for name in ["create_elements", "rename_selected"] {
      #expect(throws: DrawingError.invalid) { try DrawingAction.tool(name, arguments: args) }
    }
  }
}

@MainActor @Test func flowcyUsageSurvivesOfflineEditor() async {
  let chat = DrawingChat()
  chat.source = .flowcy
  chat.catalog = ["previous"]
  chat.flowcyModel = "previous"
  let meter = Meter(key: "agent_cost_5h", used: 1, limit: 4, resetsAt: nil)
  await chat.refresh(usage: { [meter] }, models: { throw URLError(.cannotConnectToHost) })
  #expect(chat.meters.first?.fraction == 0.25)
  #expect(chat.usageError == nil)
  #expect(chat.catalog.isEmpty && chat.flowcyModel.isEmpty)
  #expect(!chat.loading && !chat.needsLogin)

  await chat.refresh(usage: { throw URLError(.userAuthenticationRequired) }, models: { ["model"] })
  #expect(chat.needsLogin)
  #expect(chat.meters.isEmpty && chat.catalog.isEmpty)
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

  @Test func mainAppLibraryStaysSeparateFromAgents() throws {
    let library = try directory()
    let container = library.appending(path: "Containers/app.flowcy.draw/Data/Library")
    let previous = container.appending(path: "Application Support")
    let direct = library.appending(path: "Application Support/app.flowcy.draw")
    let standalone = library.appending(path: "Application Support/FlowcyDraw")
    try FileManager.default.createDirectory(at: standalone, withIntermediateDirectories: true)
    #expect(DrawingStorage.mainAppSupport(library: library, sandboxed: false).path == direct.path)
    #expect(DrawingStorage.mainAppSupport(library: container, sandboxed: true).path == previous.path)
    try FileManager.default.createDirectory(
      at: previous.appending(path: "FlowcyDraw"), withIntermediateDirectories: true)
    #expect(DrawingStorage.mainAppSupport(library: library, sandboxed: false).path == previous.path)
    try FileManager.default.createDirectory(
      at: direct.appending(path: "FlowcyDraw"), withIntermediateDirectories: true)
    #expect(DrawingStorage.mainAppSupport(library: library, sandboxed: false).path == direct.path)
    #expect(DrawingStorage.mainAppSupport(library: container, sandboxed: true).path == previous.path)
  }

  @MainActor @Test func groupedLocalModels() async throws {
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

    let request = try await local.request("Draw a process", draft: Draft(), supportsTools: false)
    #expect(request.model == "shared" && request.fastMode == true && request.effort == "high")
    #expect(request.allowedTools == [] && request.permissions is DenyAllPermissions)
    #expect(request.localTools.isEmpty && request.toolServer == nil)
    #expect(request.prompt == "Draw a process")

    let claude = LocalAgents.Group(
      id: .claudeCode, name: "Claude Code", models: [.init(id: "shared", displayName: "Claude")],
      fallbackLevels: [])
    local.updateGroups([codex, claude, other])
    local.select(claude, model: "shared")
    #expect(local.modelName == "Claude" && local.fast == nil && local.effort == nil)
    let another = try await local.request("Another", draft: Draft(), supportsTools: false)
    #expect(another.threadID != request.threadID)
    local.updateGroups([codex, other])
    #expect(local.clientID == .claudeCode && !local.ready)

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

  @MainActor @Test func localToolsAreScopedToTheDrawingTurn() async throws {
    let draft = Draft()
    let request = try await LocalAgents().request("Rename both steps", draft: draft, supportsTools: true)
    let names = [
      "add_shape", "add_text", "connect_elements", "create_elements", "create_style", "export_drawing", "insert_image",
      "rename_selected", "save_style_preset", "update_graph", "update_selection",
    ]
    #expect(request.allowedTools?.sorted() == names)
    #expect(request.localTools.map(\.name).sorted() == names)
    #expect(request.toolServer?.name == LocalToolServer.serverName)

    func permission(_ name: String, thread: AgentThreadID) async -> PermissionDecision {
      await request.permissions.resolve(
        PermissionRequest(id: "test", toolName: name, toolInput: [:], mode: .default, threadID: thread))
    }
    let scoped = MCPToolName.prefixed("rename_selected", server: LocalToolServer.serverName)
    #expect(await permission(scoped, thread: request.threadID) == .allow)
    #expect(await permission(scoped, thread: AgentThreadID()) == .deny)
    for name in [
      "Bash", "rename_selected", "mcp__other__rename_selected",
      MCPToolName.prefixed("Write", server: LocalToolServer.serverName),
    ] {
      #expect(await permission(name, thread: request.threadID) == .deny)
    }

    let rename = try #require(request.localTools.first { $0.name == "rename_selected" })
    let result = await rename.call(
      .object(["labels": .array([.string("Begin"), .string("End")])]), context: request.toolContext)
    #expect(!result.isError)
    let agent = ScriptedAgent(events: [.textDelta("Updated both."), .turnEnded(TurnResult())])
    let reply = try await LocalAgents.run(agent, request, draft: draft)
    #expect(reply == DrawingReply(text: "Updated both.", action: .rename(["Begin", "End"])))
  }

  @Test func localChatTurns() async throws {
    let request = AgentSendRequest(
      threadID: AgentThreadID(), prompt: "Test", workingDirectory: .temporaryDirectory)
    let parts: [AgentEvent] = [
      .thinkingDelta("ignore"), .textDelta("[\"A\","), .textDelta("\"B\"]"),
    ]
    let complete = ScriptedAgent(events: parts + [.turnEnded(TurnResult())])
    let reply = try await LocalAgents.run(complete, request, draft: Draft())
    #expect(reply == DrawingReply(text: #"["A","B"]"#, action: nil))
    for end: [AgentEvent] in [[], [.turnEnded(TurnResult(isError: true))], [.failed(.cancelled)]] {
      let draft = Draft()
      try await draft.stage(["A", "B"])
      await #expect(throws: (any Error).self) {
        try await LocalAgents.run(ScriptedAgent(events: parts + end), request, draft: draft)
      }
    }
    let task = Task {
      try await LocalAgents.run(ScriptedAgent(events: parts, hangs: true), request, draft: Draft())
    }
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
  }

  @MainActor @Test func localToolErrorsStayInHistoryAndLetAgentAskQuestion() async throws {
    let runner = DrawingToolRunner(commit: { _ in
      throw AgentEditFailure("Select the elements to change and try again.")
    })
    let request = try await LocalAgents().request(
      "Make it red", runner: runner, supportsTools: true)
    let update = try #require(request.localTools.first { $0.name == "update_selection" })
    let result = await update.call(
      .object(["strokeColor": .string("#ff0000")]), context: request.toolContext)
    #expect(result.isError)
    #expect(result.content.contains("Select the elements to change and try again."))

    let agent = ScriptedAgent(events: [
      .textDelta("Could you select the shapes you want me to make red?"),
      .turnEnded(TurnResult()),
    ])
    let turn = try await LocalAgents.run(agent, request, runner: runner)
    #expect(turn.text == "Could you select the shapes you want me to make red?")
    #expect(turn.steps.count == 1)
    #expect(turn.steps[0].name == "update_selection")
    #expect(turn.steps[0].isError)
    #expect(turn.steps[0].result == "Select the elements to change and try again.")
  }
#endif

@Test func exportToolParsesSupportedFormatsOnly() throws {
  for format in DrawingExportFormat.allCases {
    let action = try DrawingAction.tool(
      "export_drawing", arguments: Data(#"{"format":"\#(format.rawValue)"}"#.utf8))
    #expect(action == .export(format))
  }
  #expect(throws: DrawingError.self) {
    try DrawingAction.tool("export_drawing", arguments: Data(#"{"format":"gif"}"#.utf8))
  }
  #expect(throws: DrawingError.self) {
    try DrawingAction.tool("export_drawing", arguments: Data("{}".utf8))
  }
}

@MainActor @Test func flowcyMessagesCarryEarlierTurns() {
  let history: [AgentMessage] = [
    .text("add a text", role: .user), .text("What text would you like to add?", role: .assistant),
  ]
  let messages = DrawingChat.flowcyMessages("hello", history: history, selected: ["Start"])
  #expect(messages.map { $0.fields["role"]?.text } == ["system", "user", "assistant", "user"])
  #expect(messages.last?.fields["content"]?.text == "hello")
  #expect(messages[1].fields["content"]?.text == "add a text")
  #expect(messages.first?.fields["content"]?.text.contains("1. Start") == true)
}

@Test func agentContextKeepsRecentTurnsAndSelection() {
  let history = (1...10).map { AgentMessage.text("turn \($0)", role: $0.isMultiple(of: 2) ? .assistant : .user) }
  let context = DrawingAction.context(history: history, selected: [], limit: 4)
  #expect(!context.contains("turn 6") && context.contains("User: turn 7"))
  #expect(context.contains("Assistant: turn 10") && context.contains("No labels are selected."))
}

@MainActor @Test func drawingChatRemembersLastPickedModel() async throws {
  let name = "flowcydraw-" + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: name))
  defer { defaults.removePersistentDomain(forName: name) }

  let first = DrawingChat(preferences: defaults)
  #expect(first.source == .foundation)
  first.catalog = ["fast", "smart"]
  first.choose(flowcy: "smart")
  #if os(macOS)
    first.local.effort = "high"
    first.local.fast = true
    first.remember()
  #endif

  let next = DrawingChat(preferences: defaults)
  #expect(next.source == .flowcy)
  #expect(next.flowcyModel == "smart")
  #if os(macOS)
    #expect(next.local.effort == "high" && next.local.fast == true)
  #endif
  // An offline catalog keeps the pick, and it comes back with the catalog.
  await next.refresh(usage: { [] }, models: { throw URLError(.cannotConnectToHost) })
  #expect(next.flowcyModel.isEmpty)
  await next.refresh(usage: { [] }, models: { ["fast", "smart"] })
  #expect(next.flowcyModel == "smart")
  next.choose(.foundation)
  #expect(DrawingChat(preferences: defaults).source == .foundation)
  #expect(DrawingChat(preferences: defaults).flowcyModel == "smart")
}

#if os(macOS)
  @MainActor @Test func sandboxIgnoresSavedCLIProvider() throws {
    let name = "flowcydraw-" + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    AgentPreference(source: "local", flowcyModel: "smart").save(to: defaults)

    let chat = DrawingChat(preferences: defaults)
    #expect(!LocalAgentSettings.isAvailable)
    #expect(chat.source == .foundation)
    #expect(chat.flowcyModel == "smart")
    #expect(AgentPreference.load(from: defaults)?.source == "local")
  }
#endif

@MainActor @Test func chatTranscriptKeepsToolSteps() throws {
  let step = DrawingAction.diagram(["Plan", "Ship"]).step(result: "Plan → Ship")
  let messages = [
    AgentMessage.text("Plan a launch", role: .user),
    AgentMessage(role: .assistant, blocks: [.toolCall(step), .text(id: UUID(), "Added 2 steps.")]),
    AgentMessage.text("ignored", role: .system),
  ]
  let data = try JSONEncoder().encode(ChatTranscript(messages))
  let restored = try JSONDecoder().decode(ChatTranscript.self, from: data).messages
  #expect(restored.map(\.role) == [.user, .assistant])
  #expect(restored.map(\.plainText) == ["Plan a launch", "Added 2 steps."])
  let call = try #require(restored.last?.toolCalls.first)
  #expect(call.name == "create_elements" && call.result == "Plan → Ship" && !call.isError)
  #expect(call.input["labels"] == .array([.string("Plan"), .string("Ship")]))

  let failedStep = AgentToolCall(
    id: "err-1", name: "update_selection", input: ["strokeColor": .string("#ff0000")],
    result: "Select the elements to change and try again.", isError: true, hasCompleteInput: true)
  let errorTurn = [
    AgentMessage.text("Make it red", role: .user),
    AgentMessage(
      role: .assistant,
      blocks: [.toolCall(failedStep), .text(id: UUID(), "Which shapes should I update?")]),
  ]
  let encoded = try JSONEncoder().encode(ChatTranscript(errorTurn))
  let decoded = try JSONDecoder().decode(ChatTranscript.self, from: encoded).messages
  let restoredError = try #require(decoded.last?.toolCalls.first)
  #expect(restoredError.name == "update_selection")
  #expect(restoredError.isError)
  #expect(restoredError.result == "Select the elements to change and try again.")
  let followUp = DrawingChat.flowcyMessages("These two", history: decoded, selected: ["A", "B"])
  #expect(
    followUp[2].fields["content"]?.text.contains(
      "[update_selection error: Select the elements to change and try again.]") == true)
  #expect(followUp[2].fields["content"]?.text.contains("Which shapes should I update?") == true)
}

@Test func libraryKeepsChatPerProject() async throws {
  let lib = try Library(root: try directory())
  let a = try await lib.create("A")
  let b = try await lib.create("B")
  try await lib.saveChat(a.id, Data("a".utf8))
  try await lib.saveChat(b.id, Data("b".utf8))
  #expect(try await lib.chat(a.id) == Data("a".utf8))
  try await lib.saveChat(a.id, nil)
  #expect(try await lib.chat(a.id) == nil)
  try await lib.forget(b.id)
  #expect(try await lib.chat(b.id) == nil)
}
