import DrawingAgent
import DrawingCollaboration
import DrawingCore
import DrawingDocuments
import DrawingEditor
import DrawingProjects
import DrawingThumbnails
import SwiftUI
import UniformTypeIdentifiers

@MainActor @Observable final class Model {
  #if DEBUG
    // All tabs in one review session need to resolve the same sample project IDs.
    private static let reviewRoot = URL.cachesDirectory.appending(path: "Review-\(UUID().uuidString)")
  #endif
  var library: Library?
  var catalog = Catalog()
  var error = ""
  var busy = ""
  var filter = "Projects"
  var query = ""
  var project: Project?
  var editor: Editor?
  var live: RoomSession?
  var remoteSaved = 0
  var panel = ""
  var incomingStyle: DrawingStyle?
  var styleInstalled = false
  var title = ""
  var picked: Project?
  var label: CollectionLabel?
  var picker = ""
  var assets = [DrawingCore.Scene]()
  var types: [UTType] {
    switch picker {
    case "Add Folder": [.folder]
    case "Insert Image": [.png, .jpeg, .webP]
    case "Import Library": [.excalidrawLibrary, .json]
    default: [.excalidraw, .json]
    }
  }
  var askDelete = ""
  var cloudReady = false
  var checkingCloud = false
  var queuedURLs = [URL]()
  var saving = false
  var saved = 0
  var selected = Set<String>()
  var tab = 0
  var multi = false
  var agent = false
  var chat = DrawingChat(preferences: .standard)
  var alertLink: URL?
  var dirty: Bool { editor != nil && (editor?.revision != saved || (live?.remoteRevision ?? 0) != remoteSaved) }
  func run(_ text: String, _ action: @escaping @MainActor (Library) async throws -> Void) {
    guard let library else { return }
    Task {
      busy = text
      defer { busy = "" }
      do {
        try await action(library)
        catalog = try await library.catalog()
        if cloudReady { Task { await syncCloud(library) } }
      } catch { self.error = error.localizedDescription }
    }
  }
  func start(_ requested: String?) async {
    if library != nil { return }
    do {
      var root = DrawingStorage.applicationSupport.appending(path: "FlowcyDraw")
      #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        let review = args.contains("-Review")
        if let key = args.firstIndex(of: "-UITestLibrary"), args.count > key + 1,
          let id = UUID(uuidString: args[key + 1])
        {
          root = URL.cachesDirectory.appending(path: "UITest-" + id.uuidString)
        }
        if review { root = Self.reviewRoot }
      #endif
      let lib = try Library(root: root)
      library = lib
      #if DEBUG
        if review, try await lib.catalog().projects.isEmpty {
          let group = CollectionLabel(name: "Product design")
          try await lib.label(group)
          for name in ["Studio sign in", "Coffee ritual", "Release roadmap"] {
            guard let file = Bundle.main.url(forResource: name, withExtension: "excalidraw") else {
              continue
            }
            var p = try await lib.create(name, data: Data(contentsOf: file))
            let (_, scene) = try await lib.open(p.id)
            p = try await lib.save(p.id, scene: scene, expected: p.revision)
            try await lib.assign(p.id, group.id, true)
          }
        }
      #endif
      catalog = try await lib.catalog()
      if let requested { try await open(requested, lib) }
      #if DEBUG
        if review, args.contains("-Canvas"), let id = catalog.projects.first?.id {
          try await open(id, lib)
          agent = args.contains("-Agent")
          if args.contains("-Share") { panel = "Share" }
          if args.contains("-ReviewRequest"), let editor, let project {
            live = try await RoomSession.reviewRequest(editor, title: project.name, root: root)
          }
        }
      #endif
      #if DEBUG
        if review && args.contains("-ReviewAddCollection") {
          try await lib.label(CollectionLabel(name: "Sketches"))
          if args.contains("-ReviewCloud") {
            await lib.prepareReviewCloud()
            try await lib.label(CollectionLabel(name: "Roadmaps"), cloud: true)
          }
          catalog = try await lib.catalog()
          action("Add to Collection", catalog.projects.first)
        }
        if review && args.contains("-ReviewNewCollection") {
          action("New Collection")
          title = "Sketches"
        }
        if review && args.contains("-ReviewMoveCollection"), let group = catalog.labels.first {
          action("Move to iCloud", nil, group)
        }
        if review && args.contains("-Styles") { panel = "Drawing Styles" }
        if review && args.contains("-JoinRoom") { panel = "Join Room" }
        if review && args.contains("-SignIn") { panel = "Sign In" }
      #endif
      if !queuedURLs.isEmpty {
        let urls = queuedURLs
        queuedURLs = []
        receive(urls, as: "Open Drawing")
      }
      await sync()
    } catch { self.error = error.localizedDescription }
  }
  private func syncCloud(_ library: Library) async {
    #if DEBUG
      let args = ProcessInfo.processInfo.arguments
      if args.contains("-Review") || args.contains("-UITestLibrary") {
        if args.contains("-ReviewCloud") {
          await library.prepareReviewCloud()
          cloudReady = await library.cloudReady
        }
        return
      }
    #endif
    guard Bundle.main.object(forInfoDictionaryKey: "CloudEnabled") as? String == "YES" else { return }
    checkingCloud = true
    defer { checkingCloud = false }
    do {
      try await library.connectCloud()
      cloudReady = await library.cloudReady
      try await library.syncChanges()
    } catch {
      // A failed fetch (including an empty development schema) doesn't disable Drive.
      if (try? await library.pendingCount()) ?? 0 > 0 {
        self.error = String(localized: "iCloud sync is pending. Use Refresh to try again.")
      }
    }
    cloudReady = await library.cloudReady
    if let updated = try? await library.catalog() { catalog = updated }
  }

  func sync() async {
    guard let library else { return }
    await syncCloud(library)
    do {
      try await library.refresh()
      catalog = try await library.catalog()
    } catch { self.error = error.localizedDescription }
  }
  func open(_ id: String, _ lib: Library) async throws {
    editor?.finishText()
    try await save()
    let (p, s) = try await lib.open(id)
    if p.roomID != nil {
      await Account.shared.restore()
      guard let device = Account.shared.roomDevice, device == p.roomDevice else {
        throw DrawingError.permission
      }
    }
    let ed = Editor(scene: s, shared: p.roomID != nil)
    let session = p.roomID.map { RoomSession(editor: ed, room: $0, device: p.roomDevice) }
    display(p, ed, session)
  }

  func display(_ p: Project, _ ed: Editor, _ session: RoomSession?) {
    project = p
    chat.stop()
    chat = DrawingChat(storage: chatStorage(p.id), preferences: .standard)
    editor = ed
    live = session
    saved = ed.revision
    remoteSaved = session?.remoteRevision ?? 0
    agent = false
  }
  /// Each document keeps its own agent chat in the library on this device.
  private func chatStorage(_ id: String) -> ChatStorage? {
    guard let library else { return nil }
    return ChatStorage(
      load: { try? await library.chat(id) },
      save: { data in try? await library.saveChat(id, data) })
  }
  func save() async throws {
    live?.stageChanges()
    while saving { try await Task.sleep(for: .milliseconds(40)) }
    guard let lib = library, let ed = editor, var p = project, dirty else { return }
    saving = true
    defer { saving = false }
    repeat {
      let rev = ed.revision
      let remote = live?.remoteRevision ?? 0
      p = try await lib.save(
        p.id, scene: ed.committedScene, expected: p.revision, remote: rev == saved)
      guard editor === ed else { return }
      saved = rev
      remoteSaved = remote
      project = p
    } while dirty
    catalog = try await lib.catalog()
  }
  func close() {
    run("Saving") { _ in
      try await self.save()
      self.project = nil
      self.live = nil
      self.chat.stop()
      self.chat = DrawingChat(preferences: .standard)
      self.editor = nil
      self.agent = false
    }
  }
  func action(_ name: String, _ p: Project? = nil, _ l: CollectionLabel? = nil) {
    title = l?.name ?? p?.name ?? ""
    picked = p
    label = l
    panel = name
  }
  func create() {
    run("Creating") { lib in
      let p = try await lib.create(
        String(localized: "Untitled scene"),
        cloud: self.catalog.labels.first { $0.id == self.filter }?.cloudAccount != nil)
      if self.catalog.labels.contains(where: { $0.id == self.filter }) {
        try await lib.assign(p.id, self.filter, true)
      }
      try await self.open(p.id, lib)
    }
  }
  func receive(_ urls: [URL], as mode: String) {
    guard library != nil else {
      queuedURLs += urls
      return
    }
    run("Reading drawings") { lib in
      for u in urls {
        if !u.isFileURL {
          if let id = RoomInvitation.identifier(in: u.absoluteString) {
            self.join(id)
          }
          continue
        }
        if mode == "Insert Image" || mode == "Import Library" {
          let scope = u.startAccessingSecurityScopedResource()
          defer { if scope { u.stopAccessingSecurityScopedResource() } }
          let bytes = try Files.read(u)
          if mode == "Import Library" {
            self.assets = try DrawingLibrary(data: bytes).scenes()
            self.panel = "Library"
          } else if let ed = self.editor {
            var scene = ed.scene
            let p = ed.position(.init(x: ed.size.width * 0.35, y: ed.size.height * 0.35))
            try Files.insertImage(bytes, at: p, into: &scene)
            ed.change { $0 = scene }
          }
          continue
        }
        if mode == "Locate", let picked = self.picked {
          try await lib.locate(picked.id, u)
          continue
        }
        if mode == "Import as Copy" || mode == "Import to iCloud" {
          let scope = u.startAccessingSecurityScopedResource()
          defer { if scope { u.stopAccessingSecurityScopedResource() } }
          let p = try await lib.create(
            u.deletingPathExtension().lastPathComponent, data: Files.read(u),
            cloud: mode == "Import to iCloud")
          if self.catalog.labels.contains(where: { $0.id == self.filter }) {
            try await lib.assign(p.id, self.filter, true)
          }
          try await self.open(p.id, lib)
          continue
        }
        let label = self.catalog.labels.first { $0.id == self.filter }?.id
        let list = try await lib.discover(u, label: label)
        if mode == "Open Drawing", let p = list.first { try await self.open(p.id, lib) }
      }
    }
  }
  var accessibleProjects: [Project] {
    let device = Account.shared.roomDevice
    return catalog.projects.filter {
      $0.roomID == nil || (device != nil && $0.roomDevice == device)
    }
  }
  var projects: [Project] {
    accessibleProjects.filter { p in
      guard (filter == "Trash") == (p.trashed != nil) else { return false }
      if p.roomID != nil && filter == "Private" { return false }
      let names = catalog.collections(for: p.id).map(\.name)
      guard
        query.isEmpty
          || ([p.name, p.search] + names).joined(separator: " ").localizedCaseInsensitiveContains(
            query)
      else { return false }
      if filter == "Shared" { return p.roomID != nil }
      return ["Projects", "All Projects", "Private", "Trash", "Recent Activity"].contains(filter)
        || names.isEmpty && filter == "Unfiled" || catalog.contains(p.id, in: filter)
    }
  }
}

public struct Workspace: View {
  @State var m = Model()
  @State var inspectorWidth: CGFloat = 390
  @State var resizeStart: CGFloat?
  @Environment(\.scenePhase) private var phase
  @Environment(\.colorScheme) var colorScheme
  @Environment(\.openURL) var openURL
  @Environment(\.openWindow) var openWindow
  @AppStorage("welcomed") var welcomed = false
  @State var focus = false
  @State private var roomRefresh = 0
  @State var shareURL: URL?
  private let requested: String?
  public init(project: String? = nil) { requested = project }
  private var workspaceContent: some View {
    ZStack {
      if let e = m.editor, let p = m.project {
        editor(e, p).id(p.id)
      } else if let live = m.live {
        JoiningRoom(live).overlay(alignment: .topLeading) {
          Button("Cancel") { m.live = nil }.padding()
        }
      } else {
        dashboard
      }
    }
    .disabled(!m.busy.isEmpty)
    .tint(Color(red: 0.35, green: 0.29, blue: 0.76))
    .task { await Account.shared.restore() }
    .task(id: Account.shared.isSignedIn) { await m.syncClosedRooms() }
    .task(id: m.live.map { $0.id.uuidString + "/" + String($0.retry) }) {
      guard let live = m.live else { return }
      await live.connect()
    }
    .onChange(of: m.live?.editor != nil) { _, ready in
      if ready, let session = m.live, m.editor == nil {
        m.run("Opening") { try await m.openJoined(session, $0) }
      }
    }
    .task { await startWorkspace() }
  }

  private func startWorkspace() async {
    await m.start(requested)
    guard !welcomed, requested == nil, m.editor == nil, m.live == nil, m.panel.isEmpty else { return }
    let args = ProcessInfo.processInfo.arguments
    if !args.contains("-Review") && !args.contains("-SkipWelcome") { m.panel = "Welcome" }
  }

  public var body: some View {
    workspaceContent
    .overlay(alignment: .bottom) {
      if m.styleInstalled {
        Label("Style installed", systemImage: "checkmark.circle.fill").padding()
          .background(.regularMaterial, in: Capsule()).padding()
          .task {
            try? await Task.sleep(for: .seconds(2))
            m.styleInstalled = false
          }
      }
    }
    .sensoryFeedback(.success, trigger: m.styleInstalled) { _, next in next }
    .onChange(of: phase) { _, p in
      if p == .active && m.editor == nil {
        Task { await m.sync() }
      } else if p == .background && m.dirty {
        m.live?.stageChanges()
        m.run("Saving") { _ in try await m.save() }
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: .NSUbiquityIdentityDidChange)) { _ in
      m.cloudReady = false
      Task { await m.sync() }
    }
    .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { event in
      if let url = event.webpageURL { m.receive([url], as: "Join Room") }
    }
    .onOpenURL { url in
      if url.scheme == "flowcydraw", url.host == "signed-in" { return }
      if url.isFileURL && url.pathExtension.lowercased() == "flowcystyle" {
        do {
          m.incomingStyle = try StyleDocument.read(url)
          m.panel = "Install Style"
        } catch {
          m.panel = ""
          m.error = error.localizedDescription
        }
      } else {
        m.panel = ""
        m.receive([url], as: "Open Drawing")
      }
    }
    .fileImporter(
      isPresented: Binding(get: { !m.picker.isEmpty }, set: { _ in }), allowedContentTypes: m.types,
      allowsMultipleSelection: false
    ) { result in
      let mode = m.picker
      m.picker = ""
      if case .success(let urls) = result { m.receive(urls, as: mode) }
    } onCancellation: {
      m.picker = ""
    }
    .sheet(isPresented: Binding(get: { !m.panel.isEmpty }, set: { if !$0 { m.panel = "" } })) {
      panel
    }
    .alert(
      "FlowcyDraw", isPresented: Binding(get: { !m.error.isEmpty }, set: { _ in m.error = "" })
    ) {
      if m.dirty {
        Button("Save a Copy") {
          m.run("Saving copy") { lib in
            if let ed = m.editor {
              let p = try await lib.create(String(localized: "Recovered drawing"), data: ed.scene.data())
              m.saved = ed.revision
              try await m.open(p.id, lib)
            }
          }
        }
      }
      Button("OK", role: .cancel) {}
    } message: {
      Text(m.error)
    }
    .confirmationDialog(
      LocalizedStringKey(m.askDelete),
      isPresented: Binding(get: { !m.askDelete.isEmpty }, set: { _ in m.askDelete = "" }),
      titleVisibility: .visible
    ) {
      Button(LocalizedStringKey(m.askDelete), role: .destructive) { confirm() }
    }
    .overlay {
      if !m.busy.isEmpty {
        ProgressView(LocalizedStringKey(m.busy)).padding(24).background(
          .regularMaterial, in: RoundedRectangle(cornerRadius: 18))
      }
    }
    .sensoryFeedback(.success, trigger: m.saved)
    .sensoryFeedback(.selection, trigger: m.editor != nil)
    .sensoryFeedback(.selection, trigger: m.filter)
    .sensoryFeedback(.selection, trigger: m.panel) { _, panel in
      ["Sign In", "Join Room", "Live Room", "New Collection", "Rename Collection", "Move to iCloud"].contains(panel)
    }
  }
  func confirm() {
    let action = m.askDelete
    let p = m.picked
    let l = m.label
    m.run(action) { lib in
      if var l, action == "Delete Collection" {
        l.deleted = true
        try await lib.label(l)
        m.filter = "Projects"
      } else if let p {
        switch action {
        case "Remove from Projects": try await lib.forget(p.id)
        case "Delete Now": try await lib.purge(p.id)
        case "Confirm replacement": try await lib.locate(p.id, p.url)
        default: try await lib.trash(p.id)
        }
      }
    }
  }
  @ViewBuilder var dashboard: some View {
    #if os(iOS)
      if UIDevice.current.userInterfaceIdiom == .phone {
        @Bindable var model = m
        TabView(selection: $model.tab) {
          Tab("Projects", systemImage: "square.grid.2x2", value: 0) { NavigationStack { content } }
          Tab("Collections", systemImage: "folder", value: 1) {
            NavigationStack { sidebar }
          }
          Tab("Activity", systemImage: "clock", value: 2) {
            NavigationStack { activity.navigationTitle("Recent Activity") }
          }
        }
      } else {
        split
      }
    #else
      split
    #endif
  }
  var split: some View {
    NavigationSplitView {
      sidebar.navigationSplitViewColumnWidth(min: 216, ideal: 244, max: 320)
    } detail: {
      content
    }
  }
  var sidebar: some View {
    #if os(macOS)
      ProjectSidebar(model: m).safeAreaBar(edge: .bottom, spacing: 0) {
        AccountSection { m.panel = "Sign In" }
          .padding(.horizontal, 16).padding(.vertical, 10)
          .overlay(alignment: .top) { Divider().padding(.horizontal, 12) }
      }
    #else
      VStack(spacing: 0) {
        ProjectSidebar(model: m)
          .navigationTitle(UIDevice.current.userInterfaceIdiom == .phone ? "Collections" : "FlowcyDraw")
        AccountSection { m.panel = "Sign In" }
          .padding(.horizontal, 16).padding(.vertical, 8)
          .glassEffect(.regular.interactive())
          .padding(.horizontal, 16).padding(.vertical, 8)
      }
      .background(UIDevice.current.userInterfaceIdiom == .phone ? Color(uiColor: .systemGroupedBackground) : .clear)
    #endif
  }
  private var sharedDrawings: some View {
    let rooms = m.accessibleProjects.reduce(into: [String: Project]()) { rooms, project in
      if let id = project.roomID, project.trashed == nil, rooms[id] == nil {
        rooms[id] = project
      }
    }
    return RoomLibrary(
      offline: rooms.map { ($0.key, $0.value.name, $0.value.modified) }, query: m.query,
      preview: { id in rooms[id].map { Thumbnail(project: $0) } },
      join: { m.action("Join Room") },
      open: { m.join("room-" + $0) }
    )
    .id(roomRefresh)
    .background { Dots() }
  }

  var content: some View {
    @Bindable var model = m
    let title = m.catalog.labels.first { $0.id == m.filter }?.name ?? NSLocalizedString(m.filter, comment: "")
    return GeometryReader { g in
      if m.filter == "Shared" {
        sharedDrawings
      } else if m.filter == "Recent Activity" {
        activity
      } else {
        ScrollView {
          VStack(alignment: .leading, spacing: 24) {
            if m.filter == "Projects" && m.query.isEmpty {
              let edited = m.projects.filter { $0.edited != nil }.sorted {
                $0.edited! > $1.edited!
              }
              let visits = m.projects.filter { $0.opened != nil }.sorted {
                $0.opened! > $1.opened!
              }
              if !edited.isEmpty {
                section(String(localized: "Recently Modified by You"), Array(edited.prefix(6)), true)
              }
              if !visits.isEmpty {
                section(String(localized: "Recently Visited by You"), Array(visits.prefix(6)), true)
              }
            }
            if !m.projects.isEmpty {
              section(m.filter == "Projects" ? String(localized: "All Projects") : title, m.projects, false)
            } else {
              empty.padding(.top, max(20, g.size.height * 0.14)).frame(maxWidth: .infinity)
            }
          }.padding(g.size.width < 600 ? 16 : 28)
        }.background { Dots() }
      }
    }
    .navigationTitle(title)
    .background { Button("Find") { focus = true }.keyboardShortcut("f").hidden() }
    .searchable(
      text: $model.query, isPresented: $focus,
      prompt: m.filter == "Shared" ? Text("Search shared drawings") : Text("Search drawings and collections"))
    .toolbar {
      if m.filter != "Shared" {
        Button {
          focus = true
        } label: {
          Label("Open Quickly", systemImage: "magnifyingglass")
        }.keyboardShortcut("o", modifiers: [.command, .shift])
      }
      if m.multi && m.filter != "Shared" {
        Button("Add (\(m.selected.count))") { m.action("Add to Collection") }.disabled(
          m.selected.isEmpty)
      }
      Menu {
        if m.filter == "Shared" {
          Button("Open Quickly") { focus = true }.keyboardShortcut("o", modifiers: [.command, .shift])
        } else {
          Button(LocalizedStringKey(m.multi ? "Done Selecting" : "Select Drawings")) {
            m.multi.toggle()
            m.selected = []
          }
        }
        Divider()
        Button("Open Drawing") { m.picker = "Open Drawing" }
        Button("Add Folder") { m.picker = "Add Folder" }
        Divider()
        Button("Import as Copy") { m.picker = "Import as Copy" }
        Button("Import to iCloud") { m.picker = "Import to iCloud" }.disabled(!m.cloudReady)
        Button("Import from Excalidraw") { m.panel = "Import from Excalidraw" }
        Divider()
        Button("Join Room") { m.action("Join Room") }
        Button("New Collection") { m.action("New Collection") }
        if let label = m.catalog.labels.first(where: { $0.id == m.filter }), label.cloudAccount == nil {
          Button("Move to iCloud") { m.action("Move to iCloud", nil, label) }
        }
        Divider()
        Button("Drawing Styles") { m.panel = "Drawing Styles" }
        Button("Refresh") {
          if m.filter == "Shared" { roomRefresh += 1 }
          Task { await m.sync() }
        }
        Button("Replay Welcome") { m.panel = "Welcome" }
      } label: {
        Label("More", systemImage: "ellipsis.circle")
      }
      Button {
        m.create()
      } label: {
        Label("Start Drawing", systemImage: "plus")
      }.buttonStyle(.borderedProminent)
    }
    .dropDestination(for: URL.self) { items, _ in
      m.receive(items, as: "Add Folder")
      return true
    }
  }
  var empty: some View {
    VStack(spacing: 16) {
      Image(systemName: m.filter == "Trash" ? "trash" : "square.and.pencil").font(
        .system(size: 48, weight: .light)
      ).foregroundStyle(.indigo)
      Text(LocalizedStringKey(
        m.query.isEmpty
          ? (m.filter == "Projects" ? "Your ideas start here" : "No drawings here yet")
          : "No matching drawings"
      )).font(.custom("ChalkboardSE-Bold", size: 24))
      if m.query.isEmpty && m.filter != "Trash" {
        if m.filter == "Shared" {
          Button("Join Room") { m.action("Join Room") }
        } else {
          Button("Start Drawing") { m.create() }.buttonStyle(.borderedProminent).controlSize(.large)
          HStack {
            Button("Open Drawing") { m.picker = "Open Drawing" }
            Button("Add Folder") { m.picker = "Add Folder" }
          }
        }
      }
    }
  }
  func section(_ name: String, _ cards: [Project], _ horizontal: Bool) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      Text(name).font(.custom("ChalkboardSE-Bold", size: 21))
      if horizontal {
        ScrollView(.horizontal, showsIndicators: false) {
          LazyHStack(spacing: 16) { ForEach(cards) { p in card(p).frame(width: 235) } }.padding(
            .vertical, 3)
        }
      } else {
        LazyVGrid(columns: [.init(.adaptive(minimum: 155, maximum: 300), spacing: 16)], spacing: 18)
        { ForEach(cards) { p in card(p) } }
      }
    }
  }
  func card(_ p: Project) -> some View {
    Button {
      if m.multi {
        if !m.selected.insert(p.id).inserted { m.selected.remove(p.id) }
      } else if p.trashed == nil {
        if p.status == "Confirm replacement" {
          m.picked = p
          m.askDelete = p.status
        } else {
          m.run("Opening") { try await m.open(p.id, $0) }
        }
      }
    } label: {
      VStack(alignment: .leading, spacing: 6) {
        Thumbnail(project: p).aspectRatio(1.67, contentMode: .fit).clipShape(
          RoundedRectangle(cornerRadius: 11)
        ).overlay(RoundedRectangle(cornerRadius: 11).stroke(.gray.opacity(0.18)))
        Text(verbatim: p.name).font(.headline).lineLimit(1)
          .padding(.trailing, 36)
          .alignmentGuide(.drawingTitle) { $0[VerticalAlignment.center] }
          .padding(.top, 4)
        if !m.catalog.labels.isEmpty {
          CardCollections(collections: m.catalog.collections(for: p.id), current: m.filter)
        }
        HStack(spacing: 4) {
          Image(
            systemName: p.roomID != nil ? "person.2" : p.source == .cloud
              ? "icloud" : p.source == .external ? "folder" : "internaldrive")
          Text(LocalizedStringKey(p.status.isEmpty ? (p.roomID != nil ? "Shared" : p.source.rawValue) : p.status))
          Text("·")
          Text(p.modified, style: .relative)
        }.foregroundStyle(.secondary).font(.caption).lineLimit(1)
      }.padding(9).background(.background, in: RoundedRectangle(cornerRadius: 16)).overlay(
        RoundedRectangle(cornerRadius: 16).stroke(
          m.selected.contains(p.id) ? Color.purple : Color.gray.opacity(0.18), lineWidth: 1.3))
    }.buttonStyle(.plain).contextMenu { actions(p) }.draggable(p.id)
      .overlay(alignment: Alignment(horizontal: .trailing, vertical: .drawingTitle)) {
        Menu {
          actions(p)
        } label: {
          Image(systemName: "ellipsis").padding(6).background(.regularMaterial, in: Circle())
        }.menuStyle(.borderlessButton).fixedSize().padding(.trailing, 7)
      }
  }
  @ViewBuilder func actions(_ p: Project) -> some View {
    if p.trashed != nil {
      Button("Restore") { m.run("Restoring") { try await $0.trash(p.id, restore: true) } }
      Divider()
      Button("Delete Now", role: .destructive) {
        m.picked = p
        m.askDelete = "Delete Now"
      }
    } else {
      Button("Open") { m.run("Opening") { try await m.open(p.id, $0) } }
      #if os(macOS)
        Button("Open in New Tab") { openWindow(id: "drawing", value: p.id) }
      #else
        Button("Open in New Window") { openWindow(id: "drawing", value: p.id) }
      #endif
      Divider()
      Button("Rename") { m.action("Rename Drawing", p) }
      if p.source != .cloud && m.cloudReady {
        Button("Copy to iCloud") {
          m.run("Copying") { lib in
            _ = try await lib.create(p.name, data: Files.read(p.url), cloud: true)
          }
        }
      }
      Button("Duplicate") {
        m.run("Duplicating") { lib in
          _ = try await lib.create(p.name + String(localized: " copy"), data: Files.read(p.url))
        }
      }
      Button("Add to Collection") { m.action("Add to Collection", p) }
      if p.source == .external {
        Divider()
        Button("Locate") {
          m.picked = p
          m.picker = "Locate"
        }
        Button("Retry") { Task { await m.sync() } }
      }
      #if os(macOS)
        if p.source != .external { Divider() }
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([p.url]) }
      #endif
      Divider()
      if p.source == .external {
        Button("Remove from Projects", role: .destructive) {
          m.picked = p
          m.askDelete = "Remove from Projects"
        }
      } else {
        Button("Move to Trash", role: .destructive) {
          m.picked = p
          m.askDelete = "Move to Trash"
        }
      }
    }
  }
  var activity: some View {
    let projects = Dictionary(uniqueKeysWithValues: m.accessibleProjects.map { ($0.id, $0) })
    let events = m.catalog.events.filter { projects[$0.project] != nil }
    return ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        Text("Recent Activity").font(.custom("ChalkboardSE-Bold", size: 20))
        if events.isEmpty {
          Text("Changes will appear here.").foregroundStyle(.secondary)
        }
        let days = Dictionary(grouping: events) {
          Calendar.current.startOfDay(for: $0.date)
        }
        ForEach(days.keys.sorted(by: >), id: \.self) { day in
          Text(day, format: .dateTime.weekday(.wide).day().month()).font(.caption.bold())
            .foregroundStyle(.secondary)
          ForEach(days[day] ?? []) { e in
            if let p = projects[e.project] {
              HStack(alignment: .top) {
                Image(systemName: "person.circle.fill").font(.title2).foregroundStyle(.indigo)
                VStack(alignment: .leading, spacing: 5) {
                  Text(LocalizedStringKey("You " + e.action.lowercased())).font(.callout)
                  Text(p.name).font(.headline)
                  Text(e.date, style: .time).font(.caption).foregroundStyle(.secondary)
                }
              }
            }
          }
        }
      }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
    }
  }
}
struct Dots: View {
  var body: some View {
    Canvas { ctx, s in
      for y in stride(from: 0.0, to: s.height, by: 20) {
        for x in stride(from: 0.0, to: s.width, by: 20) {
          ctx.fill(
            Path(ellipseIn: .init(x: x, y: y, width: 1.5, height: 1.5)),
            with: .color(.secondary.opacity(0.23)))
        }
      }
    }.background(.gray.opacity(0.025))
  }
}
private extension VerticalAlignment {
  enum DrawingTitle: AlignmentID {
    static func defaultValue(in context: ViewDimensions) -> CGFloat { context[VerticalAlignment.center] }
  }
  static let drawingTitle = VerticalAlignment(DrawingTitle.self)
}

private struct CardCollections: View {
  let collections: [CollectionLabel]
  let current: String

  var body: some View {
    HStack(spacing: 5) {
      if let first = collections.first(where: { $0.id == current }) ?? collections.first {
        let names = collections.map(\.name).formatted(.list(type: .and, width: .narrow))
        Image(systemName: first.cloudAccount == nil ? "folder.fill" : "icloud.fill")
          .foregroundStyle(.indigo).accessibilityHidden(true)
        ViewThatFits(in: .horizontal) {
          Text(verbatim: names).fixedSize(horizontal: true, vertical: false)
          HStack(spacing: 4) {
            Text(verbatim: first.name)
            if collections.count > 1 {
              Text(verbatim: "+\(collections.count - 1)").foregroundStyle(.secondary).fixedSize()
            }
          }
        }
        .accessibilityLabel(Text(verbatim: names))
        .help(Text(verbatim: names))
      } else {
        Image(systemName: "folder").accessibilityHidden(true)
        Text("Unfiled")
      }
    }
    .font(.caption.weight(.medium)).lineLimit(1)
    .foregroundStyle(collections.isEmpty ? Color.secondary : Color.primary)
  }
}

struct Thumbnail: View {
  let project: Project
  @Environment(\.colorScheme) var scheme
  @State var image: CGImage?
  @State var loading = true
  var body: some View {
    ZStack {
      Color.gray.opacity(0.045)
      if let image {
        Image(decorative: image, scale: 1).resizable().scaledToFit()
      } else if loading {
        ProgressView()
      } else {
        Image(
          systemName: project.status.contains("iCloud")
            ? "icloud.and.arrow.down" : project.status.isEmpty ? "doc" : "exclamationmark.triangle"
        ).foregroundStyle(.secondary)
      }
    }.task(id: project.id + project.revision + String(describing: scheme)) {
      image = nil
      loading = true
      guard !project.status.contains("iCloud") else {
        loading = false
        return
      }
      let next = try? await Previews.shared.preview(
        url: project.url, id: project.id, revision: project.revision, dark: scheme == .dark)
      guard !Task.isCancelled else { return }
      image = next
      loading = false
    }
  }
}

#if os(macOS)
public struct AgentSettings: View {
  public init() {}
  public var body: some View {
    Group {
      if LocalAgentSettings.isAvailable {
        TabView {
          Tab("Drawing Styles", systemImage: "paintpalette") { DrawingStyles(embedded: true) }
          Tab("Agent Clients", systemImage: "terminal") { LocalAgentSettings(embedded: true) }
        }
      } else {
        DrawingStyles(embedded: true)
      }
    }.frame(width: 740, height: 610)
  }
}
#endif
