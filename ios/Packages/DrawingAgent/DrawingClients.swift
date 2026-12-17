import DrawingCollaboration
import DrawingCore
import Foundation
import FoundationModels
import RxAgentSDK
import SwiftUI

public enum DrawingAction: Sendable, Equatable {
  case diagram([String])
  case saveStyle(DrawingStyle)
}

actor Draft {
  private var style: DrawingStyle?
  private var saved: DrawingStyle?
  func create(_ value: DrawingStyle) throws {
    guard value.valid else { throw DrawingStyle.Failure.invalid }
    style = value
  }
  func save(_ name: String) throws {
    guard var value = style else { throw DrawingStyle.Failure.invalid }
    value.name = name
    guard value.valid else { throw DrawingStyle.Failure.invalid }
    saved = value
  }
  func action() throws -> DrawingAction {
    if let saved, steps.isEmpty { return .saveStyle(saved) }
    guard !steps.isEmpty, style == nil else { throw DrawingError.invalid }
    return .diagram(steps)
  }
  var steps = [String]()
  func stage(_ values: [String]) throws {
    guard !values.isEmpty, values.count <= 12, values.allSatisfy({ !$0.isEmpty && $0.count <= 40 })
    else { throw DrawingError.invalid }
    steps = values
  }
}
private struct FlowTool: FoundationModels.Tool {
  let draft: Draft
  let name = "create_elements"
  let description =
    "Stage an editable left-to-right flowchart with labeled rectangles and bound arrows."
  @Generable struct Arguments {
    @Guide(
      description: "Two to eight short labels in flow order. Each label has at most three words.")
    var labels: [String]
  }
  func call(arguments: Arguments) async throws -> String {
    try await draft.stage(arguments.labels)
    return "The diagram is prepared."
  }
}
private struct StyleTool: FoundationModels.Tool {
  let draft: Draft
  let name = "create_style"
  let description = "Design a drawing style. Then call save_style_preset with its name."
  @Generable struct Arguments {
    @Guide(description: "Shape and arrow stroke #RRGGBB") var strokeColor: String
    @Guide(description: "Fill #RRGGBB or transparent") var backgroundColor: String
    @Guide(description: "Readable label color #RRGGBB") var textColor: String
    @Guide(.range(1...6)) var strokeWidth: Int
    @Guide(.anyOf(["solid", "dashed", "dotted"])) var strokeStyle: String
    @Guide(.anyOf(["solid", "hachure", "cross-hatch"])) var fillStyle: String
    @Guide(.range(0...2)) var roughness: Int
    var rounded: Bool
    @Guide(description: "1 Virgil, 2 Helvetica, 3 monospace, 5 Excalifont") var fontFamily: Int
    @Guide(.range(12...36)) var fontSize: Int
    @Guide(description: "Optional installed font family or PostScript name. fontFamily is the fallback.")
    var fontName: String?
    @Guide(description: "Optional custom node polygon. 3-24 x,y pairs as flat integers 0-100 around the center, e.g. [14,0,86,0,100,50,86,100,14,100,0,50].")
    var outline: [Int]?
  }
  func call(arguments a: Arguments) async throws -> String {
    var style = DrawingStyle()
    style.strokeColor = a.strokeColor
    style.backgroundColor = a.backgroundColor
    style.textColor = a.textColor
    style.strokeWidth = a.strokeWidth
    style.strokeStyle = a.strokeStyle
    style.fillStyle = a.fillStyle
    style.roughness = a.roughness
    style.rounded = a.rounded
    style.fontFamily = a.fontFamily
    style.fontSize = a.fontSize
    style.fontName = a.fontName
    style.outline = a.outline
    try await draft.create(style)
    return "Style prepared. Call save_style_preset now."
  }
}
private struct SaveStyleTool: FoundationModels.Tool {
  let draft: Draft
  let name = "save_style_preset"
  let description = "Save the style prepared by create_style to Settings."
  @Generable struct Arguments {
    @Guide(description: "A short preset name, up to 48 characters") var name: String
  }
  func call(arguments: Arguments) async throws -> String {
    try await draft.save(arguments.name)
    return "Preset ready to save."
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
  public func draw(_ prompt: String) async throws -> String {
    let draft = Draft()
    let session = LanguageModelSession(
      tools: [FlowTool(draft: draft), StyleTool(draft: draft), SaveStyleTool(draft: draft)],
      instructions:
        "For a style, custom shape or font design request call create_style then save_style_preset. Otherwise call create_elements once to draw the process. Choose only one task."
    )
    _ = try await session.respond(to: Prompt(String(prompt.prefix(2000))))
    let action = try await draft.action()
    try Task.checkCancellation()
    return try await commit(action)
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
  public static func dollars(_ v: Double) -> String { String(format: "$%.4f", v / 1_000_000) }
}
