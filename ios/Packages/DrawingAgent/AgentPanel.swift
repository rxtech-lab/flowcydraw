import DrawingCollaboration
import DrawingCore
import RxAgentSDK
import SwiftUI

#if os(iOS)
  import PhotosUI
#endif

public struct AgentPanel: View {
  @Bindable var chat: DrawingChat
  let revision: Int
  let selectedLabels: [String]
  let selectedElements: [String]
  let insert: @MainActor (DrawingEdit, Int) throws -> Void
  let export: @MainActor (DrawingExportFormat) throws -> URL
  #if os(macOS)
    private let pickerEdge: Edge = .top
    @State private var discoverClients = false
  #else
    private let pickerEdge: Edge = .bottom
  #endif
  @State private var picker = false
  @State private var clear = false
  @State private var picked = 0
  @State private var toast: String?
  @State private var viewport: CGFloat = 0
  #if os(iOS)
    @State private var photos = [PhotosPickerItem]()
  #endif
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  public init(
    chat: DrawingChat, revision: Int, selectedLabels: [String], selectedElements: [String] = [],
    insert: @escaping @MainActor (DrawingEdit, Int) throws -> Void,
    export: @escaping @MainActor (DrawingExportFormat) throws -> URL
  ) {
    self.chat = chat
    self.revision = revision
    self.selectedLabels = selectedLabels
    self.selectedElements = selectedElements
    self.insert = insert
    self.export = export
  }

  private var theme: AgentTheme {
    var theme = AgentTheme.compact
    theme.accent = agentAccent
    theme.userBubble = theme.accent
    theme.userText = .white
    theme.assistantText = .primary
    theme.secondaryText = .secondary
    theme.markdown.bodyColor = .primary
    theme.toolChrome = .primary.opacity(0.035)
    theme.toolBorder = .primary.opacity(0.13)
    theme.cornerRadius = 14
    theme.composerLines = 2...6
    return theme
  }

  public var body: some View {
    VStack(spacing: 0) {
      header
      Divider().opacity(0.6)
      if chat.messages.isEmpty {
        emptyState
      } else {
        transcript
      }
      footer
    }
    .tint(agentAccent)
    .agentTheme(theme)
    .overlay(alignment: .top) {
      if let toast {
        Label(toast, systemImage: "checkmark.circle.fill")
          .font(.callout.weight(.medium))
          .padding(.horizontal, 14).padding(.vertical, 9)
          .glassEffect(.regular, in: .capsule)
          .padding(.top, 64)
          .transition(.move(edge: .top).combined(with: .opacity))
          .task {
            try? await Task.sleep(for: .seconds(1.6))
            withAnimation { self.toast = nil }
          }
      }
    }
    .animation(.snappy, value: chat.busy)
    .animation(.snappy, value: toast)
    #if DEBUG && os(macOS)
      .task {
        let args = ProcessInfo.processInfo.arguments
        guard args.contains("-Review") else { return }
        if LocalAgents.supported && args.contains("-LocalAgent") { chat.source = .local }
        if args.contains("-AgentPicker") {
          try? await Task.sleep(for: .milliseconds(450))
          picker = true
        }
        if LocalAgents.supported && args.contains("-AgentSettings") { chat.sheet = .agents }
        if args.contains("-AgentTranscript") { chat.reviewTranscript() }
      }
    #endif
    .sensoryFeedback(.selection, trigger: chat.source)
    .sensoryFeedback(.selection, trigger: chat.modelName)
    .sensoryFeedback(.selection, trigger: picked)
    .sensoryFeedback(trigger: chat.busy) { old, new in old && !new ? .success : nil }
    .task { chat.reason = await Task.detached { FoundationModelsClient.unavailableReason }.value }
    #if os(macOS)
      .onChange(of: picker, initial: true) { _, open in
        if open && LocalAgents.supported { discoverClients = true }
      }
      .task(id: discoverClients || chat.source == .local ? chat.local.configuration : nil) {
        if discoverClients || chat.source == .local { await chat.local.prepare() }
      }
      .task { if chat.source == .flowcy { await chat.refresh() } }
    #else
      .task(id: chat.source) { await chat.prepare() }
    #endif
    .confirmationDialog("Start a new chat?", isPresented: $clear) {
      Button("Clear chat", role: .destructive) { chat.clear() }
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

  // MARK: - Header

  private var statusColor: Color {
    if chat.busy { return agentAccent }
    return chat.notice == nil ? .green : .orange
  }

  private var header: some View {
    HStack(spacing: 10) {
      AgentBadge(size: 30)
      VStack(alignment: .leading, spacing: 1) {
        Text("Agent").font(.headline)
        HStack(spacing: 5) {
          Circle().fill(statusColor).frame(width: 6, height: 6)
          Text(chat.busy ? String(localized: "Working…") : chat.modelName)
            .lineLimit(1).truncationMode(.middle)
            .contentTransition(.opacity)
        }
        .font(.caption).foregroundStyle(.secondary)
      }
      Spacer(minLength: 8)
      HStack(spacing: 2) {
        if !chat.messages.isEmpty {
          PanelIconButton("New chat", systemImage: "square.and.pencil") { clear = true }
        }
        #if os(macOS)
          if LocalAgents.supported {
            PanelIconButton("Manage local agents", systemImage: "gearshape") { chat.sheet = .agents }
          }
        #endif
        PanelIconButton("Flowcy usage", systemImage: "person.crop.circle") { chat.sheet = .usage }
      }
      .disabled(chat.busy)
    }
    .padding(.horizontal, 14).padding(.vertical, 10)
  }

  // MARK: - Empty state

  private var emptyState: some View {
    ScrollView {
      VStack(spacing: 20) {
        VStack(spacing: 8) {
          AgentBadge(size: 48).padding(.bottom, 4)
          Text("What would you like to draw?").font(.title3.bold())
          Text("Describe a process to create editable shapes and connectors.")
            .font(.callout).foregroundStyle(.secondary).frame(maxWidth: 260)
        }
        .multilineTextAlignment(.center)
        VStack(alignment: .leading, spacing: 6) {
          Text("Try an example").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            .padding(.leading, 4)
          ForEach(Suggestion.featured) { suggestion in
            Button { pick(suggestion) } label: { SuggestionRow(suggestion: suggestion) }
              .buttonStyle(.plain)
          }
        }
        .frame(maxWidth: 360)
      }
      .padding(18)
      .frame(maxWidth: .infinity)
    }
    .defaultScrollAnchor(.center, for: .alignment)
  }

  private func pick(_ suggestion: Suggestion) {
    chat.draft = suggestion.prompt
    picked += 1
  }

  // MARK: - Transcript

  private static let typingID = "agent-typing"
  private static let latestID = "agent-latest"
  private static let padding: CGFloat = 16

  /// The latest user message and what followed it. Pinned to the top so the reply has room below.
  private var lastPrompt: UUID? { chat.messages.last { $0.role == .user }?.id }

  @ViewBuilder private func row(_ message: AgentMessage) -> some View {
    if message.role == .user {
      AgentMessageRow(item: .message(message))
    } else {
      AssistantRow {
        AgentMessageRow(item: .message(message))
        if let url = chat.exports[message.id] {
          ExportCard(url: url) { toast = String(localized: "Saved") }
        }
      }
    }
  }

  private var transcript: some View {
    let split = chat.messages.lastIndex { $0.role == .user } ?? chat.messages.endIndex
    return ScrollViewReader { proxy in
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 16) {
          ForEach(chat.messages[..<split]) { row($0) }
          VStack(alignment: .leading, spacing: 16) {
            ForEach(chat.messages[split...]) { row($0) }
            if chat.busy {
              AssistantRow {
                if !chat.pendingSteps.isEmpty {
                  AgentMessageRow(
                    item: .message(
                      AgentMessage(
                        role: .assistant, blocks: chat.pendingSteps.map(AgentBlock.toolCall))))
                }
                AgentStreamingIndicator(isStreaming: true)
              }
                .id(Self.typingID)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
          }
          .frame(minHeight: max(0, viewport - Self.padding * 2), alignment: .top)
          .id(Self.latestID)
        }
        .padding(.horizontal, 14).padding(.vertical, Self.padding)
      }
      .scrollDismissesKeyboard(.interactively)
      .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { viewport = $0 }
      // Opening a saved chat starts at its latest prompt, like a new message does.
      .onChange(of: lastPrompt, initial: true) { old, id in
        guard id != nil else { return }
        if old == nil || reduceMotion {
          proxy.scrollTo(Self.latestID, anchor: .top)
        } else {
          Task { @MainActor in withAnimation(.snappy) { proxy.scrollTo(Self.latestID, anchor: .top) } }
        }
      }
    }
  }

  // MARK: - Footer

  private var footer: some View {
    VStack(alignment: .leading, spacing: 6) {
      if let notice = chat.notice {
        Button {
          picker = true
        } label: {
          HStack(spacing: 8) {
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
            Text(notice).foregroundStyle(.primary).multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption2.bold()).foregroundStyle(.tertiary)
          }
          .font(.caption)
          .padding(.horizontal, 12).padding(.vertical, 8)
          .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain).padding(.horizontal, 14)
      }
      if !selectedElements.isEmpty && !chat.busy {
        Label("\(selectedElements.count) selected", systemImage: "cursorarrow.rays")
          .font(.caption.weight(.medium)).foregroundStyle(.tint)
          .padding(.horizontal, 10).frame(height: 24)
          .background(.tint.opacity(0.1), in: Capsule())
          .padding(.horizontal, 16)
          .transition(.opacity)
      }
      composer
    }
    .padding(.top, 6)
  }

  private var composer: some View {
    AgentComposer(
      text: chat.busy ? .constant("") : $chat.draft,
      attachments: chat.busy ? [] : chat.attachments, isStreaming: chat.busy,
      placeholder: String(localized: "Ask to draw, restyle or insert an image…"),
      history: chat.messages.filter { $0.role == .user }.map(\.plainText),
      onSend: {
        chat.send(
          revision: revision, selectedLabels: selectedLabels, selectedElements: selectedElements,
          insert: insert, export: export)
      },
      onStop: chat.stop,
      onAddAttachments: { chat.attach($0) },
      onRemoveAttachment: { chat.detach($0) }
    ) {
      HStack(spacing: 6) {
        #if os(iOS)
          PhotosPicker(
            selection: $photos, maxSelectionCount: DrawingAction.maxImages, matching: .images
          ) {
            Image(systemName: "photo").font(.body.weight(.semibold)).foregroundStyle(.tint)
              .frame(width: 28, height: 28)
          }
          .accessibilityLabel("Attach photos")
          .onChange(of: photos) { _, items in
            guard !items.isEmpty else { return }
            photos = []
            Task { chat.attach(await ChatImages.load(items)) }
          }
        #endif
        Menu {
          ForEach(Suggestion.all) { suggestion in
            Button(suggestion.title, systemImage: suggestion.icon) { pick(suggestion) }
          }
        } label: {
          Image(systemName: "lightbulb").font(.body.weight(.semibold)).foregroundStyle(.tint)
            .frame(width: 24, height: 28)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
          .accessibilityLabel("Prompt examples")
        Spacer(minLength: 0)
        Button {
          picker.toggle()
        } label: {
          HStack(spacing: 5) {
            Image(systemName: chat.source.icon).foregroundStyle(.tint)
            Text(chat.modelName).fontWeight(.semibold).truncationMode(.middle)
            if let effort = chat.localEffort {
              Text(effort).fontWeight(.medium).foregroundStyle(modelAccent)
            }
            Image(systemName: "chevron.down").font(.caption2.bold()).foregroundStyle(.secondary)
          }
          .font(.callout).lineLimit(1).padding(.horizontal, 10).frame(height: 28)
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

  nonisolated static let example = String(localized: "Draw a sign-in, create and share flowchart.")
}

private let agentAccent = Color(red: 0.38, green: 0.31, blue: 0.8)
private let agentAccentLight = Color(red: 0.52, green: 0.42, blue: 0.98)
private let modelAccent = Color(red: 0.38, green: 0.47, blue: 1)

// MARK: - Suggestions

private struct Suggestion: Identifiable {
  let title: String
  let prompt: String
  let icon: String
  var id: String { title }

  static let flow = Suggestion(
    title: String(localized: "Sign in → Create → Share"), prompt: AgentPanel.example,
    icon: "arrow.triangle.branch")
  static let order = Suggestion(
    title: String(localized: "Order fulfillment"),
    prompt: String(localized: "Draw the steps from checkout to delivery."), icon: "shippingbox")
  static let launch = Suggestion(
    title: String(localized: "Product launch"),
    prompt: String(localized: "Draw a product launch from idea to release."), icon: "paperplane")
  static let style = Suggestion(
    title: String(localized: "Create a style preset"),
    prompt: String(
      localized: "Save a style preset called Ocean with teal outlines, pale blue fills and navy Helvetica text."),
    icon: "paintpalette")
  static let shape = Suggestion(
    title: String(localized: "Design a custom shape"),
    prompt: String(
      localized: "Create a style preset called Honeycomb with custom hexagon shapes, golden fills and Georgia Bold text."),
    icon: "hexagon")
  static let export = Suggestion(
    title: String(localized: "Export as PNG"),
    prompt: String(localized: "Export this drawing as a PNG image."), icon: "square.and.arrow.up")

  static let circle = Suggestion(
    title: String(localized: "Draw a circle"),
    prompt: String(localized: "Draw a blue circle labeled Start."), icon: "circle")
  static let title = Suggestion(
    title: String(localized: "Add a title"),
    prompt: String(localized: "Add the text \"Project plan\" in Helvetica, size 36."), icon: "textformat")
  static let restyle = Suggestion(
    title: String(localized: "Restyle the selection"),
    prompt: String(localized: "Make the selected elements red with a dashed 3 pt line and twice as big."),
    icon: "paintbrush")

  static let featured = [flow, circle, style, export]
  static let all = [flow, order, launch, circle, title, restyle, style, shape, export]
}

private struct SuggestionRow: View {
  let suggestion: Suggestion
  @State private var hover = false

  var body: some View {
    HStack(spacing: 10) {
      Image(systemName: suggestion.icon)
        .font(.system(size: 13, weight: .semibold)).foregroundStyle(agentAccentLight)
        .frame(width: 28, height: 28)
        .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
      Text(suggestion.title).font(.callout.weight(.medium)).foregroundStyle(.primary)
        .multilineTextAlignment(.leading)
      Spacer(minLength: 0)
      Image(systemName: "arrow.up.left").font(.caption.weight(.semibold))
        .foregroundStyle(.tertiary).opacity(hover ? 1 : 0.6)
    }
    .padding(8)
    .background(
      .primary.opacity(hover ? 0.07 : 0.035),
      in: RoundedRectangle(cornerRadius: 12, style: .continuous)
    )
    .overlay(
      RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.08))
    )
    .contentShape(Rectangle())
    .onHover { hover = $0 }
  }
}

// MARK: - Building blocks

private struct AgentBadge: View {
  let size: CGFloat

  var body: some View {
    Image(systemName: "sparkles")
      .font(.system(size: size * 0.45, weight: .semibold)).foregroundStyle(.white)
      .frame(width: size, height: size)
      .background(
        LinearGradient(
          colors: [agentAccentLight, agentAccent], startPoint: .topLeading, endPoint: .bottomTrailing),
        in: RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
      )
      .accessibilityHidden(true)
  }
}

private struct AssistantRow<Content: View>: View {
  @ViewBuilder let content: Content

  var body: some View {
    HStack(alignment: .top, spacing: 8) {
      AgentBadge(size: 22).padding(.top, 1)
      VStack(alignment: .leading, spacing: 10) { content }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
  }
}

private struct PanelIconButton: View {
  let title: LocalizedStringKey
  let systemImage: String
  let action: () -> Void
  @State private var hover = false

  @MainActor init(_ title: LocalizedStringKey, systemImage: String, action: @escaping () -> Void) {
    self.title = title
    self.systemImage = systemImage
    self.action = action
  }

  var body: some View {
    Button(action: action) {
      Image(systemName: systemImage)
        .font(.system(size: 14, weight: .medium))
        .foregroundStyle(hover ? .primary : .secondary)
        .frame(width: 30, height: 30)
        .background(.primary.opacity(hover ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .onHover { hover = $0 }
    .help(Text(title))
    .accessibilityLabel(Text(title))
  }
}

/// An exported file attached to the reply that produced it.
private struct ExportCard: View {
  let url: URL
  let saved: () -> Void

  private var icon: String {
    switch url.pathExtension.lowercased() {
    case "png": "photo"
    case "pdf": "doc.richtext"
    case "svg": "square.on.circle"
    default: "doc"
    }
  }

  private var detail: String {
    let kind = url.pathExtension.uppercased()
    guard let bytes = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else { return kind }
    return kind + " · " + ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
  }

  var body: some View {
    HStack(spacing: 10) {
      Image(systemName: icon)
        .font(.system(size: 15, weight: .medium)).foregroundStyle(agentAccentLight)
        .frame(width: 34, height: 34)
        .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
      VStack(alignment: .leading, spacing: 2) {
        Text(url.lastPathComponent).font(.callout.weight(.medium))
          .lineLimit(1).truncationMode(.middle)
        Text(detail).font(.caption).foregroundStyle(.secondary)
      }
      Spacer(minLength: 4)
      #if os(macOS)
        Button("Save As…", systemImage: "arrow.down.to.line") {
          let panel = NSSavePanel()
          panel.nameFieldStringValue = url.lastPathComponent
          guard panel.runModal() == .OK, let dest = panel.url else { return }
          do {
            try Data(contentsOf: url).write(to: dest, options: .atomic)
            saved()
          } catch {
            NSAlert(error: error).runModal()
          }
        }
        .labelStyle(.iconOnly).buttonStyle(.bordered).buttonBorderShape(.circle)
        .help("Save As…")
      #endif
      ShareLink(item: url) {
        Label("Share", systemImage: "square.and.arrow.up")
      }
      .labelStyle(.iconOnly).buttonStyle(.bordered).buttonBorderShape(.circle)
      .help("Share")
    }
    .padding(10)
    .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.1))
    )
    .frame(maxWidth: 360, alignment: .leading)
  }
}

#if !os(macOS)
private struct ModelOptions: View {
  @Bindable var chat: DrawingChat
  let present: (DrawingChat.Sheet) -> Void

  var body: some View {
    VStack(spacing: 14) {
      HStack {
        Menu {
          Picker("Provider", selection: Binding(get: { chat.source }, set: { chat.choose($0) })) {
            ForEach(DrawingChat.Source.allCases, id: \.self) { source in
              Label(source.title, systemImage: source.icon).tag(source)
            }
          }.pickerStyle(.inline)
        } label: {
          HStack(spacing: 6) {
            Label(chat.source.title, systemImage: chat.source.icon)
            Image(systemName: "chevron.down").font(.caption2.bold())
          }.font(.callout.bold()).padding(.horizontal, 10)
            .frame(height: 28)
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
          Picker("Model", selection: Binding(get: { chat.flowcyModel }, set: { chat.choose(flowcy: $0) })) {
            ForEach(chat.catalog, id: \.self) { Text($0).tag($0) }
          }.pickerStyle(.menu)
        }
      }
    }
    .multilineTextAlignment(.center)
    .padding(16)
    .frame(width: 286)
  }
}
#endif
