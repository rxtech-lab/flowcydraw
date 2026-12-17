import DrawingCollaboration
import DrawingCore
import RxAgentSDK
import SwiftUI

public struct AgentPanel: View {
  @Bindable var chat: DrawingChat
  let revision: Int
  let insert: @MainActor ([String], Int) throws -> Void
  #if os(macOS)
    private let pickerEdge: Edge = .top
  #else
    private let pickerEdge: Edge = .bottom
  #endif
  @State private var picker = false
  @State private var clear = false

  public init(
    chat: DrawingChat, revision: Int, insert: @escaping @MainActor ([String], Int) throws -> Void
  ) {
    self.chat = chat
    self.revision = revision
    self.insert = insert
  }

  private var theme: AgentTheme {
    var theme = AgentTheme.compact
    theme.accent = Color(red: 0.38, green: 0.31, blue: 0.8)
    theme.userBubble = theme.accent
    theme.userText = .white
    theme.assistantText = .primary
    theme.secondaryText = .secondary
    theme.markdown.bodyColor = .primary
    theme.toolChrome = .primary.opacity(0.035)
    theme.toolBorder = .primary.opacity(0.13)
    theme.composerLines = 2...6
    return theme
  }

  public var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 14) {
        Label("Agent", systemImage: "sparkles").font(.headline).labelStyle(.titleAndIcon)
        Spacer()
        if !chat.messages.isEmpty {
          Button("New chat", systemImage: "square.and.pencil") { clear = true }
            .help("New chat")
        }
        #if os(macOS)
          Button("Manage local agents", systemImage: "gearshape") { chat.sheet = .agents }
            .help("Manage local agents")
        #endif
        Button("Flowcy usage", systemImage: "person.crop.circle") { chat.sheet = .usage }
          .help("Flowcy usage")
      }
      .labelStyle(.iconOnly).buttonStyle(.plain).font(.body)
      .padding(.horizontal, 18).frame(height: 48)
      .disabled(chat.busy)
      Divider()
      if chat.messages.isEmpty {
        ScrollView {
          VStack(spacing: 10) {
            Image(systemName: "rectangle.connected.to.line.below")
              .font(.title).foregroundStyle(.tint)
              .frame(width: 50, height: 50)
              .background(.tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 15))
              .padding(.bottom, 4)
            Text("What would you like to draw?").font(.title3.bold())
            Text("Describe a process to create editable shapes and connectors.")
              .font(.callout).foregroundStyle(.secondary).frame(maxWidth: 250)
            Button("Sign in → Create → Share") { chat.draft = Self.example }
              .buttonStyle(.bordered).buttonBorderShape(.capsule).padding(.top, 6)
          }
          .multilineTextAlignment(.center).padding(16)
          .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center, for: .alignment)
      } else {
        ScrollViewReader { proxy in
          ScrollView {
            LazyVStack(spacing: 12) {
              ForEach(chat.messages) { message in
                AgentMessageRow(item: .message(message))
              }
            }.padding(12)
          }
          .onChange(of: chat.messages.last?.id, initial: true) { _, id in
            if let id { proxy.scrollTo(id, anchor: .bottom) }
          }
        }
      }
      if let notice = chat.notice {
        Button {
          picker = true
        } label: {
          Label(notice, systemImage: "info.circle")
            .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
        }.buttonStyle(.plain).padding(.horizontal, 16)
      }
      AgentComposer(
        text: chat.busy ? .constant("") : $chat.draft, isStreaming: chat.busy,
        placeholder: String(localized: "Ask for a diagram or style…"),
        history: chat.messages.filter { $0.role == .user }.map(\.plainText),
        onSend: { chat.send(revision: revision, insert: insert) },
        onStop: chat.stop
      ) {
        HStack(spacing: 6) {
          Menu {
            Button("Sign in → Create → Share") { chat.draft = Self.example }
            Button("Create a style preset") {
              chat.draft = String(localized: "Save a style preset called Ocean with teal outlines, pale blue fills and navy Helvetica text.")
            }
            Button("Design a custom shape") {
              chat.draft = String(localized: "Create a style preset called Honeycomb with custom hexagon shapes, golden fills and Georgia Bold text.")
            }
            Button("Order fulfillment") {
              chat.draft = String(localized: "Draw the steps from checkout to delivery.")
            }
            Button("Product launch") {
              chat.draft = String(localized: "Draw a product launch from idea to release.")
            }
          } label: {
            Image(systemName: "plus").font(.body.weight(.semibold)).foregroundStyle(.tint)
              .frame(width: 24, height: 28)
          }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("Prompt examples")
          Spacer(minLength: 0)
          Button {
            picker.toggle()
          } label: {
            HStack(spacing: 5) {
              if !chat.usesLocalPicker {
                Image(systemName: chat.source.icon).foregroundStyle(.tint)
              }
              Text(chat.modelName).fontWeight(.semibold).truncationMode(.middle)
              if let effort = chat.localEffort { Text(effort).fontWeight(.medium).foregroundStyle(modelAccent) }
              if !chat.usesLocalPicker {
                Image(systemName: "chevron.down").font(.caption2.bold()).foregroundStyle(.secondary)
              }
            }
            .font(chat.usesLocalPicker ? .body : .callout).lineLimit(1).padding(.horizontal, 10).frame(height: 28)
            .background(.primary.opacity(0.07), in: Capsule())
          }
          .buttonStyle(.plain).accessibilityIdentifier("drawing-model-picker")
          .help("Choose provider and model")
          .popover(isPresented: $picker, arrowEdge: pickerEdge) {
            ModelOptions(chat: chat) { sheet in
              picker = false
              chat.sheet = sheet
            }.presentationCompactAdaptation(.popover)
          }
        }.disabled(chat.busy)
      }.padding(.horizontal, 4)
    }
    .agentTheme(theme)
    .overlay(alignment: .center) {
      if chat.busy {
        ProgressView("Preparing…").padding(18)
          .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
      }
    }
    #if DEBUG && os(macOS)
      .task {
        let args = ProcessInfo.processInfo.arguments
        guard args.contains("-Review") else { return }
        if args.contains("-LocalAgent") { chat.source = .local }
        if args.contains("-AgentPicker") {
          try? await Task.sleep(for: .milliseconds(450))
          picker = true
        }
        if args.contains("-AgentSettings") { chat.sheet = .agents }
      }
    #endif
    .sensoryFeedback(.selection, trigger: chat.source)
    .sensoryFeedback(.selection, trigger: chat.modelName)
    .sensoryFeedback(.selection, trigger: chat.draft == Self.example)
    .task { chat.reason = await Task.detached { FoundationModelsClient.unavailableReason }.value }
    #if os(macOS)
      .task(
        id:
          "\(chat.source.rawValue)-\(chat.local.manager.revision)-\(chat.local.manager.hasLoaded)-\(chat.sheet == .agents)"
      ) {
        if chat.sheet != .agents { await chat.prepare() }
      }
    #else
      .task(id: chat.source) { await chat.prepare() }
    #endif
    .confirmationDialog("Start a new chat?", isPresented: $clear) {
      Button("Clear chat", role: .destructive) {
        chat.messages = []
        chat.draft = ""
      }
    } message: {
      Text("Your drawing will stay on the canvas.")
    }
    .sheet(item: $chat.sheet) { sheet in
      switch sheet {
      case .usage: FlowcyUsage(chat: chat)
      #if os(macOS)
        case .agents: LocalAgentSettings()
      #endif
      }
    }
    .alert(
      "Agent",
      isPresented: Binding(get: { chat.error != nil }, set: { if !$0 { chat.error = nil } })
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(chat.error ?? "")
    }
  }
  static let example = String(localized: "Draw a sign-in, create and share flowchart.")
}

private let modelAccent = Color(red: 0.38, green: 0.47, blue: 1)

private struct ModelOptions: View {
  @Bindable var chat: DrawingChat
  let present: (DrawingChat.Sheet) -> Void

  var body: some View {
    VStack(spacing: 14) {
      HStack {
        Menu {
          Picker("Provider", selection: $chat.source) {
            ForEach(DrawingChat.Source.allCases, id: \.self) { source in
              Label(source.title, systemImage: source.icon).tag(source)
            }
          }.pickerStyle(.inline)
        } label: {
          HStack(spacing: 6) {
            if chat.usesLocalPicker {
              Text(String(chat.source.title.prefix(1))).font(.system(size: 9, weight: .bold))
                .foregroundStyle(.white).frame(width: 16, height: 16)
                .background(.indigo.gradient, in: Circle()).accessibilityHidden(true)
              Text(chat.source.title)
            } else {
              Label(chat.source.title, systemImage: chat.source.icon)
            }
            Image(systemName: "chevron.down").font(.caption2.bold())
          }.font(.callout.bold()).padding(.horizontal, chat.usesLocalPicker ? 8 : 10)
            .frame(height: chat.usesLocalPicker ? 23 : 28)
            .background(.primary.opacity(0.07), in: Capsule())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .accessibilityIdentifier("drawing-provider")
        Spacer()
        switch chat.source {
        case .foundation: EmptyView()
        case .flowcy:
          Button("Flowcy usage", systemImage: "person.crop.circle") { present(.usage) }
            .labelStyle(.iconOnly).buttonStyle(.plain).help("Flowcy usage")
        #if os(macOS)
          case .local:
            Button("Manage local agents", systemImage: "gearshape") { present(.agents) }
              .labelStyle(.iconOnly).buttonStyle(.plain).help("Manage local agents")
        #endif
        }
      }
      switch chat.source {
      case .foundation:
        VStack(spacing: 4) {
          Text("Apple Intelligence").font(.headline)
          Text(chat.reason ?? String(localized: "On this device")).font(.caption).foregroundStyle(
            .secondary)
        }
      case .flowcy:
        if chat.loading {
          ProgressView().controlSize(.small)
        } else if chat.catalog.isEmpty {
          Button(LocalizedStringKey(chat.needsLogin ? "Sign in to Flowcy" : "Retry usage")) {
            present(.usage)
          }
        } else {
          Picker("Model", selection: $chat.flowcyModel) {
            ForEach(chat.catalog, id: \.self) { Text($0).tag($0) }
          }.pickerStyle(.menu)
        }
      #if os(macOS)
        case .local:
          if LocalAgents.supported {
            LocalOptions(local: chat.local) { present(.agents) }.tint(modelAccent)
          } else {
            Text("Use FlowcyDraw Agents for local clients.").foregroundStyle(.secondary)
          }
      #endif
      }
    }
    .multilineTextAlignment(.center)
    .padding(chat.usesLocalPicker ? 14 : 16)
    .frame(width: chat.usesLocalPicker ? 278 : 286)
  }
}

private extension DrawingChat {
  var usesLocalPicker: Bool {
    #if os(macOS)
      source == .local && LocalAgents.supported
    #else
      false
    #endif
  }
}
