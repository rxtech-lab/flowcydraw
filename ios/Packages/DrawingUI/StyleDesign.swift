import DrawingCore
import DrawingRenderer
import SwiftUI

struct ShapeDesign: View {
  @Binding var style: DrawingStyle
  @State private var editing = false

  var body: some View {
    LabeledContent("Node shape") {
      Menu(style.shapeName) {
        Button("Rectangle") { style.outline = nil }
        Button("Hexagon") { style.outline = DrawingStyle.hexagon }
        Button("Chevron") { style.outline = DrawingStyle.banner }
        Button("Ticket") { style.outline = DrawingStyle.ticket }
        Divider()
        Button("Edit outline…") { editing = true }
      }
    }
    .sheet(isPresented: $editing) {
      OutlineEditor(xy: style.outline ?? DrawingStyle.hexagon, style: $style)
    }
    .sensoryFeedback(.selection, trigger: style.outline)
  }
}

private struct OutlineEditor: View {
  @Environment(\.dismiss) private var dismiss
  @State var xy: [Int]
  @Binding var style: DrawingStyle
  @State private var selected = 0

  var body: some View {
    NavigationStack {
      VStack(spacing: 20) {
        Text("Drag a point to reshape the node. Add a point after the selected one.")
          .font(.callout).foregroundStyle(.secondary)
        GeometryReader { proxy in
          let size = proxy.size
          let indices = Array(stride(from: 0, to: xy.count, by: 2))
          ZStack {
            Path { path in
              path.addLines(indices.map { position($0, size) })
              path.closeSubpath()
            }.fill(Color.accentColor.opacity(0.12)).stroke(Color.accentColor, lineWidth: 2)
            ForEach(indices, id: \.self) { i in
              Circle().fill(i == selected ? Color.accentColor : Color.white)
                .stroke(Color.accentColor, lineWidth: 2)
                .frame(width: 15, height: 15).frame(width: 36, height: 36).contentShape(Rectangle())
                .position(position(i, size))
                .gesture(
                  DragGesture(minimumDistance: 0, coordinateSpace: .named("outline"))
                    .onChanged { change in
                      selected = i
                      guard size.width > 0, size.height > 0 else { return }
                      xy[i] = Int(
                        min(100, max(0, (100 * change.location.x / size.width).rounded())))
                      xy[i + 1] = Int(
                        min(100, max(0, (100 * change.location.y / size.height).rounded())))
                    })
            }
          }.coordinateSpace(name: "outline")
        }.aspectRatio(1.8, contentMode: .fit).padding(20)
          .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 18))
        HStack {
          Button("Add point", systemImage: "plus") {
            let next = (selected + 2) % xy.count
            let x = (xy[selected] + xy[next]) / 2
            let y = (xy[selected + 1] + xy[next + 1]) / 2
            selected += 2
            xy.insert(contentsOf: [x, y], at: selected)
          }.disabled(xy.count >= 48)
          Button("Remove point", systemImage: "minus") {
            xy.removeSubrange(selected...selected + 1)
            selected = max(0, selected - 2)
          }.disabled(xy.count <= 6)
        }.buttonStyle(.bordered)
      }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle("Custom shape")
        .toolbar {
          ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
          ToolbarItem(placement: .confirmationAction) {
            Button("Apply") {
              style.outline = xy
              dismiss()
            }.disabled(!DrawingStyle.validOutline(xy))
          }
        }
    }
    #if os(macOS)
      .frame(width: 510, height: 420)
    #endif
    .sensoryFeedback(.selection, trigger: selected)
  }
  private func position(_ i: Int, _ size: CGSize) -> CGPoint {
    CGPoint(x: size.width * Double(xy[i]) / 100, y: size.height * Double(xy[i + 1]) / 100)
  }
}

struct FontDesign: View {
  @Binding var style: DrawingStyle
  @State private var show = false
  @State private var query = ""

  var body: some View {
    Button {
      show = true
    } label: {
      LabeledContent("Installed font") {
        Text(style.fontName ?? String(localized: "Choose…")).lineLimit(1)
      }.contentShape(Rectangle())
    }.buttonStyle(.plain)
      .sheet(isPresented: $show) {
        NavigationStack {
          List {
            Button("Use standard font") {
              style.fontName = nil
              show = false
            }
            ForEach(
              Ink.installedFonts.filter {
                query.isEmpty || $0.localizedCaseInsensitiveContains(query)
              }, id: \.self
            ) { name in
              Button {
                style.fontName = name
                show = false
              } label: {
                HStack {
                  Text(name).font(.callout).lineLimit(1)
                  Spacer()
                  Text("Aa").font(.custom(name, size: 22))
                  if style.fontName == name {
                    Image(systemName: "checkmark").foregroundStyle(.tint)
                  }
                }.contentShape(Rectangle())
              }.buttonStyle(.plain)
            }
          }.searchable(text: $query).navigationTitle("Installed fonts")
            .toolbar {
              ToolbarItem(placement: .cancellationAction) { Button("Cancel") { show = false } }
            }
        }
        #if os(macOS)
          .frame(width: 460, height: 520)
        #endif
      }
      .sensoryFeedback(.selection, trigger: style.fontName)
    if let name = style.fontName {
      Text(
        Ink.installedFont(name) == nil
          ? "Font unavailable. The fallback font will be used."
          : "Only the font name is shared. Choose a fallback for other devices."
      )
      .font(.caption).foregroundStyle(.secondary)
    }
  }
}
