import DrawingCollaboration
import DrawingProjects
import SwiftUI

struct AddToCollectionSheet: View {
  let model: Model
  @State private var edits: [CollectionLabel: Bool] = [:]
  @State private var creating = false
  @State private var query = ""

  private var projects: Set<String> { model.picked.map { [$0.id] } ?? model.selected }
  private var hasLocal: Bool {
    model.catalog.projects.contains { projects.contains($0.id) && $0.source != .cloud }
  }
  private var uploading: Bool {
    hasLocal && edits.contains { $0.key.cloudAccount != nil && $0.value }
  }
  private var labels: [CollectionLabel] {
    model.catalog.labels.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
  }

  var body: some View {
    if creating {
      CollectionSheet(
        model: model, onCreate: { save(new: $0, cloud: $1) },
        onCancel: { creating = false }, includesLocalDrawings: hasLocal, pendingUpload: uploading)
    } else {
      picker
    }
  }

  private var picker: some View {
    VStack(alignment: .leading, spacing: 18) {
      HStack(spacing: 14) {
        CollectionIcon()
        VStack(alignment: .leading, spacing: 4) {
          Text("Add to Collection").font(.title2.bold()).accessibilityAddTraits(.isHeader)
          Group {
            if let picked = model.picked {
              Text(verbatim: picked.name)
            } else {
              Text("\(projects.count) selected")
            }
          }
          .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
        }
      }
      if model.catalog.labels.count > 6 {
        TextField("Search collections", text: $query)
          .textFieldStyle(.roundedBorder).controlSize(.large)
      }
      ScrollView {
        LazyVStack(spacing: 6) {
          if labels.isEmpty {
            Text(model.catalog.labels.isEmpty ? "No collections yet" : "No matching collections")
              .foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 60)
          }
          ForEach(labels) { label in row(label) }
        }
      }
      .scrollBounceBehavior(.basedOnSize)
      #if os(macOS)
        .frame(height: CGFloat(min(5, max(1, labels.count))) * 66 - 6)
      #endif
      if uploading {
        Text("Local drawings will move to iCloud Drive. External files will be copied.")
          .font(.subheadline).foregroundStyle(.secondary).fixedSize(
            horizontal: false, vertical: true)
      }
      Button {
        model.title = ""
        creating = true
      } label: {
        Label("New Collection", systemImage: "plus.circle.fill").fontWeight(.medium)
      }
      .buttonStyle(.plain).foregroundStyle(.indigo)
      .accessibilityIdentifier("picker-new")
      Divider()
      HStack(spacing: 12) {
        Spacer()
        Button("Cancel", role: .cancel) { model.panel = "" }.keyboardShortcut(.cancelAction)
        Button("Save") { save() }
          .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
          .disabled(edits.isEmpty || projects.isEmpty)
          .accessibilityIdentifier("picker-save")
      }
      .buttonStyle(.bordered).controlSize(.large)
    }
    .padding(24)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .tint(.indigo)
    .sensoryFeedback(.selection, trigger: edits)
    .sensoryFeedback(.selection, trigger: creating)
    #if os(macOS)
      .frame(width: 440).fixedSize(horizontal: false, vertical: true)
    #else
      .presentationDetents([.height(486), .large])
      .presentationDragIndicator(.visible)
    #endif
  }

  private func row(_ label: CollectionLabel) -> some View {
    let count = projects.filter { model.catalog.contains($0, in: label.id) }.count
    let all = count == projects.count
    let partial = edits[label] == nil && count > 0 && !all
    let selected = edits[label] ?? all
    let cloud = label.cloudAccount != nil
    return Button {
      if count > 0 && !all {
        // Cycle mixed selections through all, none, then their original state.
        edits[label] = edits[label] == false ? nil : !selected
      } else {
        edits[label] = edits[label] == nil ? !all : nil
      }
    } label: {
      HStack(spacing: 12) {
        Image(systemName: cloud ? "icloud.fill" : "folder.fill")
          .font(.title2).foregroundStyle(cloud ? Color.blue.gradient : Color.indigo.gradient)
          .frame(width: 32)
        VStack(alignment: .leading, spacing: 3) {
          Text(verbatim: label.name).font(.body.weight(.medium)).lineLimit(1)
          Text(cloud ? "iCloud Drive" : "On this device")
            .font(.caption).foregroundStyle(.secondary)
        }
        Spacer()
        Image(
          systemName: partial ? "minus.circle.fill" : selected ? "checkmark.circle.fill" : "circle"
        )
        .font(.title2).foregroundStyle(
          selected || partial ? Color.indigo : Color.secondary.opacity(0.55))
      }
      .padding(.horizontal, 14).frame(minHeight: 60)
      .background(
        selected ? Color.indigo.opacity(0.13) : Color.secondary.opacity(0.08),
        in: .rect(cornerRadius: 13)
      )
      .contentShape(.rect(cornerRadius: 13))
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(selected ? .isSelected : [])
    .accessibilityValue(partial ? Text("Partially selected") : Text(""))
    .accessibilityIdentifier("collection-option-" + label.name)
  }

  private func save(new: CollectionLabel? = nil, cloud: Bool = false) {
    let changes = edits
    let ids = projects
    model.panel = ""
    model.run("Updating") { library in
      try await library.updateCollections(
        changes, projects: ids, new: new, syncNew: cloud, roomDevice: Account.shared.roomDevice)
      model.multi = false
      model.selected = []
    }
  }
}
