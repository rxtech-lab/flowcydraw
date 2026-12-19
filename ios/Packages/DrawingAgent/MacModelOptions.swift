#if os(macOS)
  import RxAgentSDK
  import SwiftUI

  extension LocalAgents {
    var effortTint: Color {
      guard let index = levels.firstIndex(where: { $0.id == effort }) else { return .secondary }
      let progress = Double(index) / Double(max(1, levels.count - 1))
      return Color.blue.mix(with: .indigo, by: min(1, progress * 2))
        .mix(with: .purple, by: max(0, progress - 0.5))
    }
  }

  struct ModelOptions: View {
    let chat: DrawingChat
    let present: (DrawingChat.Sheet) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var choosingModel = false
    @State private var highlight: Choice?
    @FocusState private var listFocused: Bool

    private var local: LocalAgents { chat.local }
    private var hasControls: Bool {
      chat.source == .local && (!local.levels.isEmpty || local.fastDefault != nil)
    }

    var body: some View {
      VStack(alignment: .leading, spacing: 0) {
        if chat.source == .local {
          accountMenu.padding(.horizontal, 12).padding(.top, 10)
        }
        if choosingModel || !hasControls {
          modelList
        } else {
          settings
        }
      }
      .buttonStyle(.plain)
      .frame(width: 278)
      .disabled(chat.busy)
      .task { await chat.refresh() }
    }

    private var accountMenu: some View {
      let name = local.manager.readiness(for: local.clientID).activeAccountName
        ?? String(localized: "Default")
      return Menu {
        Button("Manage local agents", systemImage: "gearshape") { present(.agents) }
        Button("Flowcy usage", systemImage: "person.crop.circle") { present(.usage) }
      } label: {
        HStack(spacing: 5) {
          Text(name.prefix(1).uppercased())
            .font(.system(size: 8, weight: .bold, design: .rounded)).foregroundStyle(.white)
            .frame(width: 16, height: 16).background(.indigo.gradient, in: Circle())
            .accessibilityHidden(true)
          Text(name).lineLimit(1).truncationMode(.tail)
          Image(systemName: "chevron.down")
            .font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary)
        }
        .font(.caption.weight(.medium))
        .padding(.leading, 3).padding(.trailing, 8).padding(.vertical, 3)
        .background(.primary.opacity(0.07), in: Capsule())
      }
      .menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain)
      .help(local.name)
    }

    private var settings: some View {
      VStack(spacing: 10) {
        VStack(spacing: 2) {
          Text(chat.localEffort ?? String(localized: "Fast mode"))
            .font(.headline).foregroundStyle(local.effortTint)
            .lineLimit(1).padding(.horizontal, 28).frame(maxWidth: .infinity)
            .overlay(alignment: .leading) {
              if let initial = local.fastDefault {
                let fast = local.fast ?? initial
                Button {
                  local.fast = !fast
                  chat.remember()
                } label: {
                  Image(systemName: fast ? "bolt.fill" : "bolt")
                    .foregroundStyle(fast ? Color.orange : .secondary)
                    .frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .help("Fast mode").accessibilityLabel("Fast mode")
                .accessibilityAddTraits(fast ? .isSelected : [])
                .accessibilityIdentifier("drawing-fast-mode")
              }
            }
            .overlay(alignment: .trailing) {
              Button("Reset", systemImage: "arrow.counterclockwise") {
                local.fast = nil
                local.effort = nil
                chat.remember()
              }
              .labelStyle(.iconOnly).help("Restore defaults")
              .disabled(local.fast == nil && local.effort == nil)
              .accessibilityIdentifier("drawing-effort-reset")
            }
          Button { choosingModel = true } label: {
            HStack(spacing: 4) {
              Text(local.modelName).lineLimit(1).truncationMode(.middle)
              Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
            }.contentShape(Rectangle())
          }
          .help("Select model")
          .accessibilityIdentifier("drawing-choose-model")
        }.foregroundStyle(.secondary)
        if local.levels.count > 1 {
          EffortSlider(local: local, changed: chat.remember)
        } else if let only = local.levels.first {
          Button(only.displayName) {
            local.effort = only.id
            chat.remember()
          }
            .buttonStyle(.bordered).disabled(only.id == local.effort)
            .accessibilityLabel("Reasoning effort").accessibilityValue(only.displayName)
        }
      }.padding(14)
    }

    private enum Choice: Hashable {
      case foundation
      case flowcy(String)
      case local(AgentClientID, String?)
    }

    private var selected: Choice {
      switch chat.source {
      case .foundation: .foundation
      case .flowcy: .flowcy(chat.flowcyModel)
      case .local: .local(local.clientID, local.model)
      }
    }

    private func choose(_ choice: Choice) {
      highlight = nil
      switch choice {
      case .foundation:
        chat.choose(.foundation)
      case .flowcy(let id):
        chat.choose(flowcy: id)
      case .local(let client, let id):
        guard let group = local.groups.first(where: { $0.id == client }) else { return }
        local.select(group, model: id)
        chat.choose(.local)
        choosingModel = false
        if hasControls { return }
      }
      dismiss()
    }

    private var choices: [Choice] {
      var result = [Choice.foundation] + chat.catalog.map(Choice.flowcy)
      for group in local.groups {
        if group.models.isEmpty {
          result.append(.local(group.id, nil))
        } else {
          result += group.models.map { .local(group.id, $0.id) }
        }
      }
      return result
    }

    private var modelList: some View {
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 6) {
          if hasControls {
            Button("Back to settings", systemImage: "chevron.left") {
              highlight = nil
              choosingModel = false
            }
              .accessibilityIdentifier("drawing-model-back")
          }
          Text("Select model").font(.headline)
          Spacer()
          if local.loading || chat.loading { ProgressView().controlSize(.small) }
          if chat.source != .local {
            Button("Flowcy usage", systemImage: "person.crop.circle") { present(.usage) }
              .help("Flowcy usage")
            if LocalAgents.supported {
              Button("Manage local agents", systemImage: "gearshape") { present(.agents) }
                .help("Manage local agents")
            }
          }
        }
        .labelStyle(.iconOnly).padding(.horizontal, 10).padding(.top, 6)

        ScrollViewReader { proxy in
          ScrollView {
            VStack(alignment: .leading, spacing: 1) {
              heading(String(localized: "On this device"))
              row(.foundation, title: DrawingChat.Source.foundation.title)
              if let reason = chat.reason {
                Text(reason).font(.caption).foregroundStyle(.secondary).padding(.horizontal, 10)
              }

              divider
              heading("Flowcy")
              if chat.catalog.isEmpty && !chat.loading {
                Button(LocalizedStringKey(chat.needsLogin ? "Sign in to Flowcy" : "Retry usage")) {
                  present(.usage)
                }.foregroundStyle(.tint).padding(.horizontal, 10).frame(height: 28)
              }
              ForEach(chat.catalog, id: \.self) { id in
                row(.flowcy(id), title: id)
              }

              ForEach(local.groups) { group in
                divider
                heading(group.name)
                if group.models.isEmpty {
                  row(.local(group.id, nil), title: String(localized: "Agent default"))
                    .accessibilityIdentifier("drawing-model-\(group.id.rawValue)-default")
                } else {
                  ForEach(group.models) { model in
                    row(.local(group.id, model.id), title: model.displayName)
                      .accessibilityIdentifier("drawing-model-\(group.id.rawValue)-\(model.id)")
                  }
                }
              }
              if LocalAgents.supported && local.groups.isEmpty {
                divider
                heading(String(localized: "Local agents"))
                if local.loading || !local.manager.hasLoaded {
                  Text("Checking local agents…").foregroundStyle(.secondary).padding(.horizontal, 10)
                } else {
                  Button("Manage local agents") { present(.agents) }
                    .foregroundStyle(.tint).padding(.horizontal, 10).frame(height: 28)
                }
              }
            }
          }
          .scrollBounceBehavior(.basedOnSize)
          .focusable().focusEffectDisabled().focused($listFocused)
          .onAppear { listFocused = true }
          .onChange(of: choices, initial: true) { _, available in
            if let highlight, available.contains(highlight) { return }
            highlight = nil
            proxy.scrollTo(selected, anchor: .center)
          }
          .onKeyPress(keys: [.upArrow, .downArrow, .return]) { key in
            let options = choices
            let index = options.firstIndex(of: highlight ?? selected)
            if key.key == .return {
              guard let index else { return .ignored }
              choose(options[index])
            } else {
              let step = key.key == .upArrow ? -1 : 1
              let start = index ?? (step == 1 ? -1 : 0)
              let next = options[(start + step + options.count) % options.count]
              highlight = next
              proxy.scrollTo(next)
            }
            return .handled
          }
        }
      }.padding(8).frame(height: 350)
    }

    private var divider: some View {
      Rectangle().fill(.primary.opacity(contrast == .increased ? 0.55 : 0.32)).frame(height: 1)
        .padding(.horizontal, 10).padding(.top, 8).accessibilityHidden(true)
    }

    private func heading(_ name: String) -> some View {
      Text(name).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
        .padding(.horizontal, 10).padding(.top, 8)
    }

    private func row(_ choice: Choice, title: String) -> some View {
      Button { choose(choice) } label: {
        HStack {
          Text(title).lineLimit(1).truncationMode(.middle)
          Spacer(minLength: 4)
          if selected == choice {
            Image(systemName: "checkmark").fontWeight(.medium)
          }
        }
        .padding(.horizontal, 10).frame(height: 28)
        .background(.primary.opacity(highlight == choice ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
      }
      .id(choice)
      .onHover { inside in
        if inside { highlight = choice }
        else if highlight == choice { highlight = nil }
      }
      .accessibilityAddTraits(selected == choice ? .isSelected : [])
      .help(title)
    }
  }

  private struct EffortSlider: View {
    let local: LocalAgents
    let changed: () -> Void
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var selected: Int? { local.levels.firstIndex { $0.id == local.effort } }
    private var last: Int { max(0, local.levels.count - 1) }
    private var index: Int { selected ?? last / 2 }

    private func select(_ value: Int) {
      guard !local.levels.isEmpty else { return }
      let id = local.levels[min(max(0, value), last)].id
      guard id != local.effort else { return }
      local.effort = id
      changed()
    }

    var body: some View {
      let size: CGFloat = 26
      let tint = local.effortTint
      GeometryReader { proxy in
        let step = max(1, proxy.size.width - size) / CGFloat(max(1, last))
        let offset = CGFloat(index) * step
        ZStack(alignment: .leading) {
          Capsule().fill(tint.opacity(0.14))
          if selected != nil {
            Capsule().fill(tint).frame(width: offset + size)
          }
          ForEach(local.levels.indices, id: \.self) { tick in
            Circle()
              .fill(tick < (selected ?? 0) ? Color.white.opacity(0.65) : .secondary.opacity(0.6))
              .frame(width: 4, height: 4)
              .offset(x: (size - 4) / 2 + CGFloat(tick) * step)
          }
          Circle().fill(.white).frame(width: size, height: size)
            .overlay { if focused { Circle().strokeBorder(tint.opacity(0.65), lineWidth: 2) } }
            .shadow(color: .black.opacity(0.18), radius: 2, y: 1).offset(x: offset)
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.16), value: selected)
        .contentShape(Rectangle())
        .gesture(
          DragGesture(minimumDistance: 0).onChanged { drag in
            focused = true
            select(Int(((drag.location.x - size / 2) / step).rounded()))
          })
      }
      .frame(height: size)
      .focusable().focusEffectDisabled().focused($focused)
      .onAppear { focused = true }
      .onKeyPress(keys: [.leftArrow, .rightArrow]) { key in
        select(index + (key.key == .leftArrow ? -1 : 1))
        return .handled
      }
      .help(selected.flatMap { local.levels[$0].levelDescription } ?? String(localized: "Reasoning effort"))
      .accessibilityElement()
      .accessibilityLabel("Reasoning effort")
      .accessibilityValue(selected.map { local.levels[$0].displayName } ?? String(localized: "Default"))
      .accessibilityAdjustableAction { select(index + ($0 == .increment ? 1 : -1)) }
      .accessibilityIdentifier("drawing-effort-slider")
    }
  }
#endif
