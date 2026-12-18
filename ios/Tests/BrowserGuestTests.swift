#if os(macOS)
  import DrawingCore
  import DrawingEditor
  import Foundation
  import Testing

  @testable import DrawingCollaboration

  // The browser fixture provides a temporary local database and signed test session.
  @MainActor private final class TestRoomServer: RoomTransport {
    let origin: URL
    let token: String
    var offline = false

    init(origin: URL, token: String) {
      self.origin = origin
      self.token = token
    }

    func call<T: Decodable>(_ route: String, _ body: [String: Value]?) async throws -> T {
      if offline { throw URLError(.notConnectedToInternet) }
      var request = URLRequest(url: origin.appending(path: "api/" + route), timeoutInterval: 5)
      request.httpShouldHandleCookies = false
      request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
      if let body {
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
      }
      let (data, response) = try await URLSession.shared.data(for: request)
      try #require(
        (response as? HTTPURLResponse)?.statusCode == 200, "Room request failed at \(route)")
      return try JSONDecoder().decode(T.self, from: data)
    }
  }

  @MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["FLOWCY_TEST_SESSION"] != nil))
  func nativeOwnerWebGuest() async throws {
    let env = ProcessInfo.processInfo.environment
    let root = URL(fileURLWithPath: try #require(env["FLOWCY_TEST_ROOM"]))
    let origin = try #require(URL(string: env["FLOWCY_TEST_ORIGIN"] ?? ""))
    try #require(origin.scheme == "http" && origin.host == "localhost")
    let server = TestRoomServer(origin: origin, token: try #require(env["FLOWCY_TEST_SESSION"]))
    let session = RoomSession(transport: server, root: root)
    var scene = Scene()
    scene.elements = [.label("From the Mac", at: .zero)]
    let editor = Editor(scene: scene)
    session.editor = editor
    try await session.startSharing(title: "Design review")
    await session.createInvitation()
    let live = Task { await session.connect() }
    defer { live.cancel() }
    let url = try #require(session.invite)
    try url.path.write(to: root.appending(path: "invite"), atomically: true, encoding: .utf8)

    func waitForSync(_ condition: () -> Bool) async throws {
      let deadline = ContinuousClock.now + .seconds(20)
      while !condition() {
        guard ContinuousClock.now < deadline else { throw URLError(.timedOut) }
        try await Task.sleep(for: .milliseconds(200))
        try #require(!session.stopped, "\(session.error)")
      }
    }
    let proof = root.appending(path: "guest")
    try await waitForSync {
      session.requestCount == 1 && FileManager.default.fileExists(atPath: proof.path)
    }
    let guest = try #require(session.members.first { $0.role == "pending" })
    let publicKey = try String(contentsOf: proof, encoding: .utf8)
    try #require(guest.user_id == "Browser guest" && publicKey == guest.pub)
    await session.approve(guest, "editor")
    try #require(session.error.isEmpty)
    try await waitForSync { editor.scene.visible.contains { $0.kind == "rectangle" } }
    #expect(session.editor === editor)

    server.offline = true
    try await waitForSync { session.status == "Offline · Reconnecting…" }
    try #require(!editor.readOnly)
    editor.insertLabel("Back online", at: .init(x: 0, y: 70))
    session.stageChanges()
    #expect(try session.outbox.pending().count == 1)
    server.offline = false
    try await waitForSync { session.status == "Live" }
    #expect(try session.outbox.pending().isEmpty)
  }
#endif
