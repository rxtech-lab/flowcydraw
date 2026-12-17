import CryptoKit
import DrawingCore
import Foundation
import Testing

@testable import DrawingCollaboration

@Test func browserEnvelope() throws {
  let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent().appending(
      path: "shared/protocol/fixtures/browser-to-swift.json")
  let v = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: fixture))
  let device = try Curve25519.KeyAgreement.PrivateKey(
    rawRepresentation: Data(base64Encoded: v["privateKey"]!)!)
  let key = try RoomCrypto.unwrap(
    v["envelope"]!, using: device, owner: v["owner"]!, scope: "fixture/1/key/apple")
  let data = try RoomCrypto.open(v["cipher"]!, key: key, scope: "fixture/1/title")
  #expect(try JSONDecoder().decode(String.self, from: data) == "FlowcyDraw ☀️")
  #expect(throws: (any Error).self) {
    try RoomCrypto.open(v["cipher"]!, key: key, scope: "fixture/2/title")
  }
}
@Test func collaboration() throws {
  var e = Element(kind: "ellipse", at: .zero)
  e.raw["versionNonce"] = .number(9)
  var updated = e
  updated.raw["versionNonce"] = .number(3)
  updated.raw["isDeleted"] = .flag(true)
  let unrelated = Element(kind: "rectangle", at: .zero)
  #expect(Merge.elements([e], [updated, unrelated]) == [updated, unrelated])
  #expect(Merge.elements([updated], [e]) == [updated])
  #expect(Merge.elements([e], [updated], active: [e.id]) == [e])
  let shuffled = (0..<5).map { _ in [e, unrelated, updated, updated, e].shuffled() }
  for events in shuffled {
    let result = events.reduce([Element]()) { Merge.elements($0, [$1]) }
    #expect(result.count == 2 && result.contains(updated))
  }
}

@Test func roomQueueSurvivesRelaunch() throws {
  let root = try directory()
  let queue = RoomOutbox(room: "history", epoch: 1, device: "me", root: root)
  let client = UUID()
  let key = SymmetricKey(size: .bits256)
  var scene = Scene()
  scene.appendFlow(["private drawing", "never in plaintext"], at: .zero)
  try queue.put(scene, key: key, client: client, sequence: 7)
  let first = try #require(queue.pending().first)
  scene.appendFlow(["new edit"], at: .zero)
  try queue.put(scene, key: key, client: client, sequence: 8)
  try queue.acknowledge(first)
  let restarted = RoomOutbox(room: "history", epoch: 1, device: "me", root: root)
  let pending = try #require(restarted.pending().first)
  #expect(pending.sequence == 8)
  #expect(try RoomOutbox(room: "history", epoch: 2, device: "me", root: root).pending().isEmpty)
  #expect(try RoomOutbox(room: "history", epoch: 1, device: "other", root: root).pending().isEmpty)
  let disk = try Data(contentsOf: queue.directory.appending(path: client.uuidString))
  #expect(!String(decoding: disk, as: UTF8.self).contains("private drawing"))
  let data = try RoomCrypto.open(
    pending.body, key: key, scope: queue.scope + client.uuidString + "/8")
  #expect(try Scene(data: data) == scene)
  try restarted.acknowledge(pending)
  #expect(try restarted.pending().isEmpty)
}
