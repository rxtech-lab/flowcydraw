import DrawingCore
import SwiftUI

public struct RoomLibrary: View {
  private struct Summary: Decodable {
    let id: String, role: String, epoch: Int
    let owner: String?, title: String?, envelope: String?
  }
  struct Card: Identifiable {
    let id: String, title: String, role: String
  }
  let offline: [(String, String)]
  let query: String
  let open: (String) -> Void
  @State private var remoteCards: [Card]? = []
  private var cards: [Card] {
    remoteCards ?? offline.map { Card(id: $0.0, title: $0.1, role: "Offline") }
  }
  @State private var error = ""
  @State private var loaded = false
  @State private var signIn = false
  public init(offline: [(String, String)], query: String, open: @escaping (String) -> Void) {
    self.offline = offline
    self.query = query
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
        List {
          if cards.isEmpty {
            if remoteCards == nil { Text("Offline · Reconnecting…") }
            else { Text("Open an invitation to join your first room.") }
          }
          ForEach(cards.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }) { card in
            Button {
              open(card.id)
            } label: {
              HStack {
                Image(systemName: "link")
                Text(card.title)
                Spacer()
                Text(LocalizedStringKey(card.role)).foregroundStyle(.secondary)
              }
            }
          }
        }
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
  func refresh() async {
    if remoteCards != nil { loaded = false }
    defer { loaded = true }
    do {
      let sync = RoomSession()
      try await sync.register()
      let list: [Summary] = try await sync.api("rooms")
      var next = [Card]()
      for row in list {
        try Task.checkCancellation()
        var title = String(localized: "Waiting for approval")
        if row.role != "pending" {
          // A damaged envelope in one room must not hide the rest of the library.
          title = (try? decryptTitle(row, sync)) ?? String(localized: "Drawing")
        }
        next.append(Card(id: row.id, title: title, role: row.role))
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
