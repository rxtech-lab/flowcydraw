import CryptoKit
import DrawingCore
import Foundation
import Security
import RxAuthSwift

public enum RoomCrypto {
  public static func seal(_ bytes: Data, key: SymmetricKey, scope: String) throws -> String {
    let box = try AES.GCM.seal(bytes, using: key, authenticating: Data(scope.utf8))
    guard let combined = box.combined else { throw DrawingError.invalid }
    return combined.base64EncodedString()
  }
  public static func open(_ body: String, key: SymmetricKey, scope: String) throws -> Data {
    guard let bytes = Data(base64Encoded: body) else { throw DrawingError.invalid }
    return try AES.GCM.open(.init(combined: bytes), using: key, authenticating: Data(scope.utf8))
  }
  static func derive(
    _ privateKey: Curve25519.KeyAgreement.PrivateKey, _ peer: String, _ scope: String
  ) throws -> SymmetricKey {
    guard let b = Data(base64Encoded: peer) else { throw DrawingError.invalid }
    let shared = try privateKey.sharedSecretFromKeyAgreement(with: .init(rawRepresentation: b))
    return shared.hkdfDerivedSymmetricKey(
      using: SHA256.self, salt: Data("FlowcyDraw v1".utf8), sharedInfo: Data(scope.utf8),
      outputByteCount: 32)
  }
  public static func wrap(
    _ key: SymmetricKey, from device: Curve25519.KeyAgreement.PrivateKey, to recipient: String,
    scope: String
  ) throws -> String {
    let raw = key.withUnsafeBytes { Data($0).base64EncodedString() }
    let message = try seal(
      JSONEncoder().encode(raw), key: derive(device, recipient, scope), scope: scope)
    return try JSONEncoder().encode([
      device.publicKey.rawRepresentation.base64EncodedString(), message,
    ]).base64EncodedString()
  }
  public static func unwrap(
    _ envelope: String, using device: Curve25519.KeyAgreement.PrivateKey, owner: String,
    scope: String
  ) throws -> SymmetricKey {
    guard let data = Data(base64Encoded: envelope) else { throw DrawingError.invalid }
    let pair = try JSONDecoder().decode([String].self, from: data)
    guard pair.count == 2, pair[0] == owner else { throw DrawingError.permission }
    let body = try open(pair[1], key: derive(device, owner, scope), scope: scope)
    guard let key = Data(base64Encoded: try JSONDecoder().decode(String.self, from: body)),
      key.count == 32
    else { throw DrawingError.invalid }
    return SymmetricKey(data: key)
  }
}
enum Secrets {
  static func attrs(_ account: String) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "app.flowcy.draw.private", kSecAttrAccount as String: account,
    ]
  }
  static func get(_ account: String) -> Data? {
    var q = attrs(account)
    q[kSecReturnData as String] = true
    var item: CFTypeRef?
    guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess else { return nil }
    return item as? Data
  }
  static func add(_ account: String, _ bytes: Data) throws {
    var q = attrs(account)
    let changes =
      [
        kSecValueData as String: bytes,
        kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
      ] as [String: Any]
    q.merge(changes) { _, b in b }
    // A temporarily inaccessible item must never be overwritten with a new device key.
    guard SecItemAdd(q as CFDictionary, nil) == errSecSuccess else {
      throw DrawingError.permission
    }
  }
}
@MainActor public final class Account {
  public static let shared: Account = {
    #if DEBUG
      let arguments = ProcessInfo.processInfo.arguments
      if arguments.contains("-UITestLibrary") || arguments.contains("-Review") {
        return Account(storage: InMemoryTokenStorage())
      }
    #endif
    return Account()
  }()
  public static let web: URL = {
    #if DEBUG
      URL(string: "http://localhost:3000")!
    #else
      URL(string: "https://draw.flowcy.app")!
    #endif
  }()

  // Credentials and token refresh always go directly to RxAuth, including in Debug.
  static let configuration = RxAuthConfiguration(
    issuer: "https://auth.rxlab.app",
    clientID: "client_1253bc874fa448c29090dfee3c5b6a9e",
    redirectURI: "flowcydraw://signed-in",
    scopes: ["openid", "read:profile", "read:email"],
    passkeyChallengePath: "/api/oauth/passkey/authenticate/options",
    passkeyVerificationPath: "/api/oauth/passkey/authenticate/verify",
    passkeyRegistrationChallengePath: "/api/oauth/passkey/register/options",
    passkeyRegistrationVerificationPath: "/api/oauth/passkey/register/verify",
    passkeyUpgradeChallengePath: "/api/oauth/passkey/upgrade/options",
    passkeyUpgradeVerificationPath: "/api/oauth/passkey/upgrade/verify",
    passkeyAccountCreationOptionsPath: "/api/oauth/passkey/account-creation/options",
    passkeyAccountCreationVerifyPath: "/api/oauth/passkey/account-creation/verify",
    passkeyRelyingPartyIdentifier: "rxlab.app",
    // Use the provider redirect for Apple until the targets have the Apple sign-in entitlement.
    appleNoncePath: nil, appleNativeSignInPath: nil,
    keychainServiceName: "app.flowcy.draw.rxauth")

  let manager: OAuthManager
  private let storage: any TokenStorageProtocol
  private var restoring: Task<Void, Never>?

  init(storage: (any TokenStorageProtocol)? = nil) {
    let store = storage ?? KeychainTokenStorage(serviceName: Self.configuration.keychainServiceName)
    self.storage = store
    manager = OAuthManager(configuration: Self.configuration, tokenStorage: store)
  }

  public var isSignedIn: Bool { manager.authState == .authenticated }
  public var userID: String? { isSignedIn ? manager.currentUser?.id : nil }
  public var isRestoring: Bool { manager.authState == .unknown }
  var roomIdentity: RoomIdentity? {
    guard isSignedIn, let user = manager.currentUser?.id,
      let bytes = Secrets.get("device/" + user),
      let key = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: bytes)
    else { return nil }
    return RoomIdentity(user: user, key: key)
  }
  public var roomDevice: String? { roomIdentity?.device }
  public var displayName: String {
    let user = manager.currentUser
    return [user?.name, user?.email].compactMap { $0 }.first { !$0.isEmpty }
      ?? String(localized: "Flowcy Account")
  }

  public func restore() async {
    if let restoring { return await restoring.value }
    guard isRestoring else { return }
    let task = Task { await manager.checkExistingAuth() }
    restoring = task
    await task.value
    restoring = nil
  }

  func logout() async {
    await manager.logout()
    // Remove a legacy web-exchange session without touching the room device keys.
    SecItemDelete(Secrets.attrs("session") as CFDictionary)
  }

  static func apiURL(for route: String) -> URL {
    if route == "agent/usage" {
      return URL(string: "https://www.flowcy.dev/api/v1/agent/usage")!
    }
    return web.appending(path: "api/" + route)
  }

  func request(_ route: String, forceRefresh: Bool = false) async throws -> URLRequest {
    await restore()
    guard isSignedIn else { throw URLError(.userAuthenticationRequired) }
    do {
      try await manager.refreshTokenIfNeeded(force: forceRefresh)
    } catch OAuthError.noRefreshToken {
      await logout()
      throw URLError(.userAuthenticationRequired)
    } catch OAuthError.networkError {
      throw URLError(.badServerResponse)
    } catch {
      if !isSignedIn { throw URLError(.userAuthenticationRequired) }
      throw error
    }
    guard isSignedIn, let value = storage.getAccessToken() else {
      throw URLError(.userAuthenticationRequired)
    }
    var req = URLRequest(url: Self.apiURL(for: route))
    req.httpShouldHandleCookies = false
    req.setValue("Bearer " + value, forHTTPHeaderField: "Authorization")
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    return req
  }

  public func call<T: Decodable>(_ route: String, _ body: [String: Value]? = nil) async throws -> T {
    var req = try await request(route)
    if let body {
      req.httpMethod = "POST"
      req.httpBody = try JSONEncoder().encode(body)
    }
    let user = manager.currentUser?.id
    var (data, response) = try await URLSession.shared.data(for: req)
    if (response as? HTTPURLResponse)?.statusCode == 401 {
      // Only retry the same account's request, and only once.
      try Task.checkCancellation()
      guard manager.currentUser?.id == user else { throw URLError(.userAuthenticationRequired) }
      var retry = try await request(route, forceRefresh: true)
      guard manager.currentUser?.id == user else { throw URLError(.userAuthenticationRequired) }
      retry.httpMethod = req.httpMethod
      retry.httpBody = req.httpBody
      (data, response) = try await URLSession.shared.data(for: retry)
    }
    guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
    if http.statusCode == 401 { throw URLError(.userAuthenticationRequired) }
    if http.statusCode == 403 { throw DrawingError.permission }
    guard http.statusCode == 200 else { throw URLError(.badServerResponse) }
    return try JSONDecoder().decode(T.self, from: data)
  }
}

public enum Merge {
  public static func elements(_ local: [Element], _ remote: [Element], active: Set<String> = [])
    -> [Element]
  {
    var result = local
    var positions = [String: Int]()
    for (i, e) in local.enumerated() { positions[e.id] = i }
    for e in remote where !active.contains(e.id) {
      if let i = positions[e.id] {
        let old = result[i]
        if e.n("version") > old.n("version")
          || (e.n("version") == old.n("version") && e.n("versionNonce") < old.n("versionNonce"))
        {
          result[i] = e
        }
      } else {
        positions[e.id] = result.count
        result.append(e)
      }
    }
    if result.allSatisfy({ !$0.s("index").isEmpty }) {
      result.sort { ($0.s("index"), $0.id) < ($1.s("index"), $1.id) }
    }
    return result
  }
}
