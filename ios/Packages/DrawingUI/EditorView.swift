import DrawingAgent
import DrawingCollaboration
import DrawingCore
import DrawingDocuments
import DrawingEditor
import DrawingProjects
import DrawingRenderer
import SwiftUI

extension Workspace {
  func agentPanel(_ ed: Editor) -> some View {
    AgentPanel(chat: m.chat, revision: ed.revision) { labels, revision in
      guard ed.revision == revision, ed === m.editor, !ed.readOnly else {
        throw DrawingError.changed
      }
      ed.insertFlow(labels)
    }
  }
  func editor(_ ed: Editor, _ p: Project) -> some View {
    @Bindable var model = m
    return NavigationStack {
      GeometryReader { proxy in
        let compact = proxy.size.width < 760
        if compact {
          Board(ed).sheet(isPresented: Binding(get: { m.agent }, set: { m.agent = $0 })) {
            agentPanel(ed).presentationDetents([.medium, .large]).presentationDragIndicator(
              .visible)
          }
        } else {
          let width = m.agent ? min(inspectorWidth, max(290, proxy.size.width - 490)) : 0
          HStack(spacing: 0) {
            Board(ed).frame(width: proxy.size.width - width)
            if m.agent {
              agentPanel(ed).frame(width: width).background(.background)
                .overlay(alignment: .leading) {
                  Divider().frame(width: 12).contentShape(Rectangle()).offset(x: -6)
                    .gesture(
                      DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .onChanged { value in
                          if resizeStart == nil { resizeStart = width }
                          inspectorWidth = max(
                            290,
                            min(
                              610, proxy.size.width - 490,
                              (resizeStart ?? width) - value.translation.width))
                        }.onEnded { _ in resizeStart = nil }
                    )
                    #if os(macOS)
                      .onHover { over in
                        if over { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
                      }
                    #endif
                }
            }
          }.frame(width: proxy.size.width, height: proxy.size.height)
        }
      }
      .navigationTitle(p.name)
      #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
      #endif
      .toolbar {
        ToolbarItem(placement: .navigation) {
          Button {
            ed.finishText()
            m.close()
          } label: {
            Label("Projects", systemImage: "chevron.left")
          }.disabled(m.saving)
        }
        ToolbarItemGroup(placement: .primaryAction) {
          Button {
            m.agent.toggle()
          } label: {
            Label("Agent", systemImage: "sparkles")
          }.disabled(ed.readOnly)
          Menu {
            Button("Drawing Styles", systemImage: "paintpalette") { m.panel = "Drawing Styles" }
            Button("Save") { ed.finishText(); m.run("Saving") { _ in try await m.save() } }.keyboardShortcut("s")
            Button("Copy Selection") { ed.copy() }.keyboardShortcut("c").disabled(
              ed.selected.isEmpty)
            Button("Paste") { ed.paste(ed.clipboard) }.keyboardShortcut("v").disabled(
              ed.clipboard.isEmpty || ed.readOnly || ed.editingText)
            Button("Insert Image") { m.picker = "Insert Image" }.disabled(ed.readOnly)
            Button("Import Library") { m.picker = "Import Library" }.disabled(ed.readOnly)
            Button("Export Selection as Library") {
              m.run("Exporting") { _ in
                let bytes = try DrawingLibrary(
                  elements: ed.scene.visible.filter { ed.selected.contains($0.id) }
                ).data()
                let url = URL.temporaryDirectory.appending(
                  path: UUID().uuidString + ".excalidrawlib")
                try bytes.write(to: url)
                shareURL = url
                m.panel = "Export"
              }
            }.disabled(ed.selected.isEmpty)
            ForEach(Files.Format.allCases, id: \.self) { fmt in
              Button(String(localized: "Export") + " " + fmt.rawValue.uppercased()) {
                m.run("Exporting") { _ in
                  let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
                  try FileManager.default.createDirectory(
                    at: dir, withIntermediateDirectories: true)
                  let url = dir.appending(path: p.name + "." + fmt.rawValue)
                  let bytes =
                    ed.readOnly && fmt == .excalidraw
                    ? try Files.read(p.url) : try Files.export(ed.scene, fmt)
                  try bytes.write(to: url)
                  shareURL = url
                  m.panel = "Export"
                }
              }
            }
            #if os(macOS)
              Button("Print…") {
                if let bytes = try? Files.export(ed.scene, .pdf), let image = NSImage(data: bytes) {
                  NSPrintOperation(view: NSImageView(image: image)).run()
                }
              }.keyboardShortcut("p")
            #endif
          } label: {
            Label("File", systemImage: "ellipsis.circle")
          }
          Button {
            m.action("Share", p)
          } label: {
            Label("Share", systemImage: "square.and.arrow.up")
          }.buttonStyle(.borderedProminent)
        }
      }
      .overlay(alignment: .bottomTrailing) {
        if ed.readOnly || m.saving {
          Text(LocalizedStringKey(ed.readOnly ? "Protected · Save a copy" : "Saving…")).font(.caption).padding(9)
            .background(.regularMaterial, in: Capsule()).padding()
        }
      }
    }.task(id: ed.revision) {
      guard m.dirty else { return }
      do {
        try await Task.sleep(for: .milliseconds(450))
        try Task.checkCancellation()
        try await m.save()
      } catch is CancellationError {} catch { m.error = error.localizedDescription }
    }
  }
  @ViewBuilder var panel: some View {
    @Bindable var model = m
    if m.panel == "Drawing Styles" {
      DrawingStyles()
    } else if m.panel == "Install Style", let style = m.incomingStyle {
      InstallStyle(style: style) { m.styleInstalled = true }
    } else if m.panel == "Room Access" || m.panel == "Live Room" {
      RoomView(
        invitation: m.panel == "Live Room" ? m.title : "",
        copy: m.panel == "Room Access" ? m.editor?.scene : nil, title: m.project?.name ?? String(localized: "Drawing")
      ) { scene in
        m.run("Saving copy") { lib in
          let p = try await lib.create(String(localized: "Room copy"), data: scene.data())
          try await m.open(p.id, lib)
        }
      }
      #if os(macOS)
        .frame(width: 910, height: 680)
      #endif
    } else if m.panel == "Welcome" {
      Welcome { draw in
        welcomed = true
        m.panel = ""
        if draw { m.create() }
      }
    } else {
      NavigationStack {
        VStack(spacing: 18) {
          switch m.panel {
          case "Rename Drawing", "New Collection", "Rename Collection":
            TextField("Name", text: $model.title).textFieldStyle(.roundedBorder)
            if m.panel == "New Collection" {
              Toggle("Sync with iCloud", isOn: $model.cloud).disabled(!m.cloudReady)
            }
            Button("Save") {
              let name = m.title
              let mode = m.panel
              m.panel = ""
              m.run("Saving") { lib in
                if mode == "Rename Drawing", let p = m.picked {
                  try await lib.rename(p.id, to: name)
                } else {
                  var l = m.label ?? CollectionLabel(name: name)
                  l.name = name
                  try await lib.label(l, cloud: m.cloud)
                }
              }
            }.buttonStyle(.borderedProminent).disabled(
              m.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          case "Add to Collection":
            ForEach(m.catalog.labels) { label in
              let on = m.picked.map { m.catalog.contains($0.id, in: label.id) } ?? false
              Button {
                let ids = m.picked.map { Set([$0.id]) } ?? m.selected
                m.panel = ""
                m.run("Updating") { lib in
                  for id in ids { try await lib.assign(id, label.id, !on) }
                  m.multi = false
                  m.selected = []
                }
              } label: {
                Label(label.name, systemImage: on ? "checkmark.circle.fill" : "folder")
              }
            }
            Button("New Collection") { m.action("New Collection") }
          case "Import from Excalidraw":
            Text(
              "In excalidraw.com, open the main menu and choose Save to disk. Choose the saved .excalidraw file here to import an independent copy."
            )
            Button("Import as Copy") {
              m.panel = ""
              m.picker = "Import as Copy"
            }
          case "Library":
            ScrollView {
              LazyVGrid(columns: [GridItem(.adaptive(minimum: 110))]) {
                ForEach(m.assets.indices, id: \.self) { i in
                  Button {
                    m.editor?.paste(m.assets[i].visible)
                    m.editor?.fit()
                    m.panel = ""
                  } label: {
                    if let image = Ink.render(m.assets[i], size: CGSize(width: 260, height: 180)) {
                      Image(decorative: image, scale: 2).resizable().scaledToFit()
                        .accessibilityLabel(String(localized: "Insert item") + " " + String(i + 1))
                    }
                  }
                }
              }
            }
          case "Export":
            if let url = shareURL {
              ShareLink(item: url) {
                Label(String(localized: "Share") + " " + url.lastPathComponent, systemImage: "square.and.arrow.up")
              }
              #if os(macOS)
                Button("Save As…") {
                  let panel = NSSavePanel()
                  panel.nameFieldStringValue = url.lastPathComponent
                  if panel.runModal() == .OK, let dest = panel.url {
                    do {
                      try Data(contentsOf: url).write(to: dest, options: .atomic)
                      m.panel = ""
                    } catch { m.error = error.localizedDescription }
                  }
                }
              #endif
            }
          case "Share":
            Image(systemName: "person.2.wave.2").font(.largeTitle).foregroundStyle(.indigo)
            Text("Live collaboration").font(.title2.bold())
            Text("A room uses a separate copy of your drawing. Your original stays here.")
              .multilineTextAlignment(.center)
            Button("Start Live Collaboration") { m.panel = "Room Access" }.buttonStyle(
              .borderedProminent)
            if let p = m.project {
              ShareLink(item: p.url) { Label("Share Drawing File", systemImage: "doc") }
            }
          default:
            Image(systemName: "person.2").font(.largeTitle)
            TextField("Invitation link", text: $model.title).textFieldStyle(.roundedBorder)
            Button("Join Room") {
              if let u = URL(string: m.title), u.host == base.host, u.scheme == base.scheme,
                u.path.hasPrefix("/r/")
              {
                m.title = u.lastPathComponent
                m.panel = "Live Room"
              } else {
                m.title = ""
              }
            }.buttonStyle(.borderedProminent)
          }
        }.padding(28).frame(maxWidth: .infinity, maxHeight: .infinity)
          .navigationTitle(LocalizedStringKey(m.panel)).toolbar { Button("Done") { m.panel = "" } }
      }
      #if os(macOS)
        .frame(width: 440, height: 370)
      #endif
    }
  }
  var base: URL {
    #if DEBUG
      URL(string: "http://localhost:3000")!
    #else
      URL(string: "https://draw.flowcy.app")!
    #endif
  }
}
