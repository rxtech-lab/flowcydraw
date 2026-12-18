import DrawingCollaboration
import DrawingProjects
import SwiftUI

struct CollectionSheet: View {
  @Bindable var model: Model
  var onCreate: ((CollectionLabel, Bool) -> Void)?
  var onCancel: (() -> Void)?
  var includesLocalDrawings = false
  var pendingUpload = false
  @State private var sync = false
  @FocusState private var focused: Bool

  private var moving: Bool { model.panel == "Move to iCloud" }
  private var creating: Bool { model.label == nil }
  private var name: String { model.title.trimmingCharacters(in: .whitespacesAndNewlines) }
  private var canSave: Bool { !name.isEmpty && (!(moving || sync) || model.cloudReady) }

  var body: some View {
    VStack(spacing: 0) {
      #if os(macOS)
        fields
      #else
        ScrollView { fields }
          .scrollBounceBehavior(.basedOnSize)
      #endif
      actions
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    .tint(.indigo)
    .onAppear { focused = !moving }
    .sensoryFeedback(.selection, trigger: sync)
    #if os(macOS)
      .frame(width: 430)
      .fixedSize(horizontal: false, vertical: true)
    #else
      .presentationDetents([.height(moving ? 364 : creating ? 354 : 240)])
      .presentationDragIndicator(.visible)
    #endif
  }

  private var fields: some View {
    VStack(alignment: .leading, spacing: 20) {
      HStack(spacing: 14) {
        CollectionIcon()
        VStack(alignment: .leading, spacing: 4) {
          Text(LocalizedStringKey(creating ? "New Collection" : model.panel))
            .font(.title2.bold()).accessibilityAddTraits(.isHeader)
          if moving {
            Text(verbatim: name).lineLimit(2).foregroundStyle(.secondary)
          } else if creating {
            Text(
              pendingUpload || (sync && includesLocalDrawings)
                ? "Local drawings will move to iCloud Drive. External files will be copied."
                : "Group related drawings in one place."
            )
            .font(.subheadline).foregroundStyle(.secondary)
          }
        }
      }
      if moving {
        Text(
          "Drawings in this collection will move to iCloud Drive. External files will be copied. Drawings in Trash will stay where they are."
        )
        .fixedSize(horizontal: false, vertical: true)
      } else {
        VStack(alignment: .leading, spacing: 8) {
          Text("Collection name").font(.subheadline.weight(.semibold))
          TextField("Collection name", text: $model.title, prompt: Text("e.g. Design sketches"))
            .textFieldStyle(.plain)
            .focused($focused)
            .submitLabel(.done).onSubmit(save)
            .padding(.horizontal, 12).frame(minHeight: 42)
            .background(.background, in: .rect(cornerRadius: 11))
            .overlay {
              RoundedRectangle(cornerRadius: 11)
                .strokeBorder(
                  focused ? Color.indigo : .secondary.opacity(0.3), lineWidth: focused ? 1.5 : 1
                )
                .allowsHitTesting(false)
            }
            .accessibilityIdentifier("collection-name")
        }
      }
      if creating || moving {
        HStack(spacing: 12) {
          Image(systemName: model.cloudReady ? "icloud" : "icloud.slash")
            .font(.title2).foregroundStyle(moving || sync ? Color.indigo : .secondary)
            .accessibilityHidden(true)
          if model.cloudReady {
            if moving {
              Text("Sync across your devices with iCloud.")
            } else {
              Toggle(isOn: $sync) {
                Text("Sync with iCloud").fontWeight(.medium)
                  .frame(maxWidth: .infinity, alignment: .leading)
              }
              .toggleStyle(.switch)
              .accessibilityIdentifier("collection-sync")
            }
          } else if model.checkingCloud {
            Text("Checking iCloud…")
            Spacer()
            ProgressView().controlSize(.small)
          } else {
            Text("Sign in to iCloud and turn on iCloud Drive to sync collections.")
              .font(.subheadline).foregroundStyle(.secondary)
              .frame(maxWidth: .infinity, alignment: .leading)
            Button("Retry") { Task { await model.sync() } }
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.quaternary.opacity(0.55), in: .rect(cornerRadius: 14))
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(24)
    .fixedSize(horizontal: false, vertical: true)
  }

  private var actions: some View {
    HStack(spacing: 12) {
      Spacer()
      Button("Cancel", role: .cancel) {
        if let onCancel { onCancel() } else { model.panel = "" }
      }
      .keyboardShortcut(.cancelAction)
      Button(moving ? "Move to iCloud" : creating ? "Create" : "Save", action: save)
        .buttonStyle(.borderedProminent)
        .keyboardShortcut(.defaultAction)
        .disabled(!canSave)
        .accessibilityIdentifier("collection-save")
    }
    .buttonStyle(.bordered)
    .controlSize(.large)
    .padding(.horizontal, 24).padding(.bottom, 20)
  }

  private func save() {
    guard canSave else { return }
    var collection = model.label ?? CollectionLabel(name: name)
    collection.name = name
    let cloud = moving || sync || collection.cloudAccount != nil
    if let onCreate {
      onCreate(collection, cloud)
      return
    }
    let status = moving ? "Moving to iCloud" : "Saving"
    model.panel = ""
    model.run(status) { library in
      try await library.label(collection, cloud: cloud, roomDevice: Account.shared.roomDevice)
    }
  }
}

struct CollectionIcon: View {
  var body: some View {
    ZStack {
      Image(systemName: "folder.fill")
        .font(.system(size: 52)).foregroundStyle(.indigo.gradient)
      RoundedRectangle(cornerRadius: 4).fill(.white)
        .frame(width: 38, height: 28)
        .overlay {
          HStack(spacing: 3) {
            Circle().fill(.orange).frame(width: 9, height: 9)
            RoundedRectangle(cornerRadius: 2).fill(.indigo).frame(width: 14, height: 9)
          }.offset(y: -5)
        }
        .rotationEffect(.degrees(-9)).offset(y: -2)
      RoundedRectangle(cornerRadius: 5)
        .fill(
          LinearGradient(
            colors: [Color(red: 0.64, green: 0.6, blue: 1), .indigo],
            startPoint: .top, endPoint: .bottom)
        )
        .frame(width: 55, height: 24).offset(y: 9)
    }
    .frame(width: 60, height: 54)
    .accessibilityHidden(true)
  }
}
