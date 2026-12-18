#if DEBUG
  import CryptoKit
  import DrawingCore
  import DrawingEditor
  import Foundation

  extension RoomSession {
    /// Exercise the owner UI in the isolated review library without signing in or posting a drawing.
    public static func reviewRequest(_ editor: Editor, title: String, root: URL) async throws -> RoomSession {
      let session = RoomSession(transport: ReviewRoom(), root: root, editor: editor)
      try await session.startSharing(title: title)
      return session
    }
  }

  @MainActor private final class ReviewRoom: RoomTransport {
    private let guest = Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation
    private var owner = [String: Value]()
    private var snapshot = [String: Value]()
    private var pending = true
    private let editor = Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation

    func call<T: Decodable>(_ route: String, _ body: [String: Value]?) async throws -> T {
      let data = body ?? [:]
      var reply = [String: Value]()
      switch route {
      case "me": reply["user"] = .string("review-owner")
      case "register":
        owner = data
        owner["role"] = .string("owner")
        owner["user_id"] = .string("review-owner")
        owner["name"] = .string("Mia")
      case "create": snapshot = data
      case "state":
        let guest: Value = .object([
          "device": .string(digest(self.guest)), "user_id": .string("review-guest"), "name": .string("Jake"),
          "pub": .string(self.guest.base64EncodedString()), "role": .string("pending"),
        ])
        let active: Value = .object([
          "device": .string(digest(editor)), "user_id": .string("review-editor"), "name": .string("Rae"),
          "pub": .string(editor.base64EncodedString()), "role": .string("editor"),
        ])
        reply = snapshot
        reply["members"] = .array([.object(owner), active] + (pending ? [guest] : []))
        reply["role"] = .string("owner")
        reply["seq"] = .number(0)
      case "history":
        reply = ["start": .number(0), "ops": .array([])]
        reply["snapshot"] = snapshot["body"]
      case "approve", "decline": pending = false
      case "invite": reply["id"] = .string("review-invitation")
      case "append": reply["seq"] = .number(0)
      default: throw DrawingError.invalid
      }
      return try JSONDecoder().decode(T.self, from: JSONEncoder().encode(reply))
    }
  }
#endif
