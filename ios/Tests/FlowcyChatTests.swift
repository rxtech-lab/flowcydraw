import DrawingCore
import Foundation
import RxAgentSDK
import Testing

@testable import DrawingAgent

@Test func flowcyChatAllowsOptionalToolsAndPreservesHistory() throws {
  let messages: [Value] = [
    .object(["role": .string("system"), "content": .string("Help with drawing.")]),
    .object(["role": .string("user"), "content": .string("Can we make a flowchart?")]),
    .object(["role": .string("assistant"), "content": .string("Which steps?")]),
    .object(["role": .string("user"), "content": .string("Start and finish.")]),
  ]
  let body = FlowcyChat.request(model: "test", messages: messages)
  #expect(body["model"] == .string("test"))
  #expect(body["messages"] == .array(messages))
  #expect(body["stream"] == .flag(false))
  #expect(body["tool_choice"] == .string("auto"))
  let tools = try #require(body["tools"]?.items)
  #expect(
    tools.compactMap { $0.fields["function"]?.fields["name"]?.text }.sorted()
      == [
        "add_shape", "add_text", "connect_elements", "create_elements", "create_style", "export_drawing", "insert_image",
        "rename_selected", "save_style_preset", "update_graph", "update_selection",
      ])
}

private func completion(
  _ content: Value, calls: Value? = nil, finish: String = "stop", role: String = "assistant"
) -> Value {
  var message: [String: Value] = ["role": .string(role), "content": content]
  message["tool_calls"] = calls
  return .object([
    "choices": .array([
      .object(["finish_reason": .string(finish), "message": .object(message)])
    ])
  ])
}

private func call(
  _ name: String = "create_elements", arguments: String = #"{"labels":[" Start ","End"]}"#,
  id: String = "call_1", type: String = "function"
) -> Value {
  .object([
    "id": .string(id), "type": .string(type),
    "function": .object(["name": .string(name), "arguments": .string(arguments)]),
  ])
}

@Test func flowcyTextNeverChangesDrawing() throws {
  for text in ["What should the last step be?", #"["A","B"]"#, #"{"labels":["A","B"]}"#] {
    let reply = try FlowcyChat.reply(completion(.string("  " + text + "\n")))
    #expect(reply == DrawingReply(text: text, action: nil))
  }
}

@Test func flowcySupportsToolOnlyAndCombinedReplies() throws {
  let create = completion(.null, calls: .array([call()]), finish: "tool_calls")
  #expect(
    try FlowcyChat.reply(create) == DrawingReply(text: "", action: .diagram(["Start", "End"])))
  let edit = completion(
    .string(" Renamed. "), calls: .array([call("rename_selected")]), finish: "tool_calls")
  #expect(
    try FlowcyChat.reply(edit) == DrawingReply(text: "Renamed.", action: .rename(["Start", "End"])))
  let style = DrawingStyle()
  let save = call("save_style_preset", arguments: String(decoding: try style.data(), as: UTF8.self))
  #expect(
    try FlowcyChat.reply(completion(.null, calls: .array([save]), finish: "tool_calls")).action
      == .saveStyle(style))
}

@Test func flowcyRejectsIncompleteOrConflictingReplies() {
  for response: Value in [
    .null, completion(.null), completion(.string("  ")), completion(.string("Hello"), role: "user"),
    completion(.string("Done"), finish: "tool_calls"),
    completion(.string("Done"), calls: .array([call()]), finish: "length"),
    completion(.string("Done"), calls: .array([call()]), finish: "content_filter"),
    completion(.string("Done"), calls: .array([call(), call("rename_selected", id: "call_2")])),
    completion(.string("Done"), calls: .object([:])),
    completion(.number(1), calls: .array([call()])),
  ] {
    #expect(throws: DrawingError.invalid) { try FlowcyChat.reply(response) }
  }
  for invalid in [
    call("unknown"), call(id: " "), call(type: "command"), call(arguments: "{"),
    call(arguments: #"{"labels":["A",2]}"#), call(arguments: #"{"labels":[" "]}"#),
    call(arguments: #"{"labels":["A"],"unexpected":true}"#),
  ] {
    let response = completion(.string("Done"), calls: .array([invalid]), finish: "tool_calls")
    #expect(throws: DrawingError.invalid) { try FlowcyChat.reply(response) }
  }
}

@Test func flowcyParsesElementAndImageTools() throws {
  let textCall = call(
    "add_text",
    arguments: ##"{"text":"Project plan","color":"#1971c2","fontSize":36,"fontFamily":2}"##)
  #expect(
    try FlowcyChat.reply(completion(.null, calls: .array([textCall]), finish: "tool_calls")).action
      == .add(NewElement(kind: .text, text: "Project plan", strokeColor: "#1971c2", fontSize: 36, fontFamily: 2)))

  let circleCall = call(
    "add_shape",
    arguments: ##"{"shape":"circle","label":"Start","strokeColor":"#1971c2","backgroundColor":"#a5d8ff","strokeWidth":3,"strokeStyle":"dashed","width":160}"##)
  #expect(
    try FlowcyChat.reply(completion(.null, calls: .array([circleCall]), finish: "tool_calls")).action
      == .add(NewElement(
        kind: .circle, text: "Start", strokeColor: "#1971c2", backgroundColor: "#a5d8ff",
        strokeWidth: 3, strokeStyle: "dashed", width: 160)))

  let updateCall = call(
    "update_selection",
    arguments: ##"{"strokeColor":"#e03131","backgroundColor":"#ffc9c9","textColor":"#1e1e1e","strokeWidth":4,"strokeStyle":"dotted","fontSize":28,"fontFamily":3,"scale":1.5,"width":220,"height":180}"##)
  #expect(
    try FlowcyChat.reply(completion(.null, calls: .array([updateCall]), finish: "tool_calls")).action
      == .change(ElementChanges(
        strokeColor: "#e03131", backgroundColor: "#ffc9c9", textColor: "#1e1e1e",
        strokeWidth: 4, strokeStyle: "dotted", fontSize: 28, fontFamily: 3,
        scale: 1.5, width: 220, height: 180)))

  let imageCall = call("insert_image", arguments: #"{"index":2,"width":320}"#)
  #expect(
    try FlowcyChat.reply(completion(.null, calls: .array([imageCall]), finish: "tool_calls")).action
      == .image(index: 2, width: 320))

  for bad in [
    call("add_text", arguments: #"{"text":"  "}"#),
    call("add_shape", arguments: #"{"shape":"text"}"#),
    call("update_selection", arguments: #"{}"#),
    call("insert_image", arguments: #"{"index":5}"#),
  ] {
    #expect(throws: DrawingError.invalid) {
      try FlowcyChat.reply(completion(.null, calls: .array([bad]), finish: "tool_calls"))
    }
  }
}

@MainActor @Test func flowcyToolErrorStaysInHistoryAndLetsAgentAskQuestion() async throws {
  let requests = Locked<[([String: Value])]>([])
  let replies = Locked<[Value]>([
    completion(
      .null,
      calls: .array([call("update_selection", arguments: ##"{"strokeColor":"#ff0000"}"##, id: "c1")]),
      finish: "tool_calls"),
    completion(.string("Nothing is selected. Which shapes would you like me to color red?")),
  ])
  var liveSteps = [AgentToolCall]()
  let runner = DrawingToolRunner(
    commit: { _ in
      throw AgentEditFailure("Select the elements to change and try again.")
    },
    onStep: { step in liveSteps.append(step) }
  )
  let initial: [Value] = [.object(["role": .string("user"), "content": .string("Make it red")])]
  let turn = try await FlowcyChat.run(model: "test", messages: initial, runner: runner) { body in
    requests.withLock { $0.append(body) }
    return replies.withLock { $0.removeFirst() }
  }

  #expect(turn.text == "Nothing is selected. Which shapes would you like me to color red?")
  #expect(turn.steps.count == 1)
  let step = try #require(turn.steps.first)
  #expect(step.id == "c1")
  #expect(step.name == "update_selection")
  #expect(step.isError)
  #expect(step.result == "Select the elements to change and try again.")
  #expect(liveSteps == turn.steps)

  let sent = requests.withLock { $0 }
  #expect(sent.count == 2)
  let secondMessages = try #require(sent[1]["messages"]?.items)
  let toolMessage = try #require(secondMessages.last?.fields)
  #expect(toolMessage["role"] == .string("tool"))
  #expect(toolMessage["tool_call_id"] == .string("c1"))
  #expect(toolMessage["content"] == .string("Error: Select the elements to change and try again."))
}

@MainActor @Test func flowcyRepeatedToolErrorsPauseToolsSoAgentAsksQuestion() async throws {
  let requests = Locked<[[String: Value]]>([])
  let replies = Locked<[Value]>([
    completion(
      .null,
      calls: .array([call("export_drawing", arguments: #"{"format":"gif"}"#, id: "c1")]),
      finish: "tool_calls"),
    completion(
      .null,
      calls: .array([call("export_drawing", arguments: #"{"format":"png"}"#, id: "c2")]),
      finish: "tool_calls"),
    completion(.string("What would you like to draw before exporting?")),
  ])
  let runner = DrawingToolRunner(commit: { _ in
    throw AgentEditFailure("Add something to the drawing first.")
  })
  let initial: [Value] = [.object(["role": .string("user"), "content": .string("Export")])]
  let turn = try await FlowcyChat.run(model: "test", messages: initial, runner: runner) { body in
    requests.withLock { $0.append(body) }
    return replies.withLock { $0.removeFirst() }
  }

  #expect(turn.text == "What would you like to draw before exporting?")
  #expect(turn.steps.count == 2)
  #expect(turn.steps.map(\.isError) == [true, true])
  #expect(turn.steps[1].result == "Add something to the drawing first.")
  let sent = requests.withLock { $0 }
  #expect(sent.count == 3)
  #expect(sent[2]["tool_choice"] == .string("none"))
}

@Test func drawingToolRunnerRecordsErrorsWithoutBlockingFollowUp() async throws {
  let runner = DrawingToolRunner(commit: { action in
    switch action {
    case .change:
      throw AgentEditFailure("Select the elements to change and try again.")
    case .diagram(let labels):
      return labels.joined(separator: " → ")
    default:
      return "Done"
    }
  })

  let failed = try await runner.execute(
    name: "update_selection", arguments: Data(##"{"strokeColor":"#ff0000"}"##.utf8))
  #expect(failed == .error("Select the elements to change and try again."))

  let succeeded = try await runner.execute(
    name: "create_elements", arguments: Data(#"{"labels":["A","B"]}"#.utf8))
  #expect(succeeded == .text("A → B"))

  let duplicate = try await runner.execute(
    name: "create_elements", arguments: Data(#"{"labels":["C","D"]}"#.utf8))
  #expect(duplicate.isError)

  let steps = await runner.steps
  #expect(steps.count == 3)
  #expect(steps[0].isError && steps[0].name == "update_selection")
  #expect(!steps[1].isError && steps[1].name == "create_elements" && steps[1].result == "A → B")
  #expect(steps[2].isError && steps[2].name == "create_elements")
}

private final class Locked<T>: @unchecked Sendable {
  private let lock = NSLock()
  private var value: T
  init(_ value: T) { self.value = value }
  func withLock<R>(_ body: (inout T) -> R) -> R {
    lock.lock()
    defer { lock.unlock() }
    return body(&value)
  }
}

@MainActor @Test func drawingProvidersUseWebToolContract() async throws {
  let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().appending(path: "web/lib/agent/drawing-tools.json")
  let web = try JSONDecoder().decode(Value.self, from: Data(contentsOf: url)).fields
  #expect(FlowcyChat.request(model: "test", messages: [])["tools"] == web["tools"])
  #expect(DrawingAction.instructions == web["instructions"]?.text)
  let runner = DrawingToolRunner { action in
    #expect(action == .connect(.all))
    return "Connected nodes"
  }
  for tool in DrawingAction.tools {
    let apple = try FoundationDrawingTool(tool, runner: runner)
    #expect(apple.name == tool.fields["function"]?.fields["name"]?.text)
  }
  #if os(macOS)
    let request = try await LocalAgents().request("connect all", runner: runner, supportsTools: true)
    #expect(request.localTools.count == DrawingAction.tools.count)
    for (tool, spec) in zip(request.localTools, DrawingAction.tools) {
      let function = try #require(spec.fields["function"]?.fields)
      #expect(tool.name == function["name"]?.text)
      #expect(tool.description == function["description"]?.text)
      let parameters = try JSONDecoder().decode(Value.self, from: JSONEncoder().encode(tool.inputSchema))
      #expect(parameters == function["parameters"])
    }
    let connect = try #require(request.localTools.first { $0.name == "connect_elements" })
    let result = await connect.call(.object(["target": .string("all")]), context: request.toolContext)
    #expect(!result.isError)
    #expect(await runner.steps.first?.name == "connect_elements")
  #endif
}

@Test func graphToolArguments() throws {
  let action = try DrawingAction.tool("connect_elements", arguments: Data(#"{"target":"all"}"#.utf8))
  #expect(action == .connect(.all))
  let fan = try DrawingAction.tool("connect_elements", arguments: Data(
    #"{"target":"labels","connections":[{"from":"world","to":"hello","allTo":true}]}"#.utf8))
  #expect(fan == .connect(.labels([NodeLink(from: "world", to: "hello", allTo: true)])))
  let edit = try DrawingAction.tool("update_graph", arguments: Data(
    #"{"target":"last_diagram","edits":[{"index":1,"label":"Draft"}]}"#.utf8))
  #expect(edit == .updateGraph(.lastDiagram, [NodeEdit(index: 1, label: "Draft")]))
  for invalid in [
    #"{"target":"labels"}"#, #"{"target":"all","connections":[{"from":"A","to":"B"}]}"#,
    #"{"target":"labels","connections":[{"from":" ","to":"B"}]}"#, #"{"target":"other"}"#,
  ] {
    #expect(throws: DrawingError.invalid) {
      try DrawingAction.tool("connect_elements", arguments: Data(invalid.utf8))
    }
  }
}

@Test func flowcyStylesUseWebPrepareAndSaveCalls() async throws {
  var fields = try JSONDecoder().decode([String: Value].self, from: DrawingStyle().data())
  fields["name"] = nil
  fields["version"] = nil
  let args = String(decoding: try JSONEncoder().encode(fields), as: UTF8.self)
  let prepare = call("create_style", arguments: args)
  let save = call("save_style_preset", arguments: #"{"name":"Lagoon"}"#, id: "call_2")
  for batches in [[[prepare, save]], [[prepare], [save]]] {
    let replies = Locked(batches.map { completion(.null, calls: .array($0), finish: "tool_calls") })
    let runner = DrawingToolRunner { action in
      #expect(action == .saveStyle(DrawingStyle()))
      return "Saved"
    }
    let turn = try await FlowcyChat.run(model: "test", messages: [], runner: runner) { _ in
      replies.withLock { $0.isEmpty ? .null : $0.removeFirst() }
    }
    #expect(turn.steps.map(\.name) == ["create_style", "save_style_preset"])
    #expect(turn.text == "Saved")
  }
}
