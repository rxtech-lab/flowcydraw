import DrawingCore
import DrawingDocuments
import DrawingRenderer
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
  static let drawingStyle = UTType(exportedAs: "app.flowcy.draw.style", conformingTo: .json)
}

struct StyleDocument: FileDocument {
  static var readableContentTypes: [UTType] { [.drawingStyle] }
  let style: DrawingStyle
  init(_ style: DrawingStyle) { self.style = style }
  init(configuration: ReadConfiguration) throws {
    style = try DrawingStyle(data: configuration.file.regularFileContents ?? Data())
  }
  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
    try FileWrapper(regularFileWithContents: style.data())
  }
  static func read(_ url: URL) throws -> DrawingStyle {
    let scope = url.startAccessingSecurityScopedResource()
    defer { if scope { url.stopAccessingSecurityScopedResource() } }
    guard
      try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max <= DrawingStyle.maxBytes
    else { throw DrawingStyle.Failure.invalid }
    return try DrawingStyle(data: Files.read(url))
  }
}

private struct StylePreview: View {
  @Environment(\.colorScheme) var scheme
  let style: DrawingStyle?
  var body: some View {
    let scene = DrawingStyle.preview(style)
    let dark = scheme == .dark
    Canvas { context, size in
      context.withCGContext { c in
        c.setFillColor(Ink.color(scene.background, dark: dark))
        c.fill(CGRect(origin: .zero, size: size))
        c.concatenate(Ink.fit(scene, size, padding: 10))
        Ink.draw(scene, in: c, dark: dark)
      }
    }
    .aspectRatio(4.4, contentMode: .fit)
    .clipShape(.rect(cornerRadius: 12))
    .overlay(RoundedRectangle(cornerRadius: 12).stroke(.secondary.opacity(0.2)))
    .accessibilityLabel("Flowchart preview")
  }
}

struct DrawingStyles: View {
  private let library = StyleLibrary.shared
  @Environment(\.dismiss) private var dismiss
  var embedded = false
  @State private var editing: DrawingStyle?
  @State private var deleting: DrawingStyle?
  @State private var installing: DrawingStyle?
  @State private var importing = false
  @State private var exporting = false
  @State private var document: StyleDocument?
  @State private var error: String?
  @State private var status: String?

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          Text(
            "Choose a default for new shapes, text and agent diagrams. Existing elements keep their style."
          )
          .foregroundStyle(.secondary)
          HStack {
            Button {
              var draft = library.active ?? DrawingStyle()
              draft.name = String(localized: "New Style")
              editing = library.unique(draft)
            } label: {
              Label("New Style", systemImage: "plus")
            }.buttonStyle(.borderedProminent)
            Button {
              importing = true
            } label: {
              Label("Import", systemImage: "square.and.arrow.down")
            }.buttonStyle(.bordered)
          }
          LazyVGrid(columns: [GridItem(.adaptive(minimum: 290), spacing: 16)], spacing: 16) {
            card(nil)
            ForEach(library.styles) { style in card(style) }
          }
        }.padding(22).frame(maxWidth: .infinity, alignment: .leading)
      }
      .navigationTitle("Drawing Styles")
      .toolbar {
        if !embedded {
          ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
        }
      }
      #if DEBUG
        .onAppear {
          let args = ProcessInfo.processInfo.arguments
          if args.contains("-Review") && args.contains("-EditStyle") {
            editing = library.styles.first
          }
        }
      #endif
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    #if os(macOS)
      .frame(minWidth: 680, idealWidth: 740, minHeight: 500, idealHeight: 590)
    #endif
    .sheet(item: $editing) { style in
      EditStyle(style: style, original: library.styles.first { $0 == style }) {
        status = String(localized: "Style saved")
      }
    }
    .sheet(item: $installing) { style in
      InstallStyle(style: style) { status = String(localized: "Style installed") }
    }
    .fileImporter(isPresented: $importing, allowedContentTypes: [.drawingStyle]) { result in
      do { installing = try StyleDocument.read(result.get()) } catch {
        self.error = error.localizedDescription
      }
    }
    .fileExporter(
      isPresented: $exporting, document: document, contentType: .drawingStyle,
      defaultFilename: document?.style.name
    ) { result in
      switch result {
      case .success: status = String(localized: "Style exported")
      case .failure(let failure): error = failure.localizedDescription
      }
    }
    .confirmationDialog(
      "Delete this style?",
      isPresented: Binding(
        get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting
    ) { style in
      Button("Delete", role: .destructive) {
        library.delete(style)
        status = String(localized: "Style deleted")
      }
    } message: {
      Text($0.name)
    }
    .alert("Drawing Styles", isPresented: Binding(get: { error != nil }, set: { _ in error = nil }))
    {
      Button("OK", role: .cancel) {}
    } message: {
      Text(error ?? "")
    }
    .overlay(alignment: .bottom) {
      if let status {
        Label(status, systemImage: "checkmark.circle.fill").padding()
          .background(.regularMaterial, in: Capsule()).padding()
          .task(id: status) {
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { self.status = nil }
          }
      }
    }
    .sensoryFeedback(.success, trigger: status) { _, next in next != nil }
  }

  private func card(_ style: DrawingStyle?) -> some View {
    let selected = library.active == style
    return VStack(spacing: 10) {
      Button {
        library.select(style)
        status = String(localized: "Default style updated")
      } label: {
        StylePreview(style: style)
      }.buttonStyle(.plain)
      HStack {
        Button {
          library.select(style)
          status = String(localized: "Default style updated")
        } label: {
          HStack {
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
              .foregroundStyle(selected ? Color.accentColor : .secondary)
            Text(style?.name ?? String(localized: "Classic")).font(.headline).lineLimit(1)
          }
        }.buttonStyle(.plain)
        Spacer()
        if let style {
          Menu {
            Button("Edit Style", systemImage: "pencil") { editing = style }
            Button("Export…", systemImage: "square.and.arrow.up") {
              document = StyleDocument(style)
              exporting = true
            }
            Divider()
            Button("Delete", systemImage: "trash", role: .destructive) { deleting = style }
          } label: {
            Image(systemName: "ellipsis.circle").frame(width: 28, height: 28)
          }
          .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel(
            "Style actions")
        } else {
          Color.clear.frame(width: 28, height: 28)
        }
      }.padding(.horizontal, 4)
    }.padding(12).background(.quaternary.opacity(0.45), in: .rect(cornerRadius: 18))
      .overlay(
        RoundedRectangle(cornerRadius: 18).stroke(
          selected ? Color.accentColor : .clear, lineWidth: 2))
  }
}

private struct EditStyle: View {
  @Environment(\.dismiss) private var dismiss
  @State var style: DrawingStyle
  let original: DrawingStyle?
  let saved: () -> Void
  @State private var error: String?

  var body: some View {
    NavigationStack {
      VStack(spacing: 0) {
        StylePreview(style: style).padding(.horizontal, 22).padding(.vertical, 10)
        Form {
          Section {
            TextField("Name", text: $style.name)
          }
          Section("Shapes") {
            ShapeDesign(style: $style)
            color("Stroke", $style.strokeColor)
            Toggle(
              "Transparent fill",
              isOn: Binding(
                get: { style.backgroundColor == "transparent" },
                set: { style.backgroundColor = $0 ? "transparent" : lastFill }))
            if style.backgroundColor != "transparent" {
              color("Fill", $style.backgroundColor)
              Picker("Fill pattern", selection: $style.fillStyle) {
                ForEach(DrawingStyle.fills, id: \.self) {
                  Text(LocalizedStringKey($0.capitalized)).tag($0)
                }
              }
            }
            Stepper("Stroke width · \(style.strokeWidth) pt", value: $style.strokeWidth, in: 1...6)
            Picker("Stroke pattern", selection: $style.strokeStyle) {
              ForEach(DrawingStyle.strokes, id: \.self) {
                Text(LocalizedStringKey($0.capitalized)).tag($0)
              }
            }
            Picker("Roughness", selection: $style.roughness) {
              Text("Smooth").tag(0)
              Text("Sketch").tag(1)
              Text("Rough").tag(2)
            }
            if style.outline == nil { Toggle("Rounded corners", isOn: $style.rounded) }
          }
          Section("Text") {
            color("Text color", $style.textColor)
            FontDesign(style: $style)
            Picker(style.fontName == nil ? "Font" : "Fallback font", selection: $style.fontFamily) {
              ForEach(DrawingStyle.fonts.keys.sorted(), id: \.self) { key in
                Text(DrawingStyle.fonts[key]!).tag(key)
              }
            }
            Stepper("Font size · \(style.fontSize) pt", value: $style.fontSize, in: 12...36)
          }
        }.formStyle(.grouped)
      }.frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle(original == nil ? "New Style" : "Edit Style")
        .toolbar {
          ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
          ToolbarItem(placement: .confirmationAction) {
            Button("Save") {
              do {
                try StyleLibrary.shared.save(style, replacing: original)
                if original == nil { StyleLibrary.shared.select(style) }
                saved()
                dismiss()
              } catch { self.error = error.localizedDescription }
            }.disabled(!style.valid)
          }
        }
    }
    #if os(macOS)
      .frame(width: 520, height: 640)
    #endif
    .onChange(of: style.backgroundColor, initial: true) { _, color in
      if color != "transparent" { lastFill = color }
    }
    .sensoryFeedback(.selection, trigger: style.fontFamily)
    .alert("Drawing Styles", isPresented: Binding(get: { error != nil }, set: { _ in error = nil }))
    {
      Button("OK", role: .cancel) {}
    } message: {
      Text(error ?? "")
    }
  }

  @State private var lastFill = "#ccf5ea"
  private func color(_ title: LocalizedStringKey, _ value: Binding<String>) -> some View {
    ColorPicker(
      title,
      selection: Binding(
        get: { Ink.color(value.wrappedValue) },
        set: { cg in
          guard
            let components = cg.converted(
              to: CGColorSpace(name: CGColorSpace.sRGB)!,
              intent: .defaultIntent, options: nil)?.components, components.count >= 3
          else { return }
          value.wrappedValue =
            "#"
            + components.prefix(3).map {
              String(format: "%02x", Int((min(1, max(0, $0)) * 255).rounded()))
            }.joined()
        }), supportsOpacity: false)
  }
}

struct InstallStyle: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(\.colorScheme) private var scheme
  let style: DrawingStyle
  var installed: () -> Void = {}
  @State private var activate = true
  @State private var error: String?
  @State private var previewScheme: ColorScheme?

  private var dark: Bool { (previewScheme ?? scheme) == .dark }
  private var missing: Bool { style.fontName.map { Ink.installedFont($0) == nil } ?? false }

  var body: some View {
    let candidate = StyleLibrary.shared.unique(style)
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          HStack(spacing: 12) {
            let ink = Color(cgColor: Ink.color(style.strokeColor, dark: scheme == .dark))
            Image(systemName: "paintpalette.fill").font(.title2).foregroundStyle(ink)
              .frame(width: 44, height: 44).background(
                ink.opacity(0.14), in: .rect(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 3) {
              Text(candidate.name).font(.title2.bold()).lineLimit(2)
              Text("FlowcyDraw Style").font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            Picker(
              "Preview appearance",
              selection: Binding(get: { dark }, set: { previewScheme = $0 ? .dark : .light })
            ) {
              Image(systemName: "sun.max").tag(false).accessibilityLabel("Light")
              Image(systemName: "moon").tag(true).accessibilityLabel("Dark")
            }.labelsHidden().pickerStyle(.segmented).fixedSize()
          }
          StylePreview(style: style).environment(\.colorScheme, dark ? .dark : .light)
          ViewThatFits(in: .horizontal) {
            HStack(spacing: 18) {
              details.fixedSize()
              Spacer()
              colors
            }
            VStack(alignment: .leading, spacing: 10) {
              details
              colors
            }
          }
          Divider()
          HStack {
            VStack(alignment: .leading, spacing: 4) {
              Text("Use as default").font(.headline)
              Text("Apply to new shapes, text and agent diagrams.")
                .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("Use as default", isOn:$activate).labelsHidden().toggleStyle(.switch)
          }
          if missing {
            Label("Font unavailable. The fallback font will be used.", systemImage: "textformat")
              .foregroundStyle(.secondary).font(.callout)
          }
          if candidate.name != style.name {
            Label(
              "A style with this name already exists. This copy will have a new name.",
              systemImage: "doc.on.doc"
            )
            .font(.callout).foregroundStyle(.secondary)
          }
        }.padding(.horizontal, 24).padding(.vertical, 20).frame(
          maxWidth: .infinity, alignment: .leading)
      }.frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle("Install Style")
        #if os(iOS)
          .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
          ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
          ToolbarItem(placement: .confirmationAction) {
            Button("Install") {
              do {
                try StyleLibrary.shared.save(candidate)
                if activate { StyleLibrary.shared.select(candidate) }
                installed()
                dismiss()
              } catch { self.error = error.localizedDescription }
            }.keyboardShortcut(.defaultAction)
          }
        }
    }
    #if os(macOS)
      .frame(width: 560, height: 378 + (candidate.name == style.name ? 0 : 46) + (missing ? 38 : 0))
    #else
      .presentationDetents([.height(490), .large])
    #endif
    .sensoryFeedback(.selection, trigger: activate)
    .sensoryFeedback(.selection, trigger: previewScheme)
    .alert("Drawing Styles", isPresented: Binding(get: { error != nil }, set: { _ in error = nil }))
    {
      Button("OK", role: .cancel) {}
    } message: {
      Text(error ?? "")
    }
  }

  private var details: some View {
    HStack(spacing: 16) {
      Label(style.shapeName, systemImage: "square.on.circle")
      Label("\(style.fontTitle) · \(style.fontSize) pt", systemImage: "textformat")
    }.font(.callout).foregroundStyle(.secondary)
  }
  private var colors: some View {
    HStack(spacing: 6) {
      ForEach([style.strokeColor, style.backgroundColor, style.textColor].indices, id: \.self) {
        i in
        let hex = [style.strokeColor, style.backgroundColor, style.textColor][i]
        Circle().fill(Color(cgColor: Ink.color(hex, dark: dark))).frame(width: 18, height: 18)
          .overlay(Circle().stroke(.secondary.opacity(0.3)))
          .overlay { if hex == "transparent" { Image(systemName: "line.diagonal").font(.caption) } }
          .help(hex).accessibilityLabel(hex)
      }
    }
  }
}
