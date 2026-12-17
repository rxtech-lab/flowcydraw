import DrawingCollaboration
import DrawingCore
import Foundation
import Observation
import RxAgentSDK

@MainActor @Observable public final class DrawingChat {
  enum Source: String, CaseIterable {
    #if os(macOS)
      case local
    #endif
    case flowcy, foundation
    var title: String {
      switch self {
      #if os(macOS)
        case .local: String(localized: "Local")
      #endif
      case .flowcy: "Flowcy"
      case .foundation: String(localized: "Foundation Models")
      }
    }
    var icon: String {
      switch self {
      #if os(macOS)
        case .local: "terminal"
      #endif
      case .flowcy: "cloud"
      case .foundation: "apple.intelligence"
      }
    }
  }
  enum Sheet: String, Identifiable {
    case usage
    #if os(macOS)
      case agents
    #endif
    var id: String { rawValue }
  }

  var sheet: Sheet?
  var source = Source.foundation
  var messages = [AgentMessage]()
  var draft = ""
  var reason: String?
  var error: String?
  private var task: Task<Void, Never>?
  var busy: Bool { task != nil }
  #if os(macOS)
    let local = LocalAgents()
  #endif
  var flowcyModel = ""
  var catalog = [String]()
  var meters = [Meter]()
  var loading = false
  var needsLogin = false
  var usageError: String?

  public init() {}

  var modelName: String {
    switch source {
    case .foundation: String(localized: "Foundation Models")
    case .flowcy: flowcyModel.isEmpty ? "Flowcy" : flowcyModel
    #if os(macOS)
      case .local: local.modelName
    #endif
    }
  }

  var localEffort: String? {
    #if os(macOS)
      if source == .local, !local.levels.isEmpty {
        return local.levels.first { $0.id == local.effort }?.displayName
          ?? String(localized: "Default")
      }
    #endif
    return nil
  }

  var notice: String? {
    switch source {
    case .foundation: reason
    case .flowcy: needsLogin ? String(localized: "Sign in to Flowcy") : usageError
    #if os(macOS)
      case .local: local.notice
    #endif
    }
  }

  func prepare() async {
    switch source {
    case .foundation: break
    case .flowcy: await refresh()
    #if os(macOS)
      case .local: await local.prepare()
    #endif
    }
  }

  func refresh() async {
    guard !loading else { return }
    loading = true
    defer { loading = false }
    do {
      struct Usage: Decodable { let meters: [Meter] }
      struct Catalog: Decodable {
        struct Model: Decodable { let modelId: String }
        let models: [Model]
      }
      let usage: Usage = try await Account.shared.call("agent/usage")
      let available: Catalog = try await Account.shared.call("agent/models")
      try Task.checkCancellation()
      meters = usage.meters
      catalog = available.models.map(\.modelId).filter { !$0.isEmpty }
      if !catalog.contains(flowcyModel) { flowcyModel = catalog.first ?? "" }
      needsLogin = false
      usageError = catalog.isEmpty ? String(localized: "No models available.") : nil
    } catch {
      guard !Task.isCancelled else { return }
      catalog = []
      meters = []
      flowcyModel = ""
      needsLogin = (error as? URLError)?.code == .userAuthenticationRequired
      usageError = needsLogin ? nil : String(localized: "Usage temporarily unavailable.")
    }
  }

  public func stop() { task?.cancel() }

  func send(revision: Int, insert: @escaping @MainActor ([String], Int) throws -> Void) {
    let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !busy, !text.isEmpty else { return }
    switch source {
    case .foundation:
      if let reason {
        error = reason
        return
      }
    case .flowcy:
      guard !loading, catalog.contains(flowcyModel),
        !meters.contains(where: { $0.fraction >= 1 })
      else {
        sheet = .usage
        return
      }
    #if os(macOS)
      case .local:
        guard local.ready else {
          sheet = .agents
          return
        }
    #endif
    }
    messages.append(.text(text, role: .user))
    draft = ""
    task = Task {
      defer { task = nil }
      do {
        let commit: @MainActor @Sendable (DrawingAction) throws -> String = { action in
          try Task.checkCancellation()
          switch action {
          case .diagram(let labels):
            try insert(labels, revision)
            return labels.joined(separator: " → ")
          case .saveStyle(let value):
            let library = StyleLibrary.shared
            let style = library.unique(value)
            try library.save(style)
            return String(localized: "Saved to Settings → Drawing Styles") + " · " + style.name
          }
        }
        let result: String
        switch source {
        case .foundation:
          result = try await DrawingFoundationModelsClient(commit: commit).draw(text)
        case .flowcy:
          result = try await commit(flowcyAction(text))
        #if os(macOS)
          case .local:
            result = try await commit(local.draw(text))
        #endif
        }
        messages.append(.text(result, role: .assistant))
      } catch {
        if draft.isEmpty {
          draft = text
          messages.removeLast()
        } else {
          messages.append(.text(String(localized: "Diagram not added."), role: .assistant))
        }
        if !Task.isCancelled {
          if (error as? URLError)?.code == .userAuthenticationRequired {
            sheet = .usage
          } else {
            self.error = (error as? AgentError)?.description ?? error.localizedDescription
          }
        }
      }
      if source == .flowcy && !Task.isCancelled { await refresh() }
    }
  }

  private func flowcyAction(_ prompt: String) async throws -> DrawingAction {
    let response: Value = try await Account.shared.call(
      "agent/chat",
      [
        "model": .string(flowcyModel),
        "messages": .array([
          .object(["role": .string("user"), "content": .string(Diagram.prompt(prompt))])
        ]),
      ])
    return try Diagram.action(
      response.fields["choices"]?.items.first?.fields["message"]?.fields["content"]?.text ?? "")
  }
}

enum Diagram {
  static func prompt(_ text: String) -> String {
    """
    Return JSON only. For a diagram return an array of 2 to 8 step labels (max 40 characters each).
    For a style, custom shape or font preset request return one object like this, with all fields:
    {"version":1,"name":"Lagoon","strokeColor":"#087e80","backgroundColor":"#ccf5ea","textColor":"#12454c","strokeWidth":2,"strokeStyle":"solid","fillStyle":"solid","roughness":0,"rounded":true,"fontFamily":2,"fontSize":22}
    Colors #RRGGBB or transparent for background. Width 1-6, stroke solid/dashed/dotted, fill solid/hachure/cross-hatch, roughness 0-2, fonts 1 Virgil/2 Helvetica/3 mono/5 Excalifont, size 12-36. Use integers. Name 1-48 characters.
    Optional fontName is an installed font family or PostScript name with fontFamily as fallback. For custom shapes design an outline around the center: "outline":[14,0,86,0,100,50,86,100,14,100,0,50] for a hexagon. Use 3-24 polygon vertices in order as a flat list of x,y integers from 0 to 100, top left origin, implicit close.
    Do not access files or use external tools. Request:
    \(text)
    """
  }

  static func labels(_ answer: String) throws -> [String] {
    guard case .diagram(let labels) = try action(answer) else { throw DrawingError.invalid }
    return labels
  }

  static func action(_ answer: String) throws -> DrawingAction {
    var json = answer.trimmingCharacters(in: .whitespacesAndNewlines)
    if json.hasSuffix("```"), let start = json.firstIndex(of: "\n"),
      ["```json", "```"].contains(json[..<start].lowercased())
    {
      json = String(json[start...].dropLast(3))
    }
    if json.trimmingCharacters(in: .whitespacesAndNewlines).first == "{" {
      return .saveStyle(try DrawingStyle(data: Data(json.utf8)))
    }
    guard let values = try? JSONDecoder().decode([String].self, from: Data(json.utf8)) else {
      throw DrawingError.invalid
    }
    let labels = values.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    guard (1...12).contains(labels.count), labels.allSatisfy({ !$0.isEmpty && $0.count <= 40 })
    else { throw DrawingError.invalid }
    return .diagram(labels)
  }
}
