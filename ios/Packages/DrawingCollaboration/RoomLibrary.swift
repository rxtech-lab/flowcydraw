import DrawingCore
import SwiftUI

public struct RoomLibrary<Preview: View>: View {
  private struct Summary: Decodable {
    let id: String, role: String, epoch: Int
    let updated: Int64?
    let owner: String?, title: String?, envelope: String?
  }
  let offline: [RoomCard]
  let query: String
  let preview: (String) -> Preview?
  let join: () -> Void
  let open: (String) -> Void
  @State private var remoteCards: [RoomCard]? = []
  @State private var error = ""
  @State private var loaded = false
  @State private var signIn = false

  public init(
    offline: [(id: String, name: String, modified: Date)], query: String,
    preview: @escaping (String) -> Preview?, join: @escaping () -> Void,
    open: @escaping (String) -> Void
  ) {
    self.offline = offline.map {
      RoomCard(id: $0.id, title: $0.name, role: "offline", updated: $0.modified)
    }
    self.query = query
    self.preview = preview
    self.join = join
    self.open = open
  }

  public var body: some View {
    Group {
      if Account.shared.isRestoring || (Account.shared.isSignedIn && !loaded) {
        ProgressView("Loading rooms…")
      } else if !Account.shared.isSignedIn {
        ContentUnavailableView {
          Label("Shared drawings", systemImage: "person.2")
        } description: {
          Text("Sign in to see your approved rooms. Your personal drawings stay on this device.")
        } actions: {
          Button("Sign in with Flowcy") { signIn = true }.buttonStyle(.borderedProminent)
        }
      } else {
        gallery
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .sheet(isPresented: $signIn) { SignInSheet() }
    .task { await Account.shared.restore() }
    .task(id: Account.shared.isSignedIn) {
      remoteCards = []
      error = ""
      guard Account.shared.isSignedIn else { return }
      await refresh()
      while remoteCards == nil && !Task.isCancelled {
        do { try await Task.sleep(for: .seconds(8)) } catch { return }
        await refresh()
      }
    }
    .alert("Room access", isPresented: Binding(get: { !error.isEmpty }, set: { _ in error = "" }))
    {
      Button("Retry") { Task { await refresh() } }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text(error)
    }
  }
  @ViewBuilder private var gallery: some View {
    let cards = remoteCards ?? offline
    let matches = RoomCard.visible(cards, query: query)
    if cards.isEmpty && remoteCards == nil {
      ContentUnavailableView("Reconnecting…", systemImage: "wifi.slash")
    } else if matches.isEmpty && !query.isEmpty {
      ContentUnavailableView.search(text: query)
    } else if cards.isEmpty {
      ContentUnavailableView {
        Label("Shared drawings", systemImage: "person.2")
      } description: {
        Text("Open an invitation to join your first room.")
      } actions: {
        joinButton
      }
    } else {
      GeometryReader { geometry in
        ScrollView {
          VStack(alignment: .leading, spacing: 16) {
            ViewThatFits(in: .horizontal) {
              HStack {
                heading(matches.count).fixedSize()
                Spacer()
                joinButton.fixedSize()
              }
              VStack(alignment: .leading, spacing: 10) {
                heading(matches.count)
                joinButton
              }
            }
            LazyVGrid(columns: [.init(.adaptive(minimum: 164, maximum: 300), spacing: 16)], spacing: 18) {
              ForEach(matches) { card in
                RoomTile(card: card, preview: preview) { open(card.id) }
              }
            }
          }
          .padding(geometry.size.width < 600 ? 16 : 28)
        }
      }
    }
  }

  private func heading(_ count: Int) -> some View {
    HStack(spacing: 8) {
      Text("Shared drawings").font(.custom("ChalkboardSE-Bold", size: 21, relativeTo: .title2))
      Text(count, format: .number).font(.subheadline.monospacedDigit().weight(.medium))
        .foregroundStyle(.secondary).padding(.horizontal, 8).padding(.vertical, 3)
        .background(.quaternary, in: Capsule())
    }
    .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
  }

  private var joinButton: some View {
    Button(action: join) {
      Label("Join Room", systemImage: "person.badge.plus")
    }
    .buttonStyle(.borderedProminent).controlSize(.large)
  }

  private func refresh() async {
    if remoteCards != nil { loaded = false }
    defer { loaded = true }
    do {
      let sync = RoomSession()
      try await sync.register()
      let list: [Summary] = try await sync.api("rooms")
      var next = [RoomCard]()
      for row in list {
        try Task.checkCancellation()
        var title = String(localized: "Waiting for approval")
        if row.role != "pending" {
          // A damaged envelope in one room must not hide the rest of the library.
          title = (try? decryptTitle(row, sync)) ?? String(localized: "Drawing")
        }
        let updated = row.updated.map { Date(timeIntervalSince1970: Double($0) / 1000) }
        next.append(RoomCard(id: row.id, title: title, role: row.role, updated: updated))
      }
      try Task.checkCancellation()
      remoteCards = next
    } catch {
      guard !Task.isCancelled, Account.shared.isSignedIn else { return }
      if let network = error as? URLError, network.code != .userAuthenticationRequired {
        remoteCards = nil
      } else {
        remoteCards = []
        self.error = error.localizedDescription
      }
    }
  }

  private func decryptTitle(_ row: Summary, _ sync: RoomSession) throws -> String {
    guard let owner = row.owner, let envelope = row.envelope, let label = row.title else {
      throw DrawingError.invalid
    }
    let prefix = "\(row.id)/\(row.epoch)/"
    let key = try RoomCrypto.unwrap(
      envelope, using: sync.priv, owner: owner, scope: prefix + "key/" + sync.device)
    return try JSONDecoder().decode(
      String.self, from: RoomCrypto.open(label, key: key, scope: prefix + "title"))
  }
}

struct RoomCard: Identifiable {
  let id: String, title: String, role: String
  let updated: Date?

  var allowsPreview: Bool {
    ["owner", "editor", "viewer", "offline"].contains(role)
  }

  static func visible(_ cards: [Self], query: String) -> [Self] {
    cards.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }
      .sorted { ($0.updated ?? .distantPast) > ($1.updated ?? .distantPast) }
  }

  var badge: (name: LocalizedStringKey, symbol: String, color: Color) {
    switch role {
    case "owner": ("Owner", "crown.fill", .indigo)
    case "editor": ("Editor", "pencil", .teal)
    case "viewer": ("Viewer", "eye.fill", .blue)
    case "pending": ("Pending", "clock.fill", .orange)
    case "offline": ("Offline", "wifi.slash", .secondary)
    default: (LocalizedStringKey(role), "person", .secondary)
    }
  }
}

private struct RoomTile<Preview: View>: View {
  let card: RoomCard
  let preview: (String) -> Preview?
  let open: () -> Void
  @State private var hovered = false

  var body: some View {
    Button(action: open) {
      VStack(alignment: .leading, spacing: 9) {
        Color.gray.opacity(0.045)
          .aspectRatio(1.67, contentMode: .fit)
          .overlay {
            if card.allowsPreview, let thumbnail = preview(card.id) {
              thumbnail
            } else {
              cover
            }
          }
          .clipShape(.rect(cornerRadius: 11))
          .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(.gray.opacity(0.15)) }
          .accessibilityHidden(true)
        Text(verbatim: card.title).font(.headline).foregroundStyle(.primary)
          .lineLimit(1).truncationMode(.middle)
        ViewThatFits(in: .horizontal) {
          HStack {
            badge.fixedSize()
            Spacer(minLength: 0)
            timestamp.fixedSize()
          }
          VStack(alignment: .leading, spacing: 6) {
            badge
            timestamp
          }
        }
        .font(.caption)
      }
      .padding(10)
      .background(.background, in: .rect(cornerRadius: 16))
      .overlay {
        RoundedRectangle(cornerRadius: 16)
          .strokeBorder(hovered ? Color.accentColor : .gray.opacity(0.22), lineWidth: 1.3)
      }
      .contentShape(.rect(cornerRadius: 16))
    }
    .buttonStyle(.plain)
    .onHover { hovered = $0 }
    .help(Text(verbatim: card.title))
    .accessibilityIdentifier("shared-drawing-\(card.id)")
  }

  private var badge: some View {
    let style = card.badge
    return HStack(spacing: 4) {
      Image(systemName: style.symbol).accessibilityHidden(true)
      Text(style.name)
    }
    .fontWeight(.medium).foregroundStyle(.primary)
    .padding(.horizontal, 8).padding(.vertical, 4)
    .background(style.color.opacity(0.15), in: Capsule())
  }

  @ViewBuilder private var timestamp: some View {
    if let updated = card.updated {
      Text(updated, format: .dateTime.month().day().hour().minute())
        .foregroundStyle(.secondary)
    }
  }

  private var cover: some View {
    let colors: [Color] = [.indigo, .teal, .orange, .pink, .blue, .purple]
    let index = card.id.utf8.reduce(0) { ($0 * 31 + Int($1)) % colors.count }
    let tint = colors[index]
    return ZStack {
      Rectangle().fill(tint.gradient.opacity(0.1))
      if card.role == "pending" {
        Image(systemName: "lock.badge.clock").font(.largeTitle).foregroundStyle(.secondary)
      } else {
        RoundedRectangle(cornerRadius: 8).fill(tint.opacity(0.16))
          .stroke(tint, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
          .frame(width: 62, height: 38)
        Image(systemName: "cursorarrow").foregroundStyle(tint)
          .rotationEffect(.degrees(180)).offset(x: -34, y: -23)
        Image(systemName: "cursorarrow").foregroundStyle(colors[(index + 2) % colors.count])
          .offset(x: 34, y: 23)
      }
    }
    .font(.title2.bold())
  }
}
