#if os(macOS)
  import DrawingCore
  import RxAgentSDK
  import SwiftUI

  @MainActor @Observable final class LocalAgents {
    static var supported: Bool {
      Bundle.main.object(forInfoDictionaryKey: "LocalAgentProcesses") as? Bool == true
    }
    static let manager = AgentClientManager()
    var manager: AgentClientManager { Self.manager }
    // A discovery can publish a new client revision before it finishes.
    // Keep it alive across picker task restarts and share it across windows.
    private static var discovery: Task<Void, Never>?
    private static func discover() async {
      if let discovery {
        await discovery.value
        return
      }
      guard !manager.hasLoaded else { return }
      let task = Task { await manager.refresh(checkUpdates: false) }
      discovery = task
      await task.value
      discovery = nil
    }
    struct Group: Identifiable, Sendable {
      let id: AgentClientID
      let name: String
      let models: [AgentModelOption]
      let fallbackLevels: [AgentReasoningOption]
    }

    private(set) var clientID = AgentClientID.codex
    private(set) var model: String?
    private(set) var groups = [Group]()
    var effort: String?
    var fast: Bool?
    private(set) var loading = false
    private var failure: String?
    private var current: Group? { groups.first { $0.id == clientID } }
    private var selected: AgentModelOption? { current?.models.first { $0.id == model } }
    var levels: [AgentReasoningOption] { selected?.reasoningLevels ?? current?.fallbackLevels ?? [] }
    var fastDefault: Bool? { selected?.fastModeDefault }
    var modelName: String { selected?.displayName ?? name }

    func select(_ group: Group, model id: String?) {
      guard group.id != clientID || id != model else { return }
      clientID = group.id
      model = id
      effort = nil
      fast = nil
    }

    /// Applies the last pick before discovery. `updateGroups` drops whatever is no longer offered.
    func restore(client: AgentClientID?, model: String?, effort: String?, fast: Bool?) {
      guard let client else { return }
      clientID = client
      self.model = model
      self.effort = effort
      self.fast = fast
    }

    func updateGroups(_ available: [Group]) {
      groups = available
      guard let group = current else { return }
      if selected == nil { select(group, model: group.models.first?.id) }
      if !levels.contains(where: { $0.id == effort }) { effort = nil }
      if fastDefault == nil { fast = nil }
    }

    private var clients: [(id: AgentClientID, name: String)] {
      var list: [(id: AgentClientID, name: String)] = [
        (.codex, "Codex"), (.claudeCode, "Claude Code"),
      ]
      if manager.antigravity != nil { list.append((.antigravity, "Google Antigravity")) }
      for profile in manager.profiles where profile.enabled {
        list.append(
          (.acp(profile.installation.registryID ?? profile.id), profile.installation.name))
      }
      return list
    }
    struct Configuration: Equatable {
      let revision: Int
      let loaded: Bool
      let clients: [AgentClientReadiness]
    }
    var configuration: Configuration {
      Configuration(
        revision: manager.revision, loaded: manager.hasLoaded,
        clients: clients.map { manager.readiness(for: $0.id) })
    }
    private var loadedConfiguration: Configuration?
    private var probe = UUID()

    // Use the same account and restrictions for model discovery and drawing.
    private func client(for id: AgentClientID) throws -> (any AgentClient)? {
      let status = manager.readiness(for: id)
      guard status.state == .ready, manager.lastStorageError == nil else { return nil }
      switch id {
      case .codex:
        return CodexClient(
          binaryPath: status.executablePath, accountDirectory: manager.activeAccountDirectory(for: .codex),
          sandbox: .readOnly,
          mcpVerification: .init(requiredBridgeName: LocalToolServer.serverName))
      case .claudeCode:
        return ClaudeCodeClient(
          binaryPath: status.executablePath, accountDirectory: manager.activeAccountDirectory(for: .claude),
          preapprovedTools: [])
      default:
        return try manager.client(for: id)
      }
    }
    var name: String {
      current?.name ?? clients.first { $0.id == clientID }?.name ?? String(localized: "Local")
    }
    var notice: String? {
      guard Self.supported else {
        return String(localized: "Use FlowcyDraw Agents for local clients.")
      }
      if (loading && current == nil) || !manager.hasLoaded {
        return String(localized: "Checking local agents…")
      }
      if let error = manager.lastStorageError { return error }
      if current == nil, let failure { return failure }
      switch manager.readiness(for: clientID).state {
      case .ready: return current == nil ? String(localized: "Check your agent configuration.") : nil
      case .notInstalled: return String(localized: "Install \(name) in Agent Clients.")
      case .authRequired, .authExpired:
        return String(localized: "Sign in to \(name) in Agent Clients.")
      default: return String(localized: "Check your agent configuration.")
      }
    }
    var ready: Bool { current != nil && notice == nil }
    private static let directory = URL.cachesDirectory.appending(
      path: "FlowcyDraw/Agent", directoryHint: .isDirectory)

    func prepare() async {
      guard Self.supported else { return }
      await Self.discover()
      guard !Task.isCancelled else { return }
      let snapshot = configuration
      guard loadedConfiguration != snapshot else { return }
      let token = UUID()
      probe = token
      loading = true
      failure = nil
      groups = []
      loadedConfiguration = nil
      defer { if token == probe { loading = false } }
      do {
        try FileManager.default.createDirectory(
          at: Self.directory, withIntermediateDirectories: true)
        let available = clients.filter { manager.readiness(for: $0.id).state == .ready }
        let directory = Self.directory
        // Publish each catalog as it arrives. A slow ACP probe must not block other agents.
        await withTaskGroup(of: Group.self) { tasks in
          var order = [AgentClientID]()
          for (id, name) in available where !order.contains(id) {
            do {
              guard let client = try client(for: id) else { continue }
              order.append(id)
              tasks.addTask {
                let models = await client.availableModels(workingDirectory: directory)
                let needsLevels = models.isEmpty || models.contains { $0.reasoningLevels == nil }
                let levels = needsLevels ? await client.availableReasoningLevels() : []
                return Group(id: id, name: name, models: models, fallbackLevels: levels)
              }
            } catch { failure = error.localizedDescription }
          }
          // Removing a client must never route the next prompt to another provider.
          var results = [AgentClientID: Group]()
          for await group in tasks {
            guard !Task.isCancelled, token == probe, snapshot == configuration else { return }
            results[group.id] = group
            updateGroups(order.compactMap { results[$0] })
          }
          if !Task.isCancelled, token == probe, failure == nil, snapshot == configuration {
            loadedConfiguration = snapshot
          }
        }
      } catch { failure = error.localizedDescription }
    }

    func respond(_ prompt: String, context: String = "") async throws -> DrawingReply {
      guard ready, let client = try client(for: clientID) else {
        throw DrawingError.permission
      }
      let draft = Draft()
      let request = try await request(
        prompt, draft: draft, supportsTools: client.capabilities.contains(.mcpServers),
        conversation: context)
      return try await Self.run(client, request, draft: draft)
    }

    func respond(
      _ prompt: String, context: String = "", runner: DrawingToolRunner
    ) async throws -> DrawingTurn {
      guard ready, let client = try client(for: clientID) else {
        throw DrawingError.permission
      }
      let request = try await request(
        prompt, runner: runner, supportsTools: client.capabilities.contains(.mcpServers),
        conversation: context)
      return try await Self.run(client, request, runner: runner)
    }

    // Approval hooks also see tools from the CLI itself. Only the bridge for this
    // turn can stage an edit. Never allow a bare name or an unrelated MCP server.
    private struct DrawingPermissions: PermissionResolving {
      let thread: AgentThreadID
      let names: [String]

      func resolve(_ request: PermissionRequest) async -> PermissionDecision {
        guard request.threadID == thread,
          MCPToolName.server(of: request.toolName) == LocalToolServer.serverName,
          names.contains(MCPToolName.bare(request.toolName))
        else { return await DenyAllPermissions().resolve(request) }
        return .allow
      }
    }

    func request(
      _ prompt: String, draft: Draft, supportsTools: Bool, conversation: String = ""
    ) async throws -> AgentSendRequest {
      try await buildRequest(prompt, supportsTools: supportsTools, conversation: conversation) {
        name, args in
        try await draft.stageTool(name, arguments: JSONEncoder().encode(args))
        if name == "create_style" { return .text("Style prepared. Call save_style_preset now.") }
        return .text("Change prepared. Reply to the user without calling more tools.")
      }
    }

    func request(
      _ prompt: String, runner: DrawingToolRunner, supportsTools: Bool, conversation: String = ""
    ) async throws -> AgentSendRequest {
      try await buildRequest(prompt, supportsTools: supportsTools, conversation: conversation) {
        name, args in
        let data = try JSONEncoder().encode(args)
        let outcome = try await runner.execute(name: name, arguments: data, input: args.objectValue ?? [:])
        switch outcome {
        case .text(let summary):
          if name == "create_style" { return .text(summary) }
          return .text("Done: \(summary). Reply briefly to the user without calling more tools.")
        case .error(let message):
          return .error(
            message
              + " Do not claim the change succeeded. Ask the user a clarifying question or explain what they need to do."
          )
        }
      }
    }

    private func buildRequest(
      _ prompt: String, supportsTools: Bool, conversation: String,
      invoke: @escaping @Sendable (String, JSONValue) async throws -> AgentToolResult
    ) async throws -> AgentSendRequest {
      let thread = AgentThreadID()
      let context = AgentToolContext(threadID: thread, workingDirectory: Self.directory)
      let model = self.model, effort = self.effort, fast = self.fast
      let tools: [AnyAgentTool] = try (supportsTools ? DrawingAction.tools : []).map { tool in
        guard let function = tool.fields["function"]?.fields,
          let name = function["name"]?.text, let description = function["description"]?.text,
          let parameters = function["parameters"]
        else { throw DrawingError.invalid }
        let schema = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(parameters))
        return AnyAgentTool(name: name, description: description, inputSchema: schema) { args, _ in
          try await invoke(name, args)
        }
      }
      let names = tools.map(\.name)
      let server = try await LocalToolServer.shared.publish(tools: tools, for: thread, context: context)
      let permissions: any PermissionResolving = tools.isEmpty
        ? DenyAllPermissions() : DrawingPermissions(thread: thread, names: names)
      return AgentSendRequest(
        threadID: thread, prompt: prompt, workingDirectory: context.workingDirectory,
        model: model, effort: effort, fastMode: fast,
        contextText: DrawingAction.instructions + """

          Use only the provided drawing tools. Do not read files, run commands or use external tools.
          If drawing tools are unavailable, explain that limitation instead of claiming to edit.
          """ + (conversation.isEmpty ? "" : "\n\n" + conversation),
        toolServer: server, permissions: permissions, localTools: tools, toolContext: context,
        allowedTools: names, disallowedTools: .claudeDefaultTools())
    }

    nonisolated static func run(
      _ client: any AgentClient, _ request: AgentSendRequest, draft: Draft
    ) async throws -> DrawingReply {
      let answer = try await collectAnswer(client, request)
      return try await draft.reply(answer)
    }

    nonisolated static func run(
      _ client: any AgentClient, _ request: AgentSendRequest, runner: DrawingToolRunner
    ) async throws -> DrawingTurn {
      let answer = try await collectAnswer(client, request).trimmingCharacters(in: .whitespacesAndNewlines)
      let steps = await runner.steps
      let summary = await runner.lastSuccessSummary ?? ""
      let text = answer.isEmpty ? summary : answer
      guard !text.isEmpty || !steps.isEmpty else { throw DrawingError.invalid }
      return DrawingTurn(text: text, steps: steps)
    }

    private nonisolated static func collectAnswer(
      _ client: any AgentClient, _ request: AgentSendRequest
    ) async throws -> String {
      let answer: String
      do {
        answer = try await withTaskCancellationHandler {
          try Task.checkCancellation()
          var text = ""
          var separate = false
          for await event in client.send(request) {
            try Task.checkCancellation()
            switch event {
            case .textDelta(let delta):
              if separate { text += "\n\n" }
              separate = false
              text += delta
            case .blockEnded(.text), .toolCallStarted: separate = !text.isEmpty
            case .failed(let error): throw error
            case .turnEnded(let result) where !result.isBackgroundFollowUp:
              guard !result.isError else { throw DrawingError.invalid }
              return text
            default: break
            }
          }
          try Task.checkCancellation()
          throw DrawingError.invalid
        } onCancel: {
          Task { await client.cancel(turn: request.turnID) }
        }
      } catch {
        await LocalToolServer.shared.withdraw(threadID: request.threadID)
        await client.endSession(thread: request.threadID)
        throw error
      }
      await LocalToolServer.shared.withdraw(threadID: request.threadID)
      await client.endSession(thread: request.threadID)
      try Task.checkCancellation()
      return answer
    }
  }

  public struct LocalAgentSettings: View {
    @Environment(\.dismiss) private var dismiss
    private let embedded: Bool
    public init(embedded: Bool = false) { self.embedded = embedded }
    public var body: some View {
      if LocalAgents.supported {
        AgentClientSettingsView(manager: LocalAgents.manager, embedded: embedded)
          .frame(
            minWidth: 660, idealWidth: 740, maxWidth: .infinity,
            minHeight: 510, idealHeight: 604, maxHeight: .infinity)

      } else {
        ContentUnavailableView {
          Label("Local agents", systemImage: "terminal")
        } description: {
          Text(
            "Open the FlowcyDraw Agents Mac app to install and run Codex, Claude Code or ACP clients. This edition runs in the App Sandbox."
          )
        } actions: {
          if !embedded { Button("Done") { dismiss() } }
        }
        .frame(minWidth: 420, maxWidth: .infinity, minHeight: 320, maxHeight: .infinity)
      }
    }
  }
#endif
