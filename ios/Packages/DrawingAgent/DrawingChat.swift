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
  /// Images attached in the composer, sent with the next message.
  var attachments = [AgentAttachment]()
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
  /// Files the agent exported, keyed by the assistant message that announced them.
  var exports = [UUID: URL]()
  private var pendingExport: URL?
  /// Tool steps the current turn ran, shown above its reply.
  var pendingSteps = [AgentToolCall]()
  private let storage: ChatStorage?
  private let preferences: UserDefaults?
  /// The Flowcy model to pick again once the catalog is back.
  private var preferredFlowcyModel: String?
  private var saving: Task<Void, Never>?

  /// - Parameters:
  ///   - storage: Where this document's chat is kept. Without it the chat is not saved.
  ///   - preferences: Where the last picked model is shared across documents.
  public init(storage: ChatStorage? = nil, preferences: UserDefaults? = nil) {
    self.storage = storage
    self.preferences = preferences
    if let preferences, let saved = AgentPreference.load(from: preferences) {
      source = Source(rawValue: saved.source) ?? .foundation
      preferredFlowcyModel = saved.flowcyModel
      flowcyModel = saved.flowcyModel ?? ""
      #if os(macOS)
        // A preference from the direct download may refer to a CLI outside the sandbox.
        if source == .local && !LocalAgents.supported { source = .foundation }
        local.restore(
          client: saved.localClient.map { AgentClientID($0) }, model: saved.localModel,
          effort: saved.effort, fast: saved.fast)
      #endif
    }
    guard let storage else { return }
    Task {
      guard let data = await storage.load(),
        let transcript = try? JSONDecoder().decode(ChatTranscript.self, from: data)
      else { return }
      // A turn started before the saved chat loaded keeps the panel's state.
      guard messages.isEmpty, !busy else { return }
      messages = transcript.messages
    }
  }

  /// Remembers the current provider, model and reasoning level for every document.
  func remember() {
    guard let preferences else { return }
    if !flowcyModel.isEmpty { preferredFlowcyModel = flowcyModel }
    var saved = AgentPreference(source: source.rawValue, flowcyModel: preferredFlowcyModel)
    #if os(macOS)
      saved.localClient = local.clientID.rawValue
      saved.localModel = local.model
      saved.effort = local.effort
      saved.fast = local.fast
    #endif
    saved.save(to: preferences)
  }

  func choose(_ source: Source) {
    self.source = source
    remember()
  }

  func choose(flowcy model: String) {
    flowcyModel = model
    source = .flowcy
    remember()
  }

  /// Saves the chat in order, so a slower earlier write never replaces a newer one.
  private func persist() {
    guard let storage else { return }
    let data = messages.isEmpty ? nil : try? JSONEncoder().encode(ChatTranscript(messages))
    let previous = saving
    saving = Task {
      await previous?.value
      await storage.save(data)
    }
  }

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
    case .flowcy:
      if needsLogin {
        String(localized: "Sign in to Flowcy")
      } else {
        usageError ?? (catalog.isEmpty && !loading ? String(localized: "No models available.") : nil)
      }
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

  private static func fetchUsage() async throws -> [Meter] {
    struct Usage: Decodable { let meters: [Meter] }
    let usage: Usage = try await Account.shared.call("agent/usage")
    return usage.meters
  }

  private static func fetchModels() async throws -> [String] {
    struct Catalog: Decodable {
      struct Model: Decodable { let modelId: String }
      let models: [Model]
    }
    let available: Catalog = try await Account.shared.call("agent/models")
    return available.models.map(\.modelId).filter { !$0.isEmpty }
  }

  func refresh(
    usage: @MainActor () async throws -> [Meter] = DrawingChat.fetchUsage,
    models: @MainActor () async throws -> [String] = DrawingChat.fetchModels
  ) async {
    guard !loading else { return }
    loading = true
    defer { loading = false }
    do {
      let current = try await usage()
      try Task.checkCancellation()
      meters = current
      needsLogin = false
      usageError = nil
    } catch {
      guard !Task.isCancelled else { return }
      catalog = []
      meters = []
      flowcyModel = ""
      needsLogin = (error as? URLError)?.code == .userAuthenticationRequired
      usageError = needsLogin ? nil : String(localized: "Usage temporarily unavailable.")
      return
    }

    // The local editor may be offline even when Flowcy returned current usage.
    do {
      let available = try await models()
      try Task.checkCancellation()
      catalog = available
    } catch {
      guard !Task.isCancelled else { return }
      catalog = []
      needsLogin = (error as? URLError)?.code == .userAuthenticationRequired
    }
    if !catalog.contains(flowcyModel) {
      flowcyModel =
        preferredFlowcyModel.flatMap { catalog.contains($0) ? $0 : nil } ?? catalog.first ?? ""
    }
  }

  public func stop() { task?.cancel() }

  #if DEBUG
    /// Seeds a finished export and an in-flight turn for screenshot review.
    func reviewTranscript() {
      let file = URL.temporaryDirectory.appending(path: "Launch plan.png")
      try? Data(count: 48_000).write(to: file)
      let exported = String(localized: "Exported drawing") + " · PNG"
      let reply = AgentMessage(
        role: .assistant,
        blocks: [.toolCall(DrawingAction.export(.png).step(result: exported)), .text(id: UUID(), exported)])
      let steps = ["Idea", "Research", "Build", "Beta", "Release"]
      messages = [
        .text("Draw a product launch from idea to release.", role: .user),
        AgentMessage(
          role: .assistant,
          blocks: [
            .toolCall(DrawingAction.diagram(steps).step(result: steps.joined(separator: " → "))),
            .text(id: UUID(), "Added 5 steps: Idea → Research → Build → Beta → Release."),
          ]),
        .text("export as png", role: .user), reply,
        .text("Rename the selected steps in French", role: .user),
      ]
      exports[reply.id] = file
      task = Task { try? await Task.sleep(for: .seconds(600)) }
    }
  #endif

  func clear() {
    messages = []
    exports = [:]
    draft = ""
    attachments = []
    persist()
  }

  /// Keeps up to four images. Other files cannot go on the canvas.
  func attach(_ items: [AgentAttachment]) {
    var images = [AgentAttachment]()
    for item in items {
      switch item.kind {
      case .image(let data, _):
        let label = item.label ?? String(localized: "Image")
        if let normalized = ChatImages.attachment(data, label: label) {
          images.append(normalized)
        }
      case .file(let url):
        if let data = try? Data(contentsOf: url),
          let normalized = ChatImages.attachment(data, label: item.label ?? url.lastPathComponent)
        {
          images.append(normalized)
        }
      case .text:
        break
      }
    }
    if images.count < items.count {
      error = String(localized: "Only images can be attached. Choose a PNG, JPEG, GIF or WebP image.")
    }
    attachments = Array((attachments + images).prefix(DrawingAction.maxImages))
  }

  func detach(_ attachment: AgentAttachment) {
    attachments.removeAll { $0.id == attachment.id }
  }

  func send(
    revision: Int, selectedLabels: [String] = [], selectedElements: [String] = [],
    insert: @escaping @MainActor (DrawingEdit, Int) throws -> Void,
    export: @escaping @MainActor (DrawingExportFormat) throws -> URL = { _ in throw DrawingError.permission }
  ) {
    let images = attachments
    var text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
    if text.isEmpty && !images.isEmpty {
      text = String(localized: "Insert this image into the drawing.")
    }
    guard !busy, !text.isEmpty else { return }
    let names = images.enumerated().map { $0.element.label ?? "Image \($0.offset + 1)" }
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
    let history = messages
    messages.append(AgentMessage(role: .user, blocks: [.text(id: UUID(), text)], attachments: images))
    draft = ""
    attachments = []
    pendingExport = nil
    pendingSteps = []
    task = Task {
      defer { task = nil }
      do {
        let commit: @MainActor @Sendable (DrawingAction) throws -> String = { action in
          try Task.checkCancellation()
          let summary: String
          switch action {
          case .diagram(let labels):
            try insert(.insert(labels), revision)
            summary = labels.joined(separator: " → ")
          case .rename(let labels):
            guard !selectedLabels.isEmpty else { throw Self.noSelectedLabels }
            guard labels.count == selectedLabels.count else {
              throw AgentEditFailure(
                String(
                  localized:
                    "Expected \(selectedLabels.count) labels for the selected shapes, got \(labels.count)."
                ))
            }
            try insert(.rename(labels), revision)
            summary = labels.joined(separator: " → ")
          case .connect(let target):
            try insert(.connect(target), revision)
            summary = String(localized: "Connected nodes")
          case .updateGraph(let target, let edits):
            try insert(.updateGraph(target, edits), revision)
            summary = String(localized: "Updated diagram")
          case .saveStyle(let value):
            let library = StyleLibrary.shared
            let style = library.unique(value)
            try library.save(style)
            summary = String(localized: "Saved to Settings → Drawing Styles") + " · " + style.name
          case .export(let format):
            self.pendingExport = try export(format)
            summary = String(localized: "Exported drawing") + " · " + format.rawValue.uppercased()
          case .add(let element):
            try insert(.add(element), revision)
            summary = Self.summary(element)
          case .change(let changes):
            guard !selectedElements.isEmpty else { throw Self.noSelection }
            try insert(.change(changes), revision)
            summary = String(localized: "Updated selection")
          case .image(let index, let width):
            guard images.indices.contains(index - 1),
              case .image(let data, let mimeType) = images[index - 1].kind
            else { throw Self.noImage }
            try insert(.image(data, mimeType: mimeType, width: width), revision)
            summary = String(localized: "Inserted image") + " · " + names[index - 1]
          }
          return summary
        }
        let runner = DrawingToolRunner(commit: commit) { step in
          self.pendingSteps.append(step)
        }
        let turn: DrawingTurn
        switch source {
        case .foundation:
          // The on-device model has a small window, so it gets fewer, shorter turns.
          let context = DrawingAction.context(
            history: history, selected: selectedLabels, elements: selectedElements, images: names,
            limit: 6, clip: 240)
          turn = try await DrawingFoundationModelsClient(commit: commit).run(
            text, context: context, runner: runner)
        case .flowcy:
          turn = try await flowcyTurn(
            text, history: history, selected: selectedLabels, elements: selectedElements,
            images: names, runner: runner)
        #if os(macOS)
          case .local:
            let context = DrawingAction.context(
              history: history, selected: selectedLabels, elements: selectedElements, images: names)
            turn = try await local.respond(text, context: context, runner: runner)
        #endif
        }
        let replyText = turn.text.isEmpty ? [] : [AgentBlock.text(id: UUID(), turn.text)]
        let answer = AgentMessage(
          role: .assistant, blocks: turn.steps.map(AgentBlock.toolCall) + replyText)
        if let url = pendingExport { exports[answer.id] = url }
        pendingExport = nil
        pendingSteps = []
        messages.append(answer)
      } catch {
        pendingExport = nil
        pendingSteps = []
        if draft.isEmpty {
          draft = text
          if attachments.isEmpty { attachments = images }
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
      persist()
      if source == .flowcy && !Task.isCancelled { await refresh() }
    }
  }

  private static let noSelection = AgentEditFailure(
    String(localized: "Select the elements to change and try again."))
  private static let noSelectedLabels = AgentEditFailure(
    String(localized: "Select the labeled shapes you want to rename and try again."))
  private static let noImage = AgentEditFailure(
    String(localized: "Attach an image to your message, then ask to insert it."))

  static func summary(_ element: NewElement) -> String {
    let name: String =
      switch element.kind {
      case .text: String(localized: "Added text")
      case .rectangle: String(localized: "Added rectangle")
      case .ellipse: String(localized: "Added ellipse")
      case .circle: String(localized: "Added circle")
      case .diamond: String(localized: "Added diamond")
      case .line: String(localized: "Added line")
      case .arrow: String(localized: "Added arrow")
      }
    guard let text = element.text, !text.isEmpty else { return name }
    return name + " · " + (text.count > 40 ? String(text.prefix(40)) + "…" : text)
  }

  /// The same tool contract as local agents, with earlier turns sent as real messages.
  static func flowcyMessages(
    _ prompt: String, history: [AgentMessage], selected: [String], elements: [String] = [],
    images: [String] = []
  ) -> [Value] {
    let system =
      DrawingAction.instructions + "\n\n"
      + DrawingAction.context(history: [], selected: selected, elements: elements, images: images)
    var messages: [Value] = [.object(["role": .string("system"), "content": .string(system)])]
    for message in history.suffix(16) {
      let text = DrawingAction.transcriptText(for: message)
      guard !text.isEmpty, message.role != .system else { continue }
      messages.append(.object([
        "role": .string(message.role == .user ? "user" : "assistant"), "content": .string(text),
      ]))
    }
    messages.append(.object(["role": .string("user"), "content": .string(prompt)]))
    return messages
  }

  private func flowcyTurn(
    _ prompt: String, history: [AgentMessage], selected: [String], elements: [String],
    images: [String], runner: DrawingToolRunner
  ) async throws -> DrawingTurn {
    let initial = Self.flowcyMessages(
      prompt, history: history, selected: selected, elements: elements, images: images)
    return try await FlowcyChat.run(model: flowcyModel, messages: initial, runner: runner) { body in
      try await Account.shared.call("agent/chat", body)
    }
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


struct AgentEditFailure: LocalizedError {
  let errorDescription: String?
  init(_ message: String) { errorDescription = message }
}
