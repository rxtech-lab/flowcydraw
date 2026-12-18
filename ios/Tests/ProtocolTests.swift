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

@MainActor @Test func remoteSignInAndEditorOrigins() {
  let config = Account.configuration
  #expect(config.issuer == "https://auth.rxlab.app")
  #expect(config.clientID == "client_1253bc874fa448c29090dfee3c5b6a9e")
  #expect(config.redirectURI == "flowcydraw://signed-in")
  #expect(config.nativePasswordTokenURL?.absoluteString == "https://auth.rxlab.app/api/oauth/token")
  #expect(config.uiSchemaURL(flow: .signin)?.host == "auth.rxlab.app")
  #expect(config.userInfoURL?.host == "auth.rxlab.app")
  #expect(config.passkeyChallengeURL?.host == "auth.rxlab.app")
  #expect(config.passkeyRelyingPartyIdentifier == "rxlab.app")
  #expect(Account.apiURL(for: "agent/usage").absoluteString == "https://www.flowcy.dev/api/v1/agent/usage")
  for route in ["agent/models", "agent/chat", "rooms", "events"] {
    #expect(Account.apiURL(for: route) == Account.web.appending(path: "api/" + route))
  }
  #if DEBUG
    #expect(Account.web.absoluteString == "http://localhost:3000")
  #else
    #expect(Account.web.absoluteString == "https://draw.flowcy.app")
  #endif
}

@MainActor @Test func roomInvitationLinks() {
  let origin = "https://draw.flowcy.app"
  #expect(RoomInvitation.identifier(in: "  \(origin)/r/a_B-12\n") == "a_B-12")
  #expect(RoomInvitation.identifier(in: "\(origin)/r/room-abc") == "room-abc")
  #expect(RoomInvitation.identifier(in: "\(Account.web)/r/abc") == "abc")
  #if !DEBUG
    #expect(RoomInvitation.identifier(in: "http://localhost:3000/r/abc") == nil)
  #endif
  for link in [
    "", "\(origin)/r/", "\(origin)/r/room-", "\(origin)/r/a/b", "\(origin)/r/a%2Fb",
    "\(origin)/r/..", "\(origin)/r/abc def", "\(origin)/r/" + String(repeating: "a", count: 129),
    "\(origin):8888/r/abc", "https://person@draw.flowcy.app/r/abc", "https://draw.flowcy.app.test/r/abc",
    "http://draw.flowcy.app/r/abc", "http://localhost:3001/r/abc", "flowcydraw://signed-in?code=abc",
  ] {
    #expect(RoomInvitation.identifier(in: link) == nil)
  }
}

@MainActor @Test func generatedInvitationIsJoinable() throws {
  let token = "aB_12-cdE"
  let link = try RoomInvitation.link(for: token)
  #expect(link.absoluteString == "\(Account.web)/r/\(token)")
  #expect(RoomInvitation.identifier(in: link.absoluteString) == token)
  for invalid in ["", "room-internal", "invalid/path", "a?b", "a#b", ".."] {
    #expect(throws: URLError.self) { try RoomInvitation.link(for: invalid) }
  }
}
