import DrawingCore
import DrawingRenderer
import SwiftUI

struct PropertyControls: View {
  @Bindable var editor: Editor
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    let visible = editor.scene.visible
    let selection = visible.filter { editor.selected.contains($0.id) }
    VStack(spacing: 12) {
      palette(
        "Stroke", colors: ["#202432", "#2368cc", "#eb6257", "#188274", "#8f59bc"],
        checkmark: .white,
        value: selection.common(default: editor.color.lowercased()) {
          $0.s("strokeColor", "#222222").lowercased()
        }
      ) { hex in
        editor.color = hex
        editor.update { $0.raw["strokeColor"] = .string(hex) }
      }
      palette(
        "Fill", colors: ["transparent", "#a5d8ff", "#ffc9c9", "#b2f2bb", "#e5dbff"],
        checkmark: .black,
        value: selection.common(default: editor.fill.lowercased()) {
          $0.s("backgroundColor", "transparent").lowercased()
        }
      ) { hex in
        editor.fill = hex
        editor.update { $0.raw["backgroundColor"] = .string(hex) }
      }
      if selection.count == 1, let label = selection.first, label.standaloneText {
        Toggle("Auto width", isOn: Binding(
          get: { label.raw["autoResize"] != .flag(false) },
          set: { editor.setAutoWidth($0) }
        ))
        .toggleStyle(.switch)
        .sensoryFeedback(.selection, trigger: label.raw["autoResize"])
      } else {
        widths(selection.common(default: editor.width) { $0.n("strokeWidth", 2) })
      }
      Divider()
      #if os(macOS)
        HStack {
          Label("Snap to grid", systemImage: "square.grid.3x3")
          Spacer()
          Toggle("Snap to grid", isOn: $editor.grid).labelsHidden().toggleStyle(.switch)
        }
      #else
        Toggle(isOn: $editor.grid) {
          Label("Snap to grid", systemImage: "square.grid.3x3")
        }.toggleStyle(.switch).font(.subheadline)
      #endif
      if !selection.isEmpty {
        menus
      }
      if visible.contains(where: { $0.locked }) {
        Button("Unlock All", systemImage: "lock.open") {
          editor.change { scene in
            for i in scene.elements.indices where scene.elements[i].locked {
              scene.elements[i].raw["locked"] = .flag(false)
              scene.elements[i].touch()
            }
          }
        }
      }
      if !selection.isEmpty {
        Divider()
        actions
      }
    }
    .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 12)
    .sensoryFeedback(.selection, trigger: editor.width)
    .sensoryFeedback(.selection, trigger: editor.color)
    .sensoryFeedback(.selection, trigger: editor.fill)
    .sensoryFeedback(.selection, trigger: editor.grid)
  }

  private func heading(_ title: LocalizedStringKey, value: String?, color: String? = nil)
    -> some View
  {
    HStack(spacing: 5) {
      Text(title).font(.subheadline.weight(.semibold))
      Spacer(minLength: 4)
      if let color, color != "transparent" {
        Circle().fill(Color(cgColor: Ink.color(color))).frame(width: 10, height: 10)
          .overlay(Circle().strokeBorder(.primary.opacity(0.15)))
      }
      Text(value ?? String(localized: "Mixed")).font(.caption.monospacedDigit())
        .foregroundStyle(.secondary).lineLimit(1)
    }
  }

  private func palette(
    _ title: LocalizedStringKey, colors: [String], checkmark: Color, value: String?,
    select: @escaping (String) -> Void
  ) -> some View {
    VStack(spacing: 2) {
      heading(title, value: value.map(colorName), color: value)
      HStack(spacing: 0) {
        ForEach(colors, id: \.self) { hex in
          let selected = hex == value
          Button {
            select(hex)
          } label: {
            RoundedRectangle(cornerRadius: 9)
              .fill(Color(cgColor: Ink.color(hex)))
              .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.primary.opacity(0.14)))
              .frame(width: 31, height: 31)
              .overlay {
                if hex == "transparent" {
                  Image(systemName: "line.diagonal").foregroundStyle(.secondary)
                } else if selected {
                  Image(systemName: "checkmark").font(.footnote.bold())
                    .foregroundStyle(checkmark)
                }
                if selected {
                  RoundedRectangle(cornerRadius: 12).stroke(.tint, lineWidth: 2)
                    .frame(width: 37, height: 37)
                }
              }
              .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
          }
          .accessibilityLabel(Text("\(Text(title)) \(colorName(hex))"))
          .accessibilityAddTraits(selected ? .isSelected : [])
        }
      }.buttonStyle(.plain)
    }
  }

  private func colorName(_ hex: String) -> String {
    hex == "transparent" ? String(localized: "None") : hex.uppercased()
  }

  private func widths(_ value: Double?) -> some View {
    VStack(spacing: 8) {
      heading("Stroke width", value: value.map { String(localized: "\($0.formatted()) pt") })
      HStack(spacing: 0) {
        ForEach([1, 2, 3, 6], id: \.self) { n in
          let selected = value == Double(n)
          Button {
            editor.width = Double(n)
            editor.update { $0.raw["strokeWidth"] = .number(Double(n)) }
          } label: {
            Capsule().frame(width: 26, height: CGFloat(n))
              .foregroundStyle(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
              .frame(maxWidth: .infinity, minHeight: 44)
              .background {
                if selected {
                  RoundedRectangle(cornerRadius: 9).fill(.background)
                    .shadow(color: .black.opacity(0.12), radius: 2, y: 1).padding(3)
                }
              }.contentShape(Rectangle())
          }
          .accessibilityLabel("\(n) pt")
          .accessibilityAddTraits(selected ? .isSelected : [])
        }
      }.buttonStyle(.plain)
        .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
    }
  }

  private var menus: some View {
    let layout =
      dynamicTypeSize > .large
      ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
    return layout {
      Menu {
        if !StyleLibrary.shared.styles.isEmpty {
          ForEach(StyleLibrary.shared.styles) { preset in
            Button(preset.name) { editor.applyStyle(preset) }
          }
          Divider()
        }
        ForEach(DrawingStyle.strokes, id: \.self) { style in
          Button(LocalizedStringKey(style.capitalized)) {
            editor.update { $0.raw["strokeStyle"] = .string(style) }
          }
        }
        Divider()
        ForEach(DrawingStyle.fills, id: \.self) { style in
          Button(LocalizedStringKey(style.capitalized + " fill")) {
            editor.update { $0.raw["fillStyle"] = .string(style) }
          }
        }
        Divider()
        ForEach([0, 1, 2], id: \.self) { v in
          Button(String(localized: "Roughness") + " " + String(v)) {
            editor.update { $0.raw["roughness"] = .number(Double(v)) }
          }
        }
        Divider()
        ForEach([25, 50, 75, 100], id: \.self) { v in
          Button(String(localized: "Opacity") + " " + String(v) + "%") {
            editor.update { $0.raw["opacity"] = .number(Double(v)) }
          }
        }
      } label: {
        menuLabel("Style", symbol: "paintbrush")
      }
      Menu {
        Button("Group") { editor.group(true) }.disabled(editor.selected.count < 2)
        Button("Ungroup") { editor.group(false) }
        Divider()
        Button("Bring to Front") { editor.order(front: true) }
        Button("Send to Back") { editor.order(front: false) }
        Divider()
        Button("Lock") {
          editor.update { $0.raw["locked"] = .flag(true) }
          editor.selected = []
        }
      } label: {
        menuLabel("Arrange", symbol: "square.3.layers.3d")
      }
    }
    .buttonStyle(.plain).menuIndicator(.hidden)
    #if os(macOS)
      .menuStyle(.button)
    #endif
  }

  private func menuLabel(_ title: LocalizedStringKey, symbol: String) -> some View {
    HStack(spacing: 5) {
      Image(systemName: symbol).foregroundStyle(.tint)
      Text(title)
      Image(systemName: "chevron.down").font(.caption2.bold()).foregroundStyle(.secondary)
    }.font(.footnote.weight(.medium))
      .frame(maxWidth: .infinity, minHeight: 44)
      .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 12))
  }

  private var actions: some View {
    let layout =
      dynamicTypeSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 0))
    return layout {
      Button {
        editor.duplicate()
      } label: {
        actionLabel("Duplicate", symbol: "plus.square.on.square")
      }.keyboardShortcut("d")
      Button {
        editor.update { e in e.raw["angle"] = .number(e.n("angle") + .pi / 12) }
      } label: {
        actionLabel("Rotate", symbol: "rotate.right")
      }
      Button(role: .destructive) {
        editor.update { $0.raw["isDeleted"] = .flag(true) }
        editor.selected = []
      } label: {
        actionLabel("Delete", symbol: "trash").foregroundStyle(.red)
      }.keyboardShortcut(.delete, modifiers: [])
    }.buttonStyle(.plain)
  }

  private func actionLabel(_ title: LocalizedStringKey, symbol: String) -> some View {
    VStack(spacing: 5) {
      Image(systemName: symbol).font(.body)
      Text(title).font(.caption)
    }.frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
  }
}

extension Array where Element == DrawingCore.Element {
  // An empty selection uses the drawing defaults. A mixed selection has no active swatch.
  fileprivate func common<T: Equatable>(default fallback: T, _ read: (Element) -> T) -> T? {
    guard let first else { return fallback }
    let value = read(first)
    return dropFirst().allSatisfy { read($0) == value } ? value : nil
  }
}
