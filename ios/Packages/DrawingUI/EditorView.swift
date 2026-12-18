import DrawingAgent
import DrawingCollaboration
import DrawingCore
import DrawingDocuments
import DrawingEditor
import DrawingProjects
import DrawingRenderer
import SwiftUI

extension Model {
  /// Each turn keeps the selection and room version it started with. Remote merges
  /// update the room's counter without advancing the editor's local revision.
  func agentEdit(for ed: Editor) -> @MainActor (DrawingEdit, Int) throws -> Void {
    let room = live?.id
    let remote = live?.remoteRevision
    let selection = ed.selected
    return { [weak self] edit, revision in
      guard let self, ed === self.editor, ed.revision == revision, ed.selected == selection,
        self.live?.id == room, self.live?.remoteRevision == remote,
        !ed.interacting, !ed.readOnly, !ed.scene.protectedFile
      else { throw StaleAgentEdit() }
      switch edit {
      case .insert(let labels):
        ed.insertFlow(try DrawingAction.validatedLabels(labels))
      case .connect(let target):
        try ed.connectNodes(target)
      case .updateGraph(let target, let edits):
        try ed.updateGraph(target, edits: edits)
      case .rename(let labels):
        try ed.renameSelectedLabels(labels)
      case .add(let element):
        try ed.insertElement(element)
      case .change(let changes):
        try ed.changeSelection(changes)
      case .image(let data, let mimeType, let width):
        try ed.insertImage(data, mimeType: mimeType, width: width)
      }
    }
  }

  private struct StaleAgentEdit: LocalizedError {
    var errorDescription: String? { String(localized: "The drawing changed. Try your request again.") }
  }
}

extension Workspace {
  func agentPanel(_ ed: Editor, _ p: Project) -> some View {
    AgentPanel(
      chat: m.chat, revision: ed.revision, selectedLabels: ed.selectedLabels,
      selectedElements: ed.selectedKinds, insert: m.agentEdit(for: ed),
      export: { format in
        try exportFile(ed, p, Files.Format(rawValue: format.rawValue) ?? .excalidraw)
      })
  }

  /// Writes the drawing to a fresh temporary folder so each export keeps its own file.
  func exportFile(_ ed: Editor, _ p: Project, _ fmt: Files.Format) throws -> URL {
    let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let url = dir.appending(path: p.name + "." + fmt.rawValue)
    let bytes =
      ed.scene.protectedFile && fmt == .excalidraw
      ? try Files.read(p.url) : try Files.export(ed.scene, fmt)
    try bytes.write(to: url)
    return url
  }
  private var drawingTitlePlacement: ToolbarItemPlacement {
    #if os(macOS)
      .navigation
    #else
      .principal
    #endif
  }

  func editor(_ ed: Editor, _ p: Project) -> some View {
    NavigationStack {
      GeometryReader { proxy in
        let compact = proxy.size.width < 760
        if compact {
          sharedBoard(ed).sheet(isPresented: Binding(get: { m.agent }, set: { m.agent = $0 })) {
            agentPanel(ed, p).presentationDetents([.medium, .large]).presentationDragIndicator(
              .visible)
          }
        } else {
          let width = m.agent ? min(inspectorWidth, max(290, proxy.size.width - 490)) : 0
          HStack(spacing: 0) {
            sharedBoard(ed).frame(width: proxy.size.width - width)
            if m.agent {
              agentPanel(ed, p).frame(width: width).background(.background)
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
      // Extend only the paper color behind the toolbar. Keep tools and gestures inside the safe area.
      .background(Color(cgColor: Ink.color(ed.scene.background, dark: colorScheme == .dark)))
      .navigationTitle(p.name)
      #if os(macOS)
        .toolbar(removing: .title)
        .toolbarBackground(.hidden, for: .windowToolbar)
      #else
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
      #endif
      .toolbar {
        ToolbarItem(placement: .navigation) {
          Button {
            ed.finishText()
            m.close()
          } label: {
            Label("Projects", systemImage: "chevron.left")
          }.disabled(m.saving).help("Projects").tint(.primary)
        }
        #if os(macOS)
          ToolbarSpacer(.fixed, placement: .navigation)
        #endif
        ToolbarItem(placement: drawingTitlePlacement) {
          Menu {
            Button("Drawing Styles", systemImage: "paintpalette") { m.panel = "Drawing Styles" }
            Button("Save") { ed.finishText(); m.run("Saving") { _ in try await m.save() } }.keyboardShortcut("s")
            Divider()
            Button("Copy Selection") { ed.copy() }.keyboardShortcut("c").disabled(
              ed.selected.isEmpty)
            Button("Paste") { ed.paste(ed.clipboard) }.keyboardShortcut("v").disabled(
              ed.clipboard.isEmpty || ed.readOnly || ed.editingText)
            Button("Insert Image") { m.picker = "Insert Image" }.disabled(ed.readOnly)
            Divider()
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
            Divider()
            ForEach(Files.Format.allCases, id: \.self) { fmt in
              Button(String(localized: "Export") + " " + fmt.rawValue.uppercased()) {
                m.run("Exporting") { _ in
                  shareURL = try exportFile(ed, p, fmt)
                  m.panel = "Export"
                }
              }
            }
            #if os(macOS)
              Divider()
              Button("Print…") {
                if let bytes = try? Files.export(ed.scene, .pdf), let image = NSImage(data: bytes) {
                  NSPrintOperation(view: NSImageView(image: image)).run()
                }
              }.keyboardShortcut("p")
            #endif
          } label: {
            HStack(spacing: 6) {
              #if os(macOS)
                Image(systemName: "doc.richtext").font(.system(size: 12, weight: .semibold))
              #endif
              Text(p.name).lineLimit(1).truncationMode(.tail)
              Image(systemName: "chevron.down")
                .font(.caption2.bold()).foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary)
            #if os(macOS)
              .font(.body.weight(.medium))
              .frame(maxWidth: 220).fixedSize(horizontal: true, vertical: false)
            #else
              .font(.subheadline.weight(.semibold))
              .padding(.horizontal, 14)
              .frame(minHeight: 44)
              .glassEffect(.regular.interactive())
            #endif
          }
          #if os(iOS)
            .buttonStyle(.plain)
          #endif
          .tint(.primary)
          .menuIndicator(.hidden)
          .accessibilityIdentifier("drawing-file-menu")
          .accessibilityLabel(Text(verbatim: "\(p.name), \(String(localized: "File"))"))
          .help("File")
        }
        #if os(macOS)
          ToolbarSpacer(.flexible, placement: .primaryAction)
        #endif
        ToolbarItemGroup(placement: .primaryAction) {
          Button {
            m.agent.toggle()
          } label: {
            Label("Agent", systemImage: "sparkles")
          }
          .disabled(ed.readOnly)
          .tint(.primary)
          .help("Agent")
          .accessibilityAddTraits(m.agent ? .isSelected : [])
          if let live = m.live {
            #if os(macOS)
              RoomAvatars(live)
            #endif
            Menu {
              RoomActions(live)
              ShareLink(item: p.url) { Label("Share Drawing File", systemImage: "doc") }
            } label: {
              Label("Room members", systemImage: "person.2.fill")
            }.help("Room members").tint(.indigo)
          } else {
            Button {
              m.action("Share", p)
            } label: {
              Label("Share", systemImage: "square.and.arrow.up")
            }.help("Share").tint(.primary)
          }
        }
      }
      .sensoryFeedback(.selection, trigger: m.agent)
      .sensoryFeedback(.selection, trigger: m.panel) { _, panel in panel == "Share" }
      .overlay(alignment: .bottomTrailing) {
        if m.live == nil && (ed.readOnly || m.saving) {
          Text(LocalizedStringKey(ed.readOnly ? "Protected · Save a copy" : "Saving…")).font(.caption).padding(9)
            .background(.regularMaterial, in: Capsule()).padding()
        }
      }
    }.task(id: [ed.revision, m.live?.remoteRevision ?? 0]) {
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
    } else if m.panel == "Sign In" {
      SignInSheet()
    } else if m.panel == "Join Room" {
      JoinRoomSheet { m.join($0) }
    } else if m.panel == "Live Room" || m.panel == "Room Access" {
      AccountRequired {
        ProgressView("Connecting…")
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .task {
            if m.panel == "Live Room" { m.enterRoom(m.title) }
            else if m.panel == "Room Access" { m.startSharing() }
          }
      }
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
            Text("Share this drawing and approve each new device here. Your changes sync when you reconnect.")
              .multilineTextAlignment(.center)
            Button("Start Live Collaboration") {
              if Account.shared.isSignedIn { m.startSharing() }
              else { m.panel = "Room Access" }
            }.buttonStyle(.borderedProminent).disabled(m.editor?.readOnly != false)
            if let p = m.project {
              ShareLink(item: p.url) { Label("Share Drawing File", systemImage: "doc") }
            }
          default:
            EmptyView()
          }
        }.padding(28).frame(maxWidth: .infinity, maxHeight: .infinity)
          .navigationTitle(LocalizedStringKey(m.panel)).toolbar { Button("Done") { m.panel = "" } }
      }
      #if os(macOS)
        .frame(width: 440, height: 370)
      #endif
    }
  }
}
