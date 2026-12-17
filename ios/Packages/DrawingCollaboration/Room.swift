import CryptoKit
import DrawingCore
import DrawingEditor
import Foundation
import SwiftUI

private struct Member: Decodable, Identifiable, Sendable {
  let device: String, role: String, user_id: String, pub: String
  var id: String { device }
}
private struct RoomState: Decodable {
  let role: String
  var epoch: Int?, title: String?, members: [Member]?, envelope: String?, paused: Int?, seq: Int?
}
private struct History: Decodable {
  struct Op: Decodable { let seq: Int, client_id: String, client_seq: Int, body: String }
  let start: Int, snapshot: String, ops: [Op]
}
private struct Presence: Codable {
  struct Info: Codable {
    struct Pointer: Codable { var x: Double, y: Double, tool: String }
    var username: String, pointer: Pointer
  }
  var device: String, info: Info
}
@Observable @MainActor private final class Sync {
  var editor: Editor?
  var status = "Connecting…"
  var error = ""
  var invite: URL?
  var members = [Member]()
  var people = [String: Presence]()
  var owner = false
  var login = false
  var pending = false
  var name = ""
  var room = ""
  var device = ""
  var user = ""
  var priv = Curve25519.KeyAgreement.PrivateKey()
  var key = SymmetricKey(size: .bits256)
  var epoch = 1
  var seq = -1
  var sent = 0
  var batch = 0
  var events: Task<Void, Never>?
  var sendingPresence = false
  var lastCursor = Date.distantPast
  let client = UUID()
  var outbox: RoomOutbox { RoomOutbox(room: room, epoch: epoch, device: device) }
  func stageChanges() {
    guard let editor, !editor.readOnly, editor.revision != sent, !room.isEmpty else { return }
    do {
      batch += 1
      try outbox.put(editor.committedScene, key: key, client: client, sequence: batch)
      sent = editor.revision
      status = "Waiting to sync"
      error = ""
    } catch { self.error = error.localizedDescription }
  }
  let account = Account.shared
  var prefix: String { "\(room)/\(epoch)/" }
  func api<T: Decodable>(_ route: String, _ data: [String: Value] = [:]) async throws -> T {
    var payload = data
    payload["room"] = .string(room)
    payload["epoch"] = .number(Double(epoch))
    payload["device"] = .string(device)
    return try await account.call(route, payload)
  }
  func register() async throws {
    let me: [String: String] = try await account.call("me")
    guard let user = me["user"] else { throw DrawingError.permission }
    self.user = user
    let item = "device/" + user
    if let bytes = Secrets.get(item) {
      priv = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: bytes)
    } else {
      try Secrets.set(item, priv.rawRepresentation)
    }
    let pub = priv.publicKey.rawRepresentation
    device = digest(pub)
    let _: Value = try await api("register", ["pub": .string(pub.base64EncodedString())])
  }
  func run(_ id: String, _ copy: DrawingCore.Scene?, _ title: String) async {
    error = ""
    login = false
    do {
      try await register()
      let pub = priv.publicKey.rawRepresentation
      if let copy, room.isEmpty {
        room = UUID().uuidString
        let body = try RoomCrypto.seal(copy.data(), key: key, scope: prefix + "snapshot/0")
        let label = try RoomCrypto.seal(
          JSONEncoder().encode(title), key: key, scope: prefix + "title")
        let env = try RoomCrypto.wrap(
          key, from: priv, to: pub.base64EncodedString(), scope: prefix + "key/" + device)
        let _: Value = try await api(
          "create", ["body": .string(body), "title": .string(label), "envelope": .string(env)])
      } else if room.isEmpty {
        if id.hasPrefix("room-") {
          room = String(id.dropFirst(5))
        } else {
          let result: [String: String] = try await api("join", ["id": .string(id)])
          guard let rid = result["room"] else { throw DrawingError.permission }
          room = rid
        }
      }
      while !Task.isCancelled {
        do { try await sync() } catch let e as URLError
          where ![.userAuthenticationRequired, .cancelled, .badServerResponse].contains(e.code)
        { status = "Reconnecting…" }
        try await Task.sleep(for: .milliseconds(850))
      }
    } catch let e as URLError where e.code == .userAuthenticationRequired {
      login = true
      editor = nil
    } catch is CancellationError {} catch {
      if error as? DrawingError == .permission { try? outbox.clear() }
      self.error = error.localizedDescription
      editor = nil
      members = []
      people = [:]
    }
    events?.cancel()
    events = nil
  }
  func sync() async throws {
    let state: RoomState = try await api("state")
    pending = state.role == "pending"
    if pending {
      status = "Waiting for approval"
      return
    }
    guard let v = state.epoch, let envelope = state.envelope, let list = state.members,
      let sender = list.first(where: { $0.role == "owner" })
    else { throw DrawingError.permission }
    members = list
    owner = state.role == "owner"
    if editor == nil || epoch != v {
      if epoch != v {
        editor = nil
        people = [:]
      }
      epoch = v
      seq = -1
      sent = 0
      key = try RoomCrypto.unwrap(
        envelope, using: priv, owner: sender.pub, scope: prefix + "key/" + device)
      name = try JSONDecoder().decode(
        String.self, from: RoomCrypto.open(state.title ?? "", key: key, scope: prefix + "title"))
    }
    let locked = state.role == "viewer" || state.paused == 1
    if !locked {
      stageChanges()
      for pending in try outbox.pending() {
        let _: Value = try await api(
          "append",
          [
            "client": .string(pending.client.uuidString),
            "clientSeq": .number(Double(pending.sequence)), "body": .string(pending.body),
          ])
        try outbox.acknowledge(pending)
      }
    }
    if (state.seq ?? -1) > seq, editor?.interacting != true {
      let history: History = try await api("history", ["seq": .number(Double(seq))])
      guard editor?.interacting != true else { return }
      if seq < 0 {
        let scene = try DrawingCore.Scene(
          data: RoomCrypto.open(
            history.snapshot, key: key, scope: prefix + "snapshot/\(history.start)"))
        guard !scene.protectedFile else { throw DrawingError.protectedFile }
        editor = Editor(scene: scene, shared: true)
        seq = history.start
      }
      guard let editor else { throw DrawingError.invalid }
      for op in history.ops {
        guard op.seq == seq + 1 else { throw DrawingError.changed }
        let other = try DrawingCore.Scene(
          data: RoomCrypto.open(
            op.body, key: key, scope: prefix + "op/\(op.client_id)/\(op.client_seq)"))
        guard !other.protectedFile else { throw DrawingError.protectedFile }
        editor.scene.elements = Merge.elements(editor.scene.elements, other.elements)
        editor.scene.meta["files"] = .object(
          (editor.scene.meta["files"]?.fields ?? [:]).merging(other.meta["files"]?.fields ?? [:]) {
            _, v in v
          })
        seq = op.seq
      }
    }
    editor?.readOnly = locked
    status = state.paused == 1 ? "Replacing key" : locked ? "View only" : "Live"
    if events == nil { listen() }
  }
  func listen() {
    var req = account.request("events")
    req.url = req.url?.appending(queryItems: [
      .init(name: "room", value: room), .init(name: "device", value: device),
    ])
    req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
    events = Task { [weak self] in
      defer { if !Task.isCancelled { self?.events = nil } }
      do {
        let (bytes, response) = try await URLSession.shared.bytes(for: req)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { return }
        for try await line in bytes.lines {
          guard let self, !Task.isCancelled else { return }
          let marker = "data: p:"
          guard line.hasPrefix(marker),
            let data = try? RoomCrypto.open(
              String(line.dropFirst(marker.count)), key: self.key, scope: self.prefix + "presence"),
            let update = try? JSONDecoder().decode(Presence.self, from: data),
            update.device != self.device
          else { continue }
          self.people[update.device] = update
        }
      } catch {
        // The next successful room sync reconnects the event stream.
      }
    }
  }
  func pointer(_ p: CGPoint) {
    guard events != nil, !sendingPresence, Date().timeIntervalSince(lastCursor) > 0.05 else { return }
    lastCursor = Date()
    let event = Presence(
      device: device,
      info: .init(
        username: String(user.prefix(20)), pointer: .init(x: p.x, y: p.y, tool: "pointer")))
    if let body = try? RoomCrypto.seal(
      JSONEncoder().encode(event), key: key, scope: prefix + "presence")
    {
      sendingPresence = true
      Task {
        defer { sendingPresence = false }
        let _: Value? = try? await api("presence", ["body": .string(body)])
      }
    }
  }
  func share() async {
    do {
      let result: [String: String] = try await api("invite")
      if let id = result["id"] { invite = Account.web.appending(path: "r/" + id) }
    } catch { self.error = error.localizedDescription }
  }
  func approve(_ member: Member, _ role: String) async {
    do {
      let env = try RoomCrypto.wrap(
        key, from: priv, to: member.pub, scope: prefix + "key/" + member.device)
      let _: Value = try await api(
        "approve",
        ["target": .string(member.device), "role": .string(role), "envelope": .string(env)])
    } catch { self.error = error.localizedDescription }
  }
}
public struct RoomView: View {
  let invitation: String, copy: DrawingCore.Scene?, title: String
  let save: ((DrawingCore.Scene) -> Void)?
  @State private var live = Sync()
  @State private var attempt = 0
  @State private var manage = false
  @State private var candidate: Member?
  @Environment(\.dismiss) var dismiss
  public init(
    invitation: String = "", copy: DrawingCore.Scene? = nil, title: String = "",
    save: ((DrawingCore.Scene) -> Void)? = nil
  ) {
    self.invitation = invitation
    self.copy = copy
    self.title = title
    self.save = save
  }
  public var body: some View {
    NavigationStack {
      Group {
        if let ed = live.editor {
          Board(ed).overlay {
            GeometryReader { _ in
              ForEach(live.people.keys.sorted(), id: \.self) { key in
                if let info = live.people[key]?.info {
                  let palette: [Color] = [.blue, .red, .teal]
                  let color = palette[Int(info.username.utf16.first ?? 0) % palette.count]
                  VStack(spacing: 2) {
                    Image(systemName: "cursorarrow").foregroundStyle(color)
                    Text(info.username).font(.caption).foregroundStyle(.white).padding(4)
                      .background(color, in: Capsule())
                  }.position(
                    x: info.pointer.x * ed.zoom + ed.offset.x,
                    y: info.pointer.y * ed.zoom + ed.offset.y + 15)
                }
              }
            }.allowsHitTesting(false)
          }.onChange(of: ed.revision) { _, _ in live.stageChanges() }
            .onDisappear { live.stageChanges() }
            .overlay(alignment: .bottomTrailing) {
              if !live.error.isEmpty {
                Text(live.error).font(.caption).padding().background(
                  .regularMaterial, in: Capsule())
              }
            }
            .onChange(of: ed.cursor) { _, p in if let p { live.pointer(p) } }
        } else {
          VStack(spacing: 16) {
            Image(systemName: "person.2.wave.2").font(.largeTitle).foregroundStyle(.indigo)
            Text(LocalizedStringKey(copy == nil ? "Join a drawing" : "Share a copy")).font(.title2.bold())
            if live.login {
              Button("Sign in with Flowcy") {
                Task {
                  do {
                    try await Account.shared.signIn()
                    attempt += 1
                  } catch { live.error = error.localizedDescription }
                }
              }.buttonStyle(.borderedProminent)
            } else if live.error.isEmpty {
              ProgressView(LocalizedStringKey(live.status))
            }
            if live.pending {
              Text("Confirm this public key with the owner").font(.caption)
              Text(live.priv.publicKey.rawRepresentation.base64EncodedString()).font(
                .caption.monospaced()
              ).textSelection(.enabled)
            }
            if !live.error.isEmpty {
              Text(live.error)
              Button("Retry") { attempt += 1 }
            }
            if !invitation.isEmpty {
              Link("Open in Browser", destination: Account.web.appending(path: "r/" + invitation))
            }
          }.padding(26)
        }
      }.frame(maxWidth: .infinity, maxHeight: .infinity).navigationTitle(live.name)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button("Done") {
              live.stageChanges()
              dismiss()
            }
          }
          if let ed = live.editor {
            ToolbarItemGroup(placement: .primaryAction) {
              Text(LocalizedStringKey(live.status)).font(.caption)
              Button {
                manage = true
              } label: {
                Image(systemName: "person.2")
              }
              if let save {
                Button("Save as New Drawing") {
                  save(ed.scene)
                  dismiss()
                }
              }
            }
          }
        }
    }.task(id: attempt) { await live.run(invitation, copy, title) }
      .sheet(isPresented: $manage) {
        NavigationStack {
          List {
            if live.owner {
              Button("Create Invitation") { Task { await live.share() } }
              if let link = live.invite {
                ShareLink("Share Invitation", item: link)
                Text("One device · Valid for one hour").font(.caption)
              }
            }
            ForEach(live.members) { m in
              VStack(alignment: .leading) {
                Text(m.user_id)
                Text(LocalizedStringKey(m.role)).font(.caption)
                if m.role == "pending" && live.owner { Button("Review Request") { candidate = m } }
              }
            }
          }.navigationTitle("Room members").toolbar { Button("Done") { manage = false } }
        }.frame(minWidth: 320, minHeight: 390)
          .confirmationDialog(
            "Verify the participant’s public key",
            isPresented: Binding(get: { candidate != nil }, set: { if !$0 { candidate = nil } }),
            titleVisibility: .visible, presenting: candidate
          ) { m in
            Button("Allow Editing") { Task { await live.approve(m, "editor") } }
            Button("View Only") { Task { await live.approve(m, "viewer") } }
          } message: { m in
            Text(m.pub)
          }
      }
  }
}

public struct RoomLibrary: View {
  struct Card: Identifiable {
    let id: String, title: String, role: String, seq: Int
  }
  let open: (String) -> Void
  @State private var cards = [Card]()
  @State private var error = ""
  @State private var loaded = false
  @State private var signIn = false
  public init(open: @escaping (String) -> Void) { self.open = open }
  public var body: some View {
    Group {
      if !loaded {
        ProgressView("Loading rooms…")
      } else if signIn {
        ContentUnavailableView {
          Label("Shared drawings", systemImage: "person.2")
        } description: {
          Text("Sign in to see your approved rooms. Your personal drawings stay on this device.")
        } actions: {
          Button("Sign in with Flowcy") {
            Task {
              do {
                try await Account.shared.signIn()
                await refresh()
              } catch { self.error = error.localizedDescription }
            }
          }.buttonStyle(.borderedProminent)
        }
      } else {
        List {
          if cards.isEmpty { Text("Open an invitation to join your first room.") }
          ForEach(cards) { card in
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
          Button("Sign Out") {
            Account.shared.logout()
            cards = []
            signIn = true
          }
        }
      }
    }.frame(maxWidth: .infinity, maxHeight: .infinity).task { await refresh() }
      .alert("Room access", isPresented: Binding(get: { !error.isEmpty }, set: { _ in error = "" }))
    {
      Button("Retry") { Task { await refresh() } }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text(error)
    }
  }
  func refresh() async {
    loaded = false
    defer { loaded = true }
    do {
      let sync = Sync()
      try await sync.register()
      let list: [Value] = try await sync.api("rooms")
      var next = [Card]()
      for row in list {
        guard let id = row.fields["id"]?.text else { continue }
        sync.room = id
        let info: RoomState = try await sync.api("state")
        var title = String(localized: "Waiting for approval")
        if let v = info.epoch, let envelope = info.envelope,
          let sender = info.members?.first(where: { $0.role == "owner" }), let label = info.title
        {
          let prefix = "\(id)/\(v)/"
          let key = try RoomCrypto.unwrap(
            envelope, using: sync.priv, owner: sender.pub, scope: prefix + "key/" + sync.device)
          title = try JSONDecoder().decode(
            String.self, from: RoomCrypto.open(label, key: key, scope: prefix + "title"))
        }
        next.append(Card(id: id, title: title, role: info.role, seq: info.seq ?? 0))
      }
      cards = next
      signIn = false
    } catch let e as URLError where e.code == .userAuthenticationRequired {
      cards = []
      signIn = true
    } catch {
      cards = []
      self.error = error.localizedDescription
    }
  }
}
