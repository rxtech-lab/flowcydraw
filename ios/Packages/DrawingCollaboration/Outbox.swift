import CryptoKit
import DrawingCore
import Foundation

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

  init(room: String, epoch: Int, device: String, root: URL = .applicationSupportDirectory) {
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
  func acknowledge(_ batch: Batch) throws {
    let path = directory.appending(path: batch.client.uuidString)
    guard FileManager.default.fileExists(atPath: path.path) else { return }
    let latest = try JSONDecoder().decode(Batch.self, from: Data(contentsOf: path))
    if latest == batch { try FileManager.default.removeItem(at: path) }
  }
  func clear() throws {
    for batch in try pending() { try acknowledge(batch) }
  }
}
