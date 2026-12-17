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
      if current == nil, let failure { return failure }
      switch manager.readiness(for: clientID).state {
      case .ready: return nil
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
      loading = true
      failure = nil
      groups = []
      defer { if !Task.isCancelled { loading = false } }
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
              guard let client = try manager.client(for: id) else { continue }
              order.append(id)
              tasks.addTask {
                let models = await client.availableModels(workingDirectory: directory)
                let needsLevels = models.isEmpty || models.contains { $0.reasoningLevels == nil }
                let levels = needsLevels ? await client.availableReasoningLevels() : []
                return Group(id: id, name: name, models: models, fallbackLevels: levels)
              }
            } catch { failure = error.localizedDescription }
          }
          if !order.contains(clientID), let first = order.first {
            clientID = first
            model = nil
            effort = nil
            fast = nil
          }
          var results = [AgentClientID: Group]()
          for await group in tasks {
            guard !Task.isCancelled else { return }
            results[group.id] = group
            updateGroups(order.compactMap { results[$0] })
          }
        }
      } catch { failure = error.localizedDescription }
    }

    func draw(_ text: String) async throws -> DrawingAction {
      guard ready, let client = try manager.client(for: clientID) else {
        throw DrawingError.permission
      }
      let request = AgentSendRequest(
        threadID: AgentThreadID(), prompt: Diagram.prompt(text), workingDirectory: Self.directory,
        model: model, effort: effort, fastMode: fast, permissions: DenyAllPermissions(),
        allowedTools: [])
      return try await Self.run(client, request)
    }

    nonisolated static func run(_ client: any AgentClient, _ request: AgentSendRequest) async throws
      -> DrawingAction
    {
      do {
        let result = try await withTaskCancellationHandler {
          try Task.checkCancellation()
          var answer = ""
          for await event in client.send(request) {
            try Task.checkCancellation()
            switch event {
            case .textDelta(let delta): answer += delta
            case .failed(let error): throw error
            case .turnEnded(let result) where !result.isBackgroundFollowUp:
              guard !result.isError else { throw DrawingError.invalid }
              return try Diagram.action(answer)
            default: break
            }
          }
          try Task.checkCancellation()
          throw DrawingError.invalid
        } onCancel: {
          Task { await client.cancel(turn: request.turnID) }
        }
        await client.endSession(thread: request.threadID)
        return result
      } catch {
        await client.endSession(thread: request.threadID)
        throw error
      }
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

  struct LocalOptions: View {
    let local: LocalAgents
    let manage: () -> Void
    private static var reviewModels: Bool {
      #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        return args.contains("-Review") && args.contains("-AgentModels")
      #else
        false
      #endif
    }
    @State private var choosing = Self.reviewModels

    var body: some View {
      if local.groups.isEmpty {
        if local.loading || !local.manager.hasLoaded {
          ProgressView().controlSize(.small)
        } else {
          Text(local.notice ?? String(localized: "Check your agent configuration."))
            .font(.callout).foregroundStyle(.secondary)
          Button("Manage local agents", action: manage)
        }
      } else if choosing {
        modelList
      } else {
        settings
      }
    }

    @ViewBuilder private var settings: some View {
      HStack(spacing: 4) {
        Group {
          if let value = local.fastDefault {
            Button {
              local.fast = !(local.fast ?? value)
            } label: {
              Image(systemName: (local.fast ?? value) ? "bolt.fill" : "bolt")
                .foregroundStyle((local.fast ?? value) ? Color.accentColor : .secondary)
            }.help("Fast mode").accessibilityLabel("Fast mode")
          } else { Color.clear.frame(height: 1) }
        }.frame(width: 24)

        VStack(spacing: 2) {
          if !local.levels.isEmpty {
            let effort = local.levels.first { $0.id == local.effort }?.displayName
              ?? String(localized: "Default")
            Text("Settings (\(effort))").font(.headline).foregroundStyle(.tint)
          }
          Button {
            choosing = true
          } label: {
            HStack(spacing: 5) {
              Text(local.ready ? local.modelName : String(localized: "Select model"))
                .lineLimit(1).truncationMode(.middle)
              Image(systemName: "chevron.right").font(.caption.bold())
            }.font(.body.weight(.medium))
          }
          .accessibilityLabel("Model").accessibilityValue(local.modelName)
          .accessibilityIdentifier("drawing-local-model")
          .help(local.name)
        }.frame(maxWidth: .infinity)

        Group {
          if !local.levels.isEmpty || local.fastDefault != nil {
            Button("Reset", systemImage: "arrow.counterclockwise") {
              local.fast = nil
              local.effort = nil
            }.labelStyle(.iconOnly).help("Restore defaults")
              .disabled(local.fast == nil && local.effort == nil)
          } else { Color.clear.frame(height: 1) }
        }.frame(width: 24)
      }.buttonStyle(.plain)
      if !local.levels.isEmpty { EffortSlider(local: local) }
    }

    private var modelList: some View {
      VStack(alignment: .leading, spacing: 10) {
        Button {
          choosing = false
        } label: {
          HStack(spacing: 7) {
            Image(systemName: "chevron.left").font(.callout)
            Text("Select model").font(.headline)
          }.padding(.leading, 10)
        }.accessibilityHint("Back to settings")

        ScrollViewReader { proxy in
          ScrollView {
            VStack(alignment: .leading, spacing: 1) {
              ForEach(local.groups) { group in
                if group.id != local.groups.first?.id {
                  Divider().padding(.horizontal, 10).padding(.vertical, 7)
                }
                Text(group.name).font(.subheadline.bold()).foregroundStyle(.secondary)
                  .padding(.horizontal, 10).padding(.vertical, 4)
                if group.models.isEmpty {
                  row(group, id: nil, title: String(localized: "Agent default"))
                } else {
                  ForEach(group.models) { model in
                    row(group, id: model.id, title: model.displayName)
                  }
                }
              }
              if local.loading { ProgressView().controlSize(.small).frame(maxWidth: .infinity) }
            }
          }
          .defaultScrollAnchor(Self.reviewModels ? .bottom : .top)
          .onAppear {
            if !Self.reviewModels { proxy.scrollTo(ModelKey(agent: local.clientID, model: local.model)) }
          }
        }
        .frame(height: min(296, local.groups.reduce(CGFloat.zero) { height, group in
          height + 41 + 29 * CGFloat(max(1, group.models.count))
        }))
        .scrollBounceBehavior(.basedOnSize)
      }
      .buttonStyle(.plain).padding(.horizontal, -6)
    }

    private struct ModelKey: Hashable {
      let agent: AgentClientID
      let model: String?
    }

    private func row(_ group: LocalAgents.Group, id: String?, title: String) -> some View {
      ModelRow(title: title, selected: local.clientID == group.id && local.model == id) {
        local.select(group, model: id)
        choosing = false
      }.id(ModelKey(agent: group.id, model: id))
    }
  }

  private struct ModelRow: View {
    let title: String
    let selected: Bool
    let choose: () -> Void
    @State private var hovering = false

    var body: some View {
      Button(action: choose) {
        HStack {
          Text(title).lineLimit(1).truncationMode(.middle)
          Spacer(minLength: 4)
          if selected {
            Image(systemName: "checkmark").font(.callout.bold()).foregroundStyle(.tint)
          }
        }
        .padding(.horizontal, 10).frame(height: 28)
        .background(.primary.opacity(hovering ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
      }
      .onHover { hovering = $0 }
      .accessibilityAddTraits(selected ? .isSelected : [])
      .help(title)
    }
  }

  private struct EffortSlider: View {
    let local: LocalAgents
    private var index: Int {
      local.levels.firstIndex { $0.id == local.effort }.map { $0 + 1 } ?? 0
    }
    private func select(_ value: Int) {
      let choice = min(max(0, value), local.levels.count)
      local.effort = choice == 0 ? nil : local.levels[choice - 1].id
    }

    var body: some View {
      GeometryReader { proxy in
        let step = (proxy.size.width - 26) / CGFloat(max(1, local.levels.count))
        let x = CGFloat(index) * step
        ZStack(alignment: .leading) {
          Capsule().fill(.tint.opacity(0.18))
          Capsule().fill(.tint).frame(width: x + 26)
          ForEach(0...local.levels.count, id: \.self) { tick in
            Circle().fill(tick <= index ? Color.white.opacity(0.65) : .primary.opacity(0.35)).frame(width: 4, height: 4)
              .offset(x: 11 + CGFloat(tick) * step)
          }
          Circle().fill(.white).frame(width: 22, height: 22)
            .shadow(color: .black.opacity(0.16), radius: 2, y: 1).offset(x: x + 2)
        }
        .contentShape(Rectangle())
        .gesture(
          DragGesture(minimumDistance: 0).onChanged { drag in
            if step > 0 { select(Int(((drag.location.x - 13) / step).rounded())) }
          })
      }
      .frame(height: 26)
      .focusable()
      .onMoveCommand { direction in
        if direction == .left { select(index - 1) }
        if direction == .right { select(index + 1) }
      }
      .accessibilityElement()
      .accessibilityLabel("Reasoning effort")
      .accessibilityValue(local.effort ?? String(localized: "Default"))
      .accessibilityAdjustableAction { select(index + ($0 == .increment ? 1 : -1)) }
    }
  }
#endif
