import Foundation

public enum RoomInvitation {
  @MainActor static func link(for token: String) throws -> URL {
    let url = Account.web.appending(path: "r/" + token)
    guard !token.hasPrefix("room-"), identifier(in: url.absoluteString) == token else {
      throw URLError(.badServerResponse)
    }
    return url
  }

  /// Accept links from the current editor, plus universal links issued by the website.
  @MainActor public static func identifier(in text: String) -> String? {
    guard let url = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
      url.user == nil, url.password == nil,
      let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased()
    else { return nil }
    let website = scheme == "https" && host == "draw.flowcy.app" && (url.port ?? 443) == 443
    let editor =
      scheme == Account.web.scheme && host == Account.web.host && url.port == Account.web.port
    guard website || editor else { return nil }
    let path = url.percentEncodedPath
    guard path.hasPrefix("/r/") else { return nil }
    let id = String(path.dropFirst(3))
    // Invitations are base64url tokens. The shared library also links to room-<id>.
    guard id != "room-", id.wholeMatch(of: /[A-Za-z0-9_-]{1,128}/) != nil else { return nil }
    return id
  }
}
