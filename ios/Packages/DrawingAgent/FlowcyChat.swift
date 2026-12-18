import DrawingCore
import Foundation
import RxAgentSDK

enum FlowcyChat {
  struct ToolCall: Equatable, Sendable {
    let id: String
    let name: String
    let arguments: String

    var value: Value {
      .object([
        "id": .string(id), "type": .string("function"),
        "function": .object(["name": .string(name), "arguments": .string(arguments)]),
      ])
    }
  }

  struct Response: Equatable, Sendable {
    let text: String
    let toolCalls: [ToolCall]
  }

  static let maxErrorRounds = 2

  static func request(
    model: String, messages: [Value], toolChoice: String = "auto"
  ) -> [String: Value] {
    [
      "model": .string(model), "messages": .array(messages), "stream": .flag(false),
      "tools": .array(DrawingAction.tools), "tool_choice": .string(toolChoice),
    ]
  }

  static func parse(_ response: Value, allowEmptyText: Bool = false) throws -> Response {
    let choices = response.fields["choices"]?.items ?? []
    guard response.fields["error"] ?? .null == .null, choices.count == 1,
      let choice = choices.first?.fields, choice["error"] ?? .null == .null,
      let message = choice["message"]?.fields, message["role"] == .string("assistant"),
      message["function_call"] ?? .null == .null
    else { throw DrawingError.invalid }

    let text: String
    switch message["content"] ?? .null {
    case .string(let content): text = content.trimmingCharacters(in: .whitespacesAndNewlines)
    case .null: text = ""
    default: throw DrawingError.invalid
    }

    // Only a complete function call can edit the drawing, even when the
    // assistant's prose contains a JSON example matching a tool's schema.
    let finish = choice["finish_reason"]
    switch message["tool_calls"] ?? .null {
    case .null, .array([]):
      guard (allowEmptyText || !text.isEmpty), finish == nil || finish == .string("stop") else {
        throw DrawingError.invalid
      }
      return Response(text: text, toolCalls: [])
    case .array(let calls):
      guard finish == nil || finish == .string("tool_calls") || finish == .string("stop"),
        message["refusal"] ?? .null == .null
      else { throw DrawingError.invalid }
      var parsed = [ToolCall]()
      var seen = Set<String>()
      for raw in calls {
        guard let call = raw.fields as [String: Value]?,
          call["type"] == .string("function"),
          let id = call["id"]?.text, !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
          seen.insert(id).inserted,
          let function = call["function"]?.fields,
          case .string(let name) = function["name"], !name.isEmpty,
          case .string(let arguments) = function["arguments"]
        else { throw DrawingError.invalid }
        parsed.append(ToolCall(id: id, name: name, arguments: arguments))
      }
      return Response(text: text, toolCalls: parsed)
    default: throw DrawingError.invalid
    }
  }

  static func reply(_ response: Value) throws -> DrawingReply {
    let parsed = try parse(response)
    if parsed.toolCalls.isEmpty {
      return DrawingReply(text: parsed.text, action: nil)
    }
    guard parsed.toolCalls.count == 1, let call = parsed.toolCalls.first else {
      throw DrawingError.invalid
    }
    let action = try DrawingAction.tool(call.name, arguments: Data(call.arguments.utf8))
    return DrawingReply(text: parsed.text, action: action)
  }

  /// Runs a Flowcy turn. When a tool call fails, records the error step, sends
  /// the tool error back to the model and continues so the model can ask the
  /// user a clarifying question instead of failing the turn.
  static func run(
    model: String, messages initial: [Value], runner: DrawingToolRunner,
    send: @Sendable ([String: Value]) async throws -> Value
  ) async throws -> DrawingTurn {
    var messages = initial
    var errorRounds = 0
    while true {
      try Task.checkCancellation()
      let toolChoice = errorRounds >= maxErrorRounds ? "none" : "auto"
      let prepared = await runner.hasPreparedStyle
      var body = request(model: model, messages: messages, toolChoice: toolChoice)
      if prepared && toolChoice != "none" {
        body["tool_choice"] = .object([
          "type": .string("function"),
          "function": .object(["name": .string("save_style_preset")]),
        ])
      }
      let raw = try await send(body)
      try Task.checkCancellation()
      let hasSteps = !(await runner.steps.isEmpty)
      let parsed = try parse(raw, allowEmptyText: hasSteps)
      if parsed.toolCalls.isEmpty {
        return DrawingTurn(text: parsed.text, steps: await runner.steps)
      }
      messages.append(.object([
        "role": .string("assistant"),
        "content": parsed.text.isEmpty ? .null : .string(parsed.text),
        "tool_calls": .array(parsed.toolCalls.map(\.value)),
      ]))
      if toolChoice == "none" {
        for call in parsed.toolCalls {
          let input =
            (try? JSONDecoder().decode([String: JSONValue].self, from: Data(call.arguments.utf8)))
            ?? [:]
          _ = await runner.recordError(
            id: call.id, name: call.name, input: input,
            message: String(localized: "Tool calls are paused. Ask the user to clarify."))
        }
        return DrawingTurn(text: parsed.text, steps: await runner.steps)
      }
      let stylePair = !prepared && parsed.toolCalls.map(\.name) == ["create_style", "save_style_preset"]
      if parsed.toolCalls.count > 1 && !stylePair {
        let message = String(localized: "Use one drawing action per request.")
        for call in parsed.toolCalls {
          let input =
            (try? JSONDecoder().decode([String: JSONValue].self, from: Data(call.arguments.utf8)))
            ?? [:]
          let res = await runner.recordError(
            id: call.id, name: call.name, input: input, message: message)
          messages.append(.object([
            "role": .string("tool"), "tool_call_id": .string(call.id),
            "content": .string("Error: " + res.content),
          ]))
        }
        errorRounds += 1
        continue
      }
      var failed = false
      for call in parsed.toolCalls {
        let outcome: AgentToolResult
        if failed {
          outcome = await runner.recordError(id: call.id, name: call.name,
            message: String(localized: "Skipped because an earlier tool call failed."))
        } else {
          outcome = try await runner.execute(
            id: call.id, name: call.name, arguments: Data(call.arguments.utf8))
        }
        let content: String
        switch outcome {
        case .text(let summary):
          if call.name != "create_style" {
            let text = parsed.text.isEmpty ? summary : parsed.text
            return DrawingTurn(text: text, steps: await runner.steps)
          }
          content = summary
        case .error(let message):
          failed = true
          content = "Error: " + message
        }
        messages.append(.object([
          "role": .string("tool"), "tool_call_id": .string(call.id),
          "content": .string(content),
        ]))
      }
      if failed { errorRounds += 1 }
    }
  }
}
