import AuthenticationServices
import CryptoKit
import DrawingCore
import Foundation
import Security
import SwiftUI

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
  static func set(_ account: String, _ bytes: Data) throws {
    var q = attrs(account)
    let changes =
      [
        kSecValueData as String: bytes,
        kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
      ] as [String: Any]
    let result = SecItemUpdate(q as CFDictionary, changes as CFDictionary)
    if result == errSecSuccess { return }
    q.merge(changes) { _, b in b }
    guard result == errSecItemNotFound, SecItemAdd(q as CFDictionary, nil) == errSecSuccess else {
      throw DrawingError.permission
    }
  }
}
extension Data {
  var baseURL64: String {
    base64EncodedString().replacingOccurrences(of: "/", with: "_").replacingOccurrences(
      of: "+", with: "-"
    ).replacingOccurrences(of: "=", with: "")
  }
}
@MainActor public final class Account: NSObject {
  public static let shared = Account()
  public static let base: URL = {
    #if DEBUG
      URL(string: "http://localhost:8080")!
    #else
      URL(string: "https://draw.flowcy.app")!
    #endif
  }()
  public static let web: URL = {
    #if DEBUG
      URL(string: "http://localhost:3000")!
    #else
      URL(string: "https://draw.flowcy.app")!
    #endif
  }()
  var session: ASWebAuthenticationSession?
  private final class Presentation: NSObject, ASWebAuthenticationPresentationContextProviding {
    let window: ASPresentationAnchor
    init(_ window: ASPresentationAnchor) { self.window = window }
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
      window
    }
  }
  public func signIn() async throws {
    guard session == nil else { throw DrawingError.permission }
    #if os(macOS)
      guard let window = NSApp.keyWindow ?? NSApp.windows.first else {
        throw DrawingError.permission
      }
    #else
      guard
        let window = UIApplication.shared.connectedScenes
          .filter({ $0.activationState == .foregroundActive })
          .compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first
      else { throw DrawingError.permission }
    #endif
    let presentation = Presentation(window)
    defer {
      session = nil
      withExtendedLifetime(presentation) {}
    }
    let verifier = UUID().uuidString + UUID().uuidString
    let hash = Data(SHA256.hash(data: Data(verifier.utf8))).baseURL64
    let login = Self.base.appending(path: "api/login").appending(queryItems: [
      .init(name: "native", value: hash)
    ])
    let callback: URL = try await withCheckedThrowingContinuation { continuation in
      let popup = ASWebAuthenticationSession(url: login, callbackURLScheme: "flowcydraw") {
        url, error in
        if let url {
          continuation.resume(returning: url)
        } else {
          continuation.resume(throwing: error ?? DrawingError.permission)
        }
      }
      popup.presentationContextProvider = presentation
      session = popup
      if !popup.start() { continuation.resume(throwing: DrawingError.permission) }
    }
    guard callback.host == "signed-in",
      let code = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems?.first(
        where: { $0.name == "code" })?.value
    else { throw DrawingError.permission }
    var req = URLRequest(url: Self.base.appending(path: "api/exchange"))
    req.httpMethod = "POST"
    req.httpBody = try JSONEncoder().encode(["code": code, "verifier": verifier])
    let (bytes, _) = try await URLSession.shared.data(for: req)
    guard let value = try JSONDecoder().decode([String: String].self, from: bytes)["token"] else {
      throw DrawingError.permission
    }
    try Secrets.set("session", Data(value.utf8))
  }
  public func request(_ route: String) -> URLRequest {
    var req = URLRequest(url: Self.base.appending(path: "api/" + route))
    if let value = Secrets.get("session") {
      req.setValue(
        "Bearer " + String(decoding: value, as: UTF8.self), forHTTPHeaderField: "Authorization")
    }
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    return req
  }
  public func logout() { SecItemDelete(Secrets.attrs("session") as CFDictionary) }
  public func call<T: Decodable>(_ route: String, _ body: [String: Value]? = nil) async throws -> T {
    var req = request(route)
    if let body {
      req.httpMethod = "POST"
      req.httpBody = try JSONEncoder().encode(body)
    }
    let (data, response) = try await URLSession.shared.data(for: req)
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
