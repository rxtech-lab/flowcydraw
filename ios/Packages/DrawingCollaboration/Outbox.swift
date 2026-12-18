import CryptoKit
import DrawingCore
import Foundation

struct RoomIdentity {
  let user: String
  let key: Curve25519.KeyAgreement.PrivateKey
  var device: String { digest(key.publicKey.rawRepresentation) }
}

/// Keep the last verified writer's key separate from the drawing. Only this account's
/// device key can unlock it, and a fresh membership check is required before upload.
struct RoomGrant {
  struct Access: Codable, Equatable {
    let epoch: Int
    let secret: Data
    let paused: Bool
    var key: SymmetricKey { SymmetricKey(data: secret) }
  }

  let file: URL
  private let scope: String
  private let key: SymmetricKey

  init(room: String, identity: RoomIdentity, root: URL) {
    scope = "\(room)/offline/\(identity.device)/\(identity.user)"
    file = root.appending(path: "FlowcyDraw/RoomAccess/" + digest(Data(scope.utf8)))
    key = HKDF<SHA256>.deriveKey(
      inputKeyMaterial: SymmetricKey(data: identity.key.rawRepresentation),
      salt: Data("FlowcyDraw offline access".utf8), info: Data(scope.utf8), outputByteCount: 32)
  }

  func load() throws -> Access? {
    guard FileManager.default.fileExists(atPath: file.path) else { return nil }
    let body = try String(contentsOf: file, encoding: .utf8)
    let clear = try RoomCrypto.open(body, key: key, scope: scope)
    return try JSONDecoder().decode(Access.self, from: clear)
  }

  func save(_ access: Access) throws {
    let body = try RoomCrypto.seal(JSONEncoder().encode(access), key: key, scope: scope)
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700])
    try Data(body.utf8).write(to: file, options: .atomic)
  }

  func remove() throws {
    if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
  }
}

// A complete encrypted scene supersedes earlier unconfirmed local changes.
// Each window has its own file, so different windows never replace each other's work.
struct RoomOutbox {
  struct Batch: Codable, Equatable {
    let client: UUID
    let sequence: Int
    let body: String
  }
  let directory: URL
  let scope: String

  init(room: String, epoch: Int, device: String, root: URL = DrawingStorage.applicationSupport) {
    scope = "\(room)/\(epoch)/op/\(device)/"
    directory = root.appending(
      path: "FlowcyDraw/Outbox/" + digest(Data(scope.utf8)), directoryHint: .isDirectory)
  }
  func put(_ scene: Scene, key: SymmetricKey, client: UUID, sequence: Int) throws {
    let context = scope + client.uuidString + "/\(sequence)"
    let body = try RoomCrypto.seal(scene.data(), key: key, scope: context)
    let bytes = try JSONEncoder().encode(Batch(client: client, sequence: sequence, body: body))
    guard bytes.count < 4_900_000 else { throw DrawingError.large }
    try FileManager.default.createDirectory(
      at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    try bytes.write(to: directory.appending(path: client.uuidString), options: .atomic)
  }
  func pending() throws -> [Batch] {
    guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
    return try FileManager.default.contentsOfDirectory(
      at: directory, includingPropertiesForKeys: nil
    )
    .filter { UUID(uuidString: $0.lastPathComponent) != nil }
    .map { try JSONDecoder().decode(Batch.self, from: Data(contentsOf: $0)) }
  }
  func open(_ batch: Batch, key: SymmetricKey) throws -> Scene {
    let context = scope + batch.client.uuidString + "/\(batch.sequence)"
    return try Scene(data: RoomCrypto.open(batch.body, key: key, scope: context))
  }
  func acknowledge(_ batch: Batch) throws {
    let path = directory.appending(path: batch.client.uuidString)
    guard FileManager.default.fileExists(atPath: path.path) else { return }
    let latest = try JSONDecoder().decode(Batch.self, from: Data(contentsOf: path))
    if latest == batch { try FileManager.default.removeItem(at: path) }
  }
  /// A remaining editor can replay offline work after the owner rotates the key.
  /// Preserve the client sequence so the server can recognize a lost acknowledgement.
  func migrate(from old: RoomOutbox, oldKey: SymmetricKey, key: SymmetricKey) throws {
    guard old.scope != scope else { return }
    for batch in try old.pending() {
      if !(try pending()).contains(where: { $0.client == batch.client && $0.sequence >= batch.sequence }) {
        try put(old.open(batch, key: oldKey), key: key, client: batch.client, sequence: batch.sequence)
      }
      try old.acknowledge(batch)
    }
  }
  func clear() throws {
    for batch in try pending() { try acknowledge(batch) }
  }
}
