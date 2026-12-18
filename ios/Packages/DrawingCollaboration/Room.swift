import CryptoKit
import DrawingCore
import DrawingEditor
import Foundation
import SwiftUI

struct Member: Decodable, Identifiable, Sendable {
  let device: String, role: String, user_id: String, pub: String
  var name: String?
  var id: String { device }
  var displayName: String {
    guard let value = name?.trimmingCharacters(in: .whitespacesAndNewlines),
      !value.isEmpty, value != user_id else { return String(localized: "Member") }
    return value
  }
  var color: String {
    let palette = ["#265dc2", "#ae3831", "#08765f", "#7943bc", "#a33872", "#92610c"]
    return palette[user_id.utf8.reduce(0) { ($0 * 31 + Int($1)) % palette.count }]
  }
}
struct RoomState: Decodable {
  let role: String
  var epoch: Int?, title: String?, members: [Member]?, envelope: String?, paused: Int?, seq: Int?
  var invitationActive: Bool?
}
private struct History: Decodable {
  struct Op: Decodable { let seq: Int, client_id: String, client_seq: Int, body: String }
  let start: Int, snapshot: String, ops: [Op]
}
struct Presence: Codable {
  struct Info: Codable {
    struct Pointer: Codable { var x: Double, y: Double, tool: String }
    var username: String, pointer: Pointer
  }
  var device: String, info: Info
}
@MainActor protocol RoomTransport {
  var roomIdentity: RoomIdentity? { get }
  func call<T: Decodable>(_ route: String, _ body: [String: Value]?) async throws -> T
}
extension RoomTransport {
  var roomIdentity: RoomIdentity? { nil }
}
extension Account: RoomTransport {}

/// A session follows the workspace editor across sign-in, network loss and approval.
@Observable @MainActor public final class RoomSession: Identifiable {
  public let id = UUID()
  public internal(set) var editor: Editor?
  public private(set) var status = "Connecting…"
  public var error = ""
  public private(set) var invite: URL?
  public private(set) var inviting = false
  public private(set) var responding = false
  public private(set) var owner = false
  public private(set) var pending = false
  public private(set) var name = ""
  public internal(set) var room = ""
  public private(set) var device = ""
  public private(set) var remoteRevision = 0
  public var retry = 0
  public private(set) var stopped = false
  let invitation: String
  let expectedDevice: String?
  let transport: any RoomTransport
  let root: URL
  var members = [Member]()
  var participants: [Member] {
    var seen = Set<String>()
    return members.filter { $0.role != "pending" && seen.insert($0.user_id).inserted }
  }
  var people = [String: Presence]()
  private var lastSeen = [String: Date]()
  var user = ""
  var priv = Curve25519.KeyAgreement.PrivateKey()
  var key = SymmetricKey(size: .bits256)
  var epoch = 1
  var seq = -1
  var sent = 0
  var batch = 0
  var events: Task<Void, Never>?
  private var writable = false
  private var offline = false
  private var verified = false
  public var requestCount: Int { owner ? members.filter { $0.role == "pending" }.count : 0 }

  public convenience init(invitation: String = "", editor: Editor? = nil, room: String = "", device: String? = nil) {
    self.init(
      transport: Account.shared, root: DrawingStorage.applicationSupport,
      invitation: invitation, editor: editor, room: room, device: device)
  }

  init(transport: any RoomTransport, root: URL, invitation: String = "",
       editor: Editor? = nil, room: String = "", device: String? = nil) {
    self.invitation = invitation
    self.editor = editor
    self.room = room
    expectedDevice = device
    self.transport = transport
    self.root = root
    sent = editor?.revision ?? 0
    if !room.isEmpty {
      editor?.shared = true
      editor?.readOnly = true
    }
  }

  var sendingPresence = false
  var lastCursor = Date.distantPast
  let client = UUID()
  var outbox: RoomOutbox { RoomOutbox(room: room, epoch: epoch, device: device, root: root) }
  private var grant: RoomGrant {
    RoomGrant(room: room, identity: RoomIdentity(user: user, key: priv), root: root)
  }
  public func stageChanges() {
    do { try enqueueChanges() } catch { self.error = error.localizedDescription }
  }
  private func enqueueChanges() throws {
    guard writable, let editor, editor.revision != sent, !room.isEmpty else { return }
    batch += 1
    try outbox.put(editor.committedScene, key: key, client: client, sequence: batch)
    sent = editor.revision
    if !offline { status = "Waiting to sync" }
  }

  var prefix: String { "\(room)/\(epoch)/" }
  func api<T: Decodable>(_ route: String, _ data: [String: Value] = [:]) async throws -> T {
    var payload = data
    payload["room"] = .string(room)
    payload["epoch"] = .number(Double(epoch))
    payload["device"] = .string(device)
    let result: T = try await transport.call(route, payload)
    try Task.checkCancellation()
    return result
  }
  func register() async throws {
    let me: [String: String] = try await transport.call("me", nil)
    try Task.checkCancellation()
    guard let user = me["user"], !user.isEmpty, self.user.isEmpty || user == self.user else {
      throw DrawingError.permission
    }
    if let identity = transport.roomIdentity {
      guard identity.user == user else { throw DrawingError.permission }
      priv = identity.key
    } else if transport is Account {
      guard expectedDevice == nil, device.isEmpty else { throw DrawingError.permission }
      try Secrets.add("device/" + user, priv.rawRepresentation)
    }
    let pub = priv.publicKey.rawRepresentation
    guard device.isEmpty || device == digest(pub) else { throw DrawingError.permission }
    self.user = user
    device = digest(pub)
    if let expectedDevice, device != expectedDevice { throw DrawingError.permission }
    let _: Value = try await api("register", ["pub": .string(pub.base64EncodedString())])
  }

  // An existing local drawing alone does not grant editing rights. Require the
  // same signed-in account, device, and last approved room epoch, even on relaunch.
  private func restoreAccess() throws -> Bool {
    guard !room.isEmpty, let expectedDevice, let identity = transport.roomIdentity,
      expectedDevice == identity.device
    else { return false }
    priv = identity.key
    device = expectedDevice
    user = identity.user
    guard let access = try grant.load() else { return false }
    epoch = access.epoch
    key = access.key
    // A crash between staging an edit and autosaving its project file can
    // leave the file behind the encrypted queue. Recover that work offline.
    if let editor, !editor.interacting {
      var restored = editor.scene
      for batch in try outbox.pending() {
        try merge(outbox.open(batch, key: key), into: &restored)
      }
      if restored != editor.scene {
        editor.scene = restored
        remoteRevision += 1
      }
    }
    writable = !access.paused
    return true
  }

  /// Projects can deliver a closed drawing's queued changes without opening an
  /// editor, starting a presence stream or polling rooms with no local work.
  public func syncPending() async throws {
    guard editor == nil, try restoreAccess(), !(try outbox.pending()).isEmpty else { return }
    try await register()
    try await sync(uploadOnly: true)
  }

  public func startSharing(title: String) async throws {
    guard let editor, !editor.readOnly, !editor.interacting else { throw DrawingError.changed }
    try await register()
    guard !editor.interacting else { throw DrawingError.changed }
    sent = editor.revision
    try await create(editor.committedScene, title)
    editor.shared = true
    stageChanges()
  }

  public func connect() async {
    stopped = false
    error = ""
    status = "Connecting…"
    if !verified, (try? restoreAccess()) == true { editor?.readOnly = !writable }
    defer {
      events?.cancel()
      events = nil
      people = [:]
    }
    var registered = false
    while !Task.isCancelled {
      do {
        if !registered {
          try await register()
          registered = true
        }
        if room.isEmpty {
          if invitation.hasPrefix("room-") {
            room = String(invitation.dropFirst(5))
          } else {
            let result: [String: String] = try await api("join", ["id": .string(invitation)])
            guard let rid = result["room"] else { throw DrawingError.permission }
            room = rid
          }
        }
        try await sync()
        try await Task.sleep(for: .milliseconds(850))
      } catch {
        guard !Task.isCancelled else { return }
        stageChanges()
        people = [:]
        if let network = error as? URLError, network.code != .userAuthenticationRequired {
          if let account = transport as? Account, !account.isSignedIn || account.roomDevice != device {
            writable = false
          }
          offline = true
          editor?.readOnly = !writable
          status = "Offline · Reconnecting…"
          try? await Task.sleep(for: .seconds(2))
          continue
        }
        writable = false
        editor?.readOnly = true
        stopped = true
        members = []
        status = "Sync paused"
        self.error = error as? DrawingError == .permission
          ? String(localized: "Access denied or invitation expired.") : error.localizedDescription
        return
      }
    }
  }
  func create(_ copy: DrawingCore.Scene, _ title: String) async throws {
    guard !copy.protectedFile else { throw DrawingError.protectedFile }
    room = UUID().uuidString
    do {
      let body = try RoomCrypto.seal(copy.data(), key: key, scope: prefix + "snapshot/0")
      let label = try RoomCrypto.seal(
        JSONEncoder().encode(title), key: key, scope: prefix + "title")
      let env = try RoomCrypto.wrap(
        key, from: priv, to: priv.publicKey.rawRepresentation.base64EncodedString(),
        scope: prefix + "key/" + device)
      guard body.utf8.count < 4_900_000 else { throw DrawingError.large }
      let _: Value = try await api(
        "create", ["body": .string(body), "title": .string(label), "envelope": .string(env)])
      seq = 0
      owner = true
      name = title
      writable = true
      // The room already exists on the server. A disk error should not
      // orphan it; the first state refresh retries the local write.
      do { try rememberAccess(paused: false) } catch { self.error = error.localizedDescription }
    } catch {
      room = ""
      throw error
    }
  }

  private func rememberAccess(paused: Bool) throws {
    let access = RoomGrant.Access(epoch: epoch, secret: key.withUnsafeBytes { Data($0) }, paused: paused)
    let saved = try grant.load()
    if let saved, saved.epoch != epoch {
      guard saved.epoch < epoch else { throw URLError(.badServerResponse) }
      let previous = RoomOutbox(room: room, epoch: saved.epoch, device: device, root: root)
      try outbox.migrate(from: previous, oldKey: saved.key, key: key)
    }
    if saved != access { try grant.save(access) }
  }

  private func syncRequest<T: Decodable>(_ route: String, _ data: [String: Value] = [:]) async throws -> T {
    do {
      return try await api(route, data)
    } catch DrawingError.permission {
      // Membership can be revoked between state and append/history.
      try revokeAccess()
      throw DrawingError.permission
    }
  }

  private func revokeAccess() throws {
    verified = false
    owner = false
    invite = nil
    members = []
    writable = false
    editor?.readOnly = true
    try grant.remove()
  }

  func sync(uploadOnly: Bool = false) async throws {
    let displayed = invite
    let state: RoomState = try await syncRequest(
      "state", displayed.map { ["id": .string($0.lastPathComponent)] } ?? [:])
    if displayed == invite && state.invitationActive == false { invite = nil }
    offline = false
    pending = state.role == "pending"
    if pending {
      status = "Waiting for approval"
      try revokeAccess()
      return
    }
    guard let v = state.epoch, let envelope = state.envelope, let list = state.members,
      let sender = list.first(where: { $0.role == "owner" }), let target = state.seq
    else { throw DrawingError.permission }
    members = list
    lastSeen = lastSeen.filter { Date().timeIntervalSince($0.value) < 6 }
    people = people.filter { lastSeen[$0.key] != nil }
    owner = state.role == "owner"
    let writer = owner || state.role == "editor"
    let allowed = writer && state.paused != 1
    let refresh = !verified || epoch != v
    if refresh && allowed && editor?.interacting == true { return }
    if writer { try enqueueChanges() }
    if refresh {
      epoch = v
      seq = -1
      editor?.readOnly = true
      writable = false
      people = [:]
      key = try RoomCrypto.unwrap(
        envelope, using: priv, owner: sender.pub, scope: prefix + "key/" + device)
      name = try JSONDecoder().decode(
        String.self, from: RoomCrypto.open(state.title ?? "", key: key, scope: prefix + "title"))
    }
    if refresh || writable != allowed {
      if writer { try rememberAccess(paused: !allowed) } else { try grant.remove() }
    }
    verified = true
    writable = allowed
    if !writable { editor?.readOnly = true }
    var latest = target
    let sending = batch
    if writable {
      for batch in try outbox.pending() {
        struct Receipt: Decodable { let seq: Int }
        let receipt: Receipt = try await syncRequest(
          "append", [
            "client": .string(batch.client.uuidString),
            "clientSeq": .number(Double(batch.sequence)), "body": .string(batch.body),
          ])
        latest = max(latest, receipt.seq)
        try outbox.acknowledge(batch)
      }
    }
    if uploadOnly { return }
    if latest > seq {
      guard editor?.interacting != true else { return }
      try await catchUp(to: latest)
      guard seq >= latest else { return }
    }
    editor?.readOnly = !writable
    status = state.paused == 1 ? "Replacing key" : !writable ? "View only"
      : editor?.revision == sent && sending == batch ? "Live" : "Waiting to sync"
    if events == nil { try await listen() }
  }

  private func merge(_ other: DrawingCore.Scene, into scene: inout DrawingCore.Scene) throws {
    guard !other.protectedFile else { throw DrawingError.protectedFile }
    scene.elements = Merge.elements(scene.elements, other.elements)
    if let files = other.meta["files"] {
      scene.meta["files"] = .object((scene.meta["files"]?.fields ?? [:]).merging(files.fields) { _, v in v })
    }
  }

  // Fold each page into a temporary scene. Don't retain an entire room's
  // history in memory or replace the offline copy with a partial replay.
  private func catchUp(to target: Int) async throws {
    var cursor = seq
    let initialRevision = editor?.revision
    var replay = cursor < 0 ? nil : editor?.scene
    while cursor < target {
      let history: History = try await syncRequest("history", ["seq": .number(Double(cursor))])
      guard editor?.interacting != true else { return }
      // A user may have edited the offline copy while the initial replay was
      // in flight. Let the next poll upload those edits before replacing it.
      if seq < 0 && editor?.revision != initialRevision { return }
      if cursor < 0 {
        let scene = try DrawingCore.Scene(
          data: RoomCrypto.open(history.snapshot, key: key, scope: prefix + "snapshot/\(history.start)"))
        guard !scene.protectedFile else { throw DrawingError.protectedFile }
        replay = scene
        cursor = history.start
      }
      guard var scene = replay, cursor >= target || !history.ops.isEmpty else { throw DrawingError.changed }
      for op in history.ops {
        guard op.seq == cursor + 1 else { throw DrawingError.changed }
        let other = try DrawingCore.Scene(
          data: RoomCrypto.open(op.body, key: key, scope: prefix + "op/\(op.client_id)/\(op.client_seq)"))
        try merge(other, into: &scene)
        cursor = op.seq
      }
      replay = scene
    }
    guard var scene = replay else { throw DrawingError.invalid }
    if let editor {
      if editor.revision != initialRevision { try merge(editor.scene, into: &scene) }
      if editor.scene != scene {
        editor.scene = scene
        remoteRevision += 1
      }
    } else {
      editor = Editor(scene: scene, shared: true)
    }
    seq = cursor
  }

  func listen() async throws {
    guard let account = transport as? Account else { return }
    var req = try await account.request("events")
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
          self.lastSeen[update.device] = Date()
          self.people[update.device] = update
        }
      } catch {
        // The next successful room sync reconnects the event stream.
      }
    }
  }
  public func pointer(_ p: CGPoint) {
    guard events != nil, !sendingPresence, Date().timeIntervalSince(lastCursor) > 0.05 else { return }
    lastCursor = Date()
    let event = Presence(
      device: device,
      info: .init(
        username: members.first { $0.device == device }?.displayName ?? "", pointer: .init(x: p.x, y: p.y, tool: "pointer")))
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
  func share() async throws {
    guard owner, !inviting else { return }
    inviting = true
    defer { inviting = false }
    struct Invitation: Decodable { let id: String }
    let result: Invitation = try await api("invite")
    invite = try RoomInvitation.link(for: result.id)
  }

  public func createInvitation() async {
    error = ""
    do { try await share() } catch { self.error = error.localizedDescription }
  }

  func approve(_ member: Member, _ role: String) async {
    guard owner, !responding, members.contains(where: { $0.id == member.id && $0.role == "pending" && $0.pub == member.pub }) else { return }
    responding = true
    error = ""
    defer { responding = false }
    do {
      if role == "decline" {
        let _: Value = try await api("decline", ["target": .string(member.device)])
      } else {
        let env = try RoomCrypto.wrap(
          key, from: priv, to: member.pub, scope: prefix + "key/" + member.device)
        let _: Value = try await api(
          "approve", ["target": .string(member.device), "role": .string(role), "envelope": .string(env)])
      }
      members.removeAll { $0.id == member.id }
    } catch { self.error = error.localizedDescription }
  }
}
