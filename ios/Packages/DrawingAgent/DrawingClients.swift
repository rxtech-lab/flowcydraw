import DrawingCore
import Foundation
import FoundationModels
import RxAgentSDK

public enum DrawingEdit: Sendable, Equatable {
  case insert([String]), rename([String])
  /// Plain text, a shape or a line.
  case add(NewElement)
  case connect(ConnectionTarget)
  case updateGraph(GraphTarget, [NodeEdit])
  /// Colors, lines, fonts or size of the selection.
  case change(ElementChanges)
  /// An image the user attached in the chat.
  case image(Data, mimeType: String, width: Double?)
}

struct DrawingReply: Sendable, Equatable {
  let text: String
  let action: DrawingAction?
}

struct DrawingTurn: Sendable, Equatable {
  let text: String
  let steps: [AgentToolCall]
}

/// Runs drawing tool calls during one turn. At most one drawing edit can commit
/// per turn, while failed calls are recorded as error steps and reported back
/// to the model so it can ask a clarifying question.
actor DrawingToolRunner {
  private let commit: @MainActor @Sendable (DrawingAction) throws -> String
  private let onStep: @MainActor @Sendable (AgentToolCall) -> Void
  private var committed = false
  private var preparedStyle: DrawingStyle?
  private(set) var steps = [AgentToolCall]()
  private(set) var lastSuccessSummary: String?

  init(
    commit: @escaping @MainActor @Sendable (DrawingAction) throws -> String,
    onStep: @escaping @MainActor @Sendable (AgentToolCall) -> Void = { _ in }
  ) {
    self.commit = commit
    self.onStep = onStep
  }

  static func message(for error: any Error, tool: String) -> String {
    if let drawing = error as? DrawingError, drawing == .invalid {
      return String(localized: "Invalid arguments for \(tool).")
    }
    if error is DrawingStyle.Failure {
      return String(localized: "Invalid style parameters.")
    }
    let text = (error as? AgentError)?.description ?? error.localizedDescription
    return text.isEmpty ? String(localized: "Tool call failed.") : text
  }

  private func record(_ step: AgentToolCall) async {
    steps.append(step)
    await MainActor.run { onStep(step) }
  }

  func recordError(
    id: String = UUID().uuidString, name: String, input: [String: JSONValue] = [:], message: String
  ) async -> AgentToolResult {
    await record(
      AgentToolCall(
        id: id, name: name, input: input, result: message, isError: true, hasCompleteInput: true))
    return .error(message)
  }

  func execute(
    id: String = UUID().uuidString, name: String, arguments: Data,
    input: [String: JSONValue]? = nil
  ) async throws -> AgentToolResult {
    try Task.checkCancellation()
    let parsedInput =
      input ?? ((try? JSONDecoder().decode([String: JSONValue].self, from: arguments)) ?? [:])
    if committed {
      return await recordError(
        id: id, name: name, input: parsedInput,
        message: String(localized: "A drawing change was already applied in this turn."))
    }
    do {
      let prepared = preparedStyle
      preparedStyle = nil
      if name == "create_style", prepared == nil {
        preparedStyle = try DrawingAction.prepareStyle(arguments)
        let message = String(localized: "Style prepared. Call save_style_preset now.")
        await record(AgentToolCall(id: id, name: name, input: parsedInput, result: message, hasCompleteInput: true))
        return .text(message)
      }
      let action = try DrawingAction.tool(name, arguments: arguments, prepared: prepared)
      let summary = try await MainActor.run {
        try Task.checkCancellation()
        return try commit(action)
      }
      committed = true
      lastSuccessSummary = summary
      await record(action.step(id: id, result: summary))
      return .text(summary)
    } catch {
      if error is CancellationError || Task.isCancelled { throw CancellationError() }
      return await recordError(
        id: id, name: name, input: parsedInput, message: Self.message(for: error, tool: name))
    }
  }

  var hasPreparedStyle: Bool { preparedStyle != nil }
}

/// File formats the agent can export the whole drawing as.
public enum DrawingExportFormat: String, CaseIterable, Sendable {
  case excalidraw, png, svg, pdf
}

public enum DrawingAction: Sendable, Equatable {
  case diagram([String])
  case rename([String])
  case saveStyle(DrawingStyle)
  case export(DrawingExportFormat)
  case add(NewElement)
  case connect(ConnectionTarget)
  case updateGraph(GraphTarget, [NodeEdit])
  case change(ElementChanges)
  /// The 1-based attachment of the latest message to place on the canvas.
  case image(index: Int, width: Double?)

  public static func validatedLabels(_ values: [String]) throws -> [String] {
    guard (1...12).contains(values.count) else { throw DrawingError.invalid }
    let labels = values.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    guard labels.allSatisfy({ !$0.isEmpty && $0.count <= 40 }) else { throw DrawingError.invalid }
    return labels
  }
}

actor Draft {
  private enum State {
    case idle, style(DrawingStyle), ready(DrawingAction), invalid
  }
  private var state = State.idle

  // A failed or conflicting tool call must invalidate the entire turn, even if
  // the model recovers and generates a successful-sounding response.
  private func takeState() -> State {
    defer { state = .invalid }
    return state
  }

  func create(_ value: DrawingStyle) throws {
    guard case .idle = takeState(), value.valid else { throw DrawingStyle.Failure.invalid }
    state = .style(value)
  }
  func save(_ name: String) throws {
    guard case .style(var value) = takeState() else { throw DrawingStyle.Failure.invalid }
    value.name = name
    guard value.valid else { throw DrawingStyle.Failure.invalid }
    state = .ready(.saveStyle(value))
  }
  func stage(_ values: [String]) throws {
    guard case .idle = takeState() else { throw DrawingError.invalid }
    state = .ready(.diagram(try DrawingAction.validatedLabels(values)))
  }
  func rename(_ values: [String]) throws {
    guard case .idle = takeState() else { throw DrawingError.invalid }
    state = .ready(.rename(try DrawingAction.validatedLabels(values)))
  }
  func export(_ format: String) throws {
    guard case .idle = takeState(), let format = DrawingExportFormat(rawValue: format) else {
      throw DrawingError.invalid
    }
    state = .ready(.export(format))
  }
  func stage(_ action: DrawingAction) throws {
    guard case .idle = takeState() else { throw DrawingError.invalid }
    state = .ready(action)
  }
  func stageTool(_ name: String, arguments: Data) throws {
    switch takeState() {
    case .idle where name == "create_style":
      state = .style(try DrawingAction.prepareStyle(arguments))
    case .style(let style):
      state = .ready(try DrawingAction.tool(name, arguments: arguments, prepared: style))
    case .idle:
      state = .ready(try DrawingAction.tool(name, arguments: arguments))
    default: throw DrawingError.invalid
    }
  }
  func action() throws -> DrawingAction? {
    switch state {
    case .idle: return nil
    case .ready(let action): return action
    case .style, .invalid: throw DrawingError.invalid
    }
  }
  func reply(_ answer: String) throws -> DrawingReply {
    let text = answer.trimmingCharacters(in: .whitespacesAndNewlines)
    let action = try action()
    guard !text.isEmpty || action != nil else { throw DrawingError.invalid }
    return DrawingReply(text: text, action: action)
  }
}

private func foundationToolResponse(_ result: AgentToolResult) -> String {
  switch result {
  case .text(let summary):
    return "Done: \(summary). Reply briefly to the user without calling more tools."
  case .error(let message):
    return "Error: \(message) Do not claim the change succeeded. Ask the user a clarifying question or explain what they need to do."
  }
}

/// Adapt the shared JSON tool schema to Apple Intelligence's native grammar.
/// DrawingAction validates the same arguments for every provider.
struct FoundationDrawingTool: FoundationModels.Tool {
  let runner: DrawingToolRunner
  let name: String
  let description: String
  let parameters: GenerationSchema

  init(_ tool: Value, runner: DrawingToolRunner) throws {
    let function = tool.fields["function"]?.fields ?? [:]
    guard let name = function["name"]?.text, let description = function["description"]?.text,
      let schema = function["parameters"] else { throw DrawingError.invalid }
    self.runner = runner
    self.name = name
    self.description = description
    parameters = try GenerationSchema(root: Self.schema(schema, name: name), dependencies: [])
  }

  private static func schema(_ value: Value, name: String) throws -> DynamicGenerationSchema {
    let fields = value.fields
    switch fields["type"]?.text {
    case "object":
      let required = Set(fields["required"]?.items.map(\.text) ?? [])
      let properties = fields["properties"]?.fields ?? [:]
      let keys = properties.keys.sorted { a, b in
        required.contains(a) == required.contains(b) ? a < b : required.contains(a)
      }
      return try .init(name: name, properties: keys.map { key in
        let property = properties[key]!
        return .init(name: key, description: property.fields["description"]?.text,
          schema: try schema(property, name: name + "_" + key), isOptional: !required.contains(key))
      })
    case "array":
      guard let items = fields["items"] else { throw DrawingError.invalid }
      return try .init(arrayOf: schema(items, name: name + "_item"),
        minimumElements: fields["minItems"]?.num.map(Int.init),
        maximumElements: fields["maxItems"]?.num.map(Int.init))
    case "string":
      if let choices = fields["enum"]?.items { return .init(name: name, anyOf: choices.map(\.text)) }
      return .init(type: String.self)
    case "boolean": return .init(type: Bool.self)
    case "integer":
      if let min = fields["minimum"]?.num, let max = fields["maximum"]?.num {
        return .init(type: Int.self, guides: [.range(Int(min)...Int(max))])
      }
      return .init(type: Int.self)
    case "number": return .init(type: Double.self)
    default: throw DrawingError.invalid
    }
  }

  func call(arguments: GeneratedContent) async throws -> String {
    let result = try await runner.execute(name: name, arguments: Data(arguments.jsonString.utf8))
    if name == "create_style", case .text(let message) = result { return message }
    return foundationToolResponse(result)
  }
}
private actor Turns {
  var tasks: [UUID: Task<Void, Never>] = [:]
  func start(_ id: UUID, task: Task<Void, Never>) { tasks[id] = task }
  func stop(_ id: UUID) { tasks.removeValue(forKey: id)?.cancel() }
}
public struct DrawingFoundationModelsClient: AgentClient {
  public let id = AgentClientID.foundationModels
  public let displayName = "Apple Intelligence"
  public var provider: AgentProvider { .foundationModels }
  public var capabilities: AgentCapabilities { .foundationModelsDefaults }
  private let turns = Turns()
  private let commit: @MainActor @Sendable (DrawingAction) throws -> String
  public init(commit: @escaping @MainActor @Sendable (DrawingAction) throws -> String) {
    self.commit = commit
  }
  public func isAvailable() async -> Bool { SystemLanguageModel.default.availability == .available }
  func run(_ prompt: String, context: String = "", runner: DrawingToolRunner) async throws -> DrawingTurn {
    try Task.checkCancellation()
    let session = LanguageModelSession(
      tools: try DrawingAction.tools.map { try FoundationDrawingTool($0, runner: runner) },
      instructions: DrawingAction.instructions + (context.isEmpty ? "" : "\n\n" + context)
    )
    let response = try await session.respond(to: Prompt(prompt))
    try Task.checkCancellation()
    let text = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
    let steps = await runner.steps
    let summary = await runner.lastSuccessSummary ?? ""
    let finalText = text.isEmpty ? summary : text
    guard !finalText.isEmpty || !steps.isEmpty else { throw DrawingError.invalid }
    return DrawingTurn(text: finalText, steps: steps)
  }
  public func draw(_ prompt: String, context: String = "") async throws -> String {
    try await run(prompt, context: context, runner: DrawingToolRunner(commit: commit)).text
  }
  public func send(_ request: AgentSendRequest) -> AsyncStream<AgentEvent> {
    AsyncStream { out in
      let task = Task {
        out.yield(.turnStarted(turnID: request.turnID))
        do {
          let answer = try await draw(request.prompt)
          out.yield(.messageStarted(role: .assistant, id: nil))
          out.yield(.blockStarted(.text))
          out.yield(.textDelta(answer))
          out.yield(.blockEnded(.text))
          out.yield(.messageEnded(id: nil, usage: nil))
          out.yield(.turnEnded(TurnResult(nativeSessionID: request.threadID.rawValue.uuidString)))
        } catch { out.yield(.failed(.agentReported(error.localizedDescription))) }
        out.finish()
        await turns.stop(request.turnID)
      }
      Task { await turns.start(request.turnID, task: task) }
      out.onTermination = { _ in task.cancel() }
    }
  }
  public func cancel(turn: UUID) async { await turns.stop(turn) }
  public func endSession(thread: AgentThreadID) async {}
}

public struct Meter: Decodable, Identifiable, Sendable {
  public var key: String, used: Double, limit: Double?, resetsAt: String?
  public var id: String { key }
  public var fraction: Double {
    guard let limit else { return 0 }
    return limit <= 0 ? 1 : min(1, used / limit)
  }
}
