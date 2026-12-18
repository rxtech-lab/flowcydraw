import DrawingProjects
import SwiftUI

struct ProjectSidebar: View {
  let model: Model

  private var hasActivityTab: Bool {
    #if os(iOS)
      UIDevice.current.userInterfaceIdiom == .phone
    #else
      false
    #endif
  }

  var body: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 2) {
        #if os(macOS)
          brand
        #endif
        Button {
          model.create()
        } label: {
          Label("Start Drawing", systemImage: "square.and.pencil")
            .font(.body.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 24)
        }
        .buttonStyle(.borderedProminent).controlSize(.large)
        .tint(Color(red: 0.36, green: 0.29, blue: 0.79))
        .keyboardShortcut("n")
        .padding(.horizontal, 4).padding(.bottom, 8)
        action("Open Drawing", "doc") { model.picker = "Open Drawing" }
          .keyboardShortcut("o")
        action("Add Folder", "folder.badge.plus") { model.picker = "Add Folder" }
        action("Join Room", "person.2.wave.2") { model.action("Join Room") }

        heading("Library")
        destination("Projects", "square.grid.2x2")
        destination("All Projects", "square.stack")
        destination("Private", "lock")
        destination("Shared", "person.2")
        if !hasActivityTab { destination("Recent Activity", "clock") }
        destination("Trash", "trash")

        collections
      }
      .padding(.horizontal, 12).padding(.bottom, 16)
    }
    .scrollBounceBehavior(.basedOnSize)
    #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .topBarLeading) { welcome }
      }
      .contentMargins(.top, 10, for: .scrollContent)
    #endif
  }

  private var brand: some View {
    HStack(spacing: 10) {
      Image(systemName: "scribble.variable").font(.system(size: 19, weight: .semibold))
        .foregroundStyle(.white).frame(width: 32, height: 32)
        .background(.indigo.gradient, in: .rect(cornerRadius: 10))
        .accessibilityHidden(true)
      Text(verbatim: "FlowcyDraw").font(.system(.title3, design: .rounded, weight: .bold))
        .lineLimit(1).minimumScaleFactor(0.8)
      Spacer(minLength: 0)
      welcome
    }
    .padding(.horizontal, 6).padding(.vertical, 16)
  }

  private var welcome: some View {
    Button {
      model.panel = "Welcome"
    } label: {
      Label("Replay Welcome", systemImage: "questionmark.circle")
        .labelStyle(.iconOnly).font(.title3).foregroundStyle(.secondary)
        .frame(minWidth: 26, minHeight: 32).contentShape(Rectangle())
    }
    .buttonStyle(.plain).help("Replay Welcome")
  }

  private func heading(_ title: LocalizedStringKey) -> some View {
    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
      .accessibilityAddTraits(.isHeader)
      .padding(.horizontal, 10).padding(.top, 18).padding(.bottom, 4)
  }

  private func action(_ title: LocalizedStringKey, _ icon: String, perform: @escaping () -> Void)
    -> some View
  {
    Button(action: perform) {
      Label(title, systemImage: icon)
    }
    .buttonStyle(SidebarButtonStyle())
  }

  private func destination(
    _ id: String, _ icon: String, collection: CollectionLabel? = nil,
    count: Int? = nil
  ) -> some View {
    let selected = model.filter == id
    return Button {
      model.filter = id
      model.query = ""
      model.tab = 0
    } label: {
      HStack {
        Label {
          if let collection {
            Text(verbatim: collection.name)
          } else {
            Text(LocalizedStringKey(id))
          }
        } icon: {
          Image(systemName: icon)
            .symbolVariant(selected || collection != nil ? .fill : .none)
        }
        if let count {
          Spacer(minLength: 4)
          Text(count, format: .number).font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
      }
    }
    .buttonStyle(SidebarButtonStyle(selected: selected, accent: collection != nil))
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  private var collections: some View {
    let visible = Set(model.accessibleProjects.filter { $0.trashed == nil }.map(\.id))
    let members = model.catalog.links.reduce(into: [String: Set<String>]()) { result, link in
      if visible.contains(link.project) { result[link.label, default: []].insert(link.project) }
    }
    return Group {
      HStack {
        Text("Collections").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
          .accessibilityAddTraits(.isHeader)
        Spacer()
        Button {
          model.action("New Collection")
        } label: {
          Label("New Collection", systemImage: "plus.circle")
            .labelStyle(.iconOnly).font(.title3).foregroundStyle(.secondary)
            .frame(minWidth: 34, minHeight: 34).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help("New Collection")
        .accessibilityIdentifier("new-collection")
      }
      .padding(.leading, 10).padding(.top, 10)
      ForEach(model.catalog.labels) { collection in
        destination(
          collection.id, collection.cloudAccount == nil ? "folder" : "icloud",
          collection: collection, count: members[collection.id]?.count ?? 0
        )
        .contextMenu {
          Button("Rename") { model.action("Rename Collection", nil, collection) }
          if collection.cloudAccount == nil {
            Button("Move to iCloud", systemImage: "icloud.and.arrow.up") {
              model.action("Move to iCloud", nil, collection)
            }
          }
          Divider()
          Button("Delete Collection", role: .destructive) {
            model.label = collection
            model.askDelete = "Delete Collection"
          }
        }
        .dropDestination(for: String.self) { items, _ in
          model.run("Adding") { library in
            for id in items where model.catalog.projects.contains(where: { $0.id == id }) {
              try await library.assign(id, collection.id, true)
            }
          }
          return true
        }
      }
    }
  }
}

private struct SidebarButtonStyle: ButtonStyle {
  var selected = false
  var accent = false
  @Environment(\.colorScheme) private var scheme

  func makeBody(configuration: Configuration) -> some View {
    let ink =
      scheme == .dark
      ? Color(red: 0.74, green: 0.71, blue: 1) : Color(red: 0.32, green: 0.24, blue: 0.72)
    configuration.label
      .labelStyle(SidebarLabelStyle(color: selected || accent ? ink : .secondary))
      .font(.body.weight(selected ? .semibold : .regular))
      .foregroundStyle(selected ? ink : Color.primary)
      .padding(.horizontal, 10)
      #if os(macOS)
        .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
      #else
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
      #endif
      .background(selected ? ink.opacity(0.15) : .clear, in: .rect(cornerRadius: 10))
      .background(
        configuration.isPressed ? Color.primary.opacity(0.08) : .clear, in: .rect(cornerRadius: 10)
      )
      .contentShape(.rect(cornerRadius: 10))
      #if os(macOS)
        .modifier(SidebarHover())
      #else
        .hoverEffect(.highlight)
      #endif
  }
}

private struct SidebarLabelStyle: LabelStyle {
  let color: Color
  func makeBody(configuration: Configuration) -> some View {
    HStack(spacing: 10) {
      configuration.icon.font(.body.weight(.medium)).foregroundStyle(color).frame(width: 20)
      configuration.title.lineLimit(1)
    }
  }
}

#if os(macOS)
  private struct SidebarHover: ViewModifier {
    @State private var hovering = false
    func body(content: Content) -> some View {
      content
        .background(Color.primary.opacity(hovering ? 0.06 : 0), in: .rect(cornerRadius: 10))
        .onHover { hovering = $0 }
    }
  }
#endif
