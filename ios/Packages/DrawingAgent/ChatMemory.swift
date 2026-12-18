import DrawingCore
import Foundation
import RxAgentSDK

/// The provider, model and reasoning level last picked in any document.
struct AgentPreference: Codable, Equatable {
  var source: String
  var flowcyModel: String?
  var localClient: String?
  var localModel: String?
  var effort: String?
  var fast: Bool?

  static let key = "agent.preference"

  static func load(from defaults: UserDefaults) -> AgentPreference? {
    defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(AgentPreference.self, from: $0) }
  }

  func save(to defaults: UserDefaults) {
    if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
  }
}

/// Reads and writes one document's chat. The library owns where it lives.
public struct ChatStorage: Sendable {
  let load: @Sendable () async -> Data?
  let save: @Sendable (Data?) async -> Void

  public init(
    load: @escaping @Sendable () async -> Data?, save: @escaping @Sendable (Data?) async -> Void
  ) {
    self.load = load
    self.save = save
  }
}

/// The text and tool steps of a document's chat. Exported files are temporary and not kept.
struct ChatTranscript: Codable, Equatable {
  struct Step: Codable, Equatable {
    var name: String
    var input: [String: JSONValue]
    var result: String?
    var failed: Bool?
  }
  struct Entry: Codable, Equatable {
    var role: String
    var text: String
    var steps: [Step]?
  }
  var version = 1
  var entries: [Entry]

  /// Long chats keep their latest turns, which is all a provider is sent anyway.
  static let limit = 200

  init(_ messages: [AgentMessage]) {
    entries = messages.suffix(Self.limit).compactMap { message in
      guard message.role != .system else { return nil }
      let steps = message.toolCalls.map {
        Step(name: $0.name, input: $0.input, result: $0.result, failed: $0.isError ? true : nil)
      }
      return Entry(
        role: message.role.rawValue, text: message.plainText, steps: steps.isEmpty ? nil : steps)
    }
  }

  var messages: [AgentMessage] {
    entries.compactMap { entry in
      guard let role = AgentRole(rawValue: entry.role), role != .system else { return nil }
      let steps = (entry.steps ?? []).map {
        AgentBlock.toolCall(AgentToolCall(
          id: UUID().uuidString, name: $0.name, input: $0.input, result: $0.result ?? "",
          isError: $0.failed == true, hasCompleteInput: true))
      }
      let text = entry.text.isEmpty ? [] : [AgentBlock.text(id: UUID(), entry.text)]
      return AgentMessage(role: role, blocks: steps + text)
    }
  }
}

extension DrawingAction {
  /// A finished tool step for the transcript, with the arguments the agent chose.
  func step(id: String = UUID().uuidString, result: String) -> AgentToolCall {
    let name: String
    let input: [String: JSONValue]
    switch self {
    case .diagram(let labels):
      name = "create_elements"
      input = ["labels": .array(labels.map(JSONValue.string))]
    case .rename(let labels):
      name = "rename_selected"
      input = ["labels": .array(labels.map(JSONValue.string))]
    case .connect(let target):
      name = "connect_elements"
      switch target {
      case .all: input = ["target": .string("all")]
      case .selection: input = ["target": .string("selection")]
      case .labels(let links):
        input = ["target": .string("labels"), "connections": .array(links.map {
          .object(["from": .string($0.from), "to": .string($0.to),
            "allFrom": .bool($0.allFrom), "allTo": .bool($0.allTo)])
        })]
      }
    case .updateGraph(let target, let edits):
      name = "update_graph"
      input = ["target": .string(target.rawValue), "edits": .array(edits.map { edit in
        var fields: [String: JSONValue] = ["index": .number(Double(edit.index))]
        fields["label"] = edit.label.map(JSONValue.string)
        fields["textColor"] = edit.textColor.map(JSONValue.string)
        fields["backgroundColor"] = edit.backgroundColor.map(JSONValue.string)
        return .object(fields)
      })]
    case .saveStyle(let style):
      name = "save_style_preset"
      input = ["name": .string(style.name)]
    case .export(let format):
      name = "export_drawing"
      input = ["format": .string(format.rawValue)]
    case .add(let element):
      name = element.kind == .text ? "add_text" : "add_shape"
      var values: [String: JSONValue] = element.kind == .text ? [:] : ["shape": .string(element.kind.rawValue)]
      if let text = element.text { values[element.kind == .text ? "text" : "label"] = .string(text) }
      for (key, value) in [("strokeColor", element.strokeColor), ("backgroundColor", element.backgroundColor)] {
        if let value { values[key] = .string(value) }
      }
      input = values
    case .change(let changes):
      name = "update_selection"
      var values = [String: JSONValue]()
      for (key, value) in [
        ("strokeColor", changes.strokeColor), ("backgroundColor", changes.backgroundColor),
        ("textColor", changes.textColor), ("strokeStyle", changes.strokeStyle),
      ] {
        if let value { values[key] = .string(value) }
      }
      for (key, value) in [
        ("strokeWidth", changes.strokeWidth), ("fontSize", changes.fontSize), ("fontFamily", changes.fontFamily),
      ] {
        if let value { values[key] = .number(Double(value)) }
      }
      if let scale = changes.scale { values["scale"] = .number(scale) }
      if let width = changes.width { values["width"] = .number(width) }
      if let height = changes.height { values["height"] = .number(height) }
      input = values
    case .image(let index, _):
      name = "insert_image"
      input = ["index": .number(Double(index))]
    }
    return AgentToolCall(
      id: id, name: name, input: input, result: result, hasCompleteInput: true)
  }
}
