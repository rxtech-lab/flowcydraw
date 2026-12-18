import Darwin
import DrawingCore
import DrawingDocuments
import Foundation
import SQLite3

public enum Source: String, Codable, Sendable {
  case local = "On this device"
  case external = "External"
  case cloud = "iCloud Drive"
}
public struct Project: Identifiable, Codable, Sendable, Hashable {
  public var id = UUID().uuidString
  public var url: URL
  public var source: Source
  public var name: String { url.deletingPathExtension().lastPathComponent }
  public var revision = "", search = "", status = "", sample: [String] = []
  public var modified = Date(), opened: Date?, edited: Date?, trashed: Date?
  public var cloudWritten: Date?
  public var bookmark: Data?, folder: Data?, cloudAccount: String?
  // Local index only. Copies, exported drawings and CloudKit identities stay independent.
  public var roomID: String?, roomDevice: String?
}
public struct CollectionLabel: Identifiable, Codable, Sendable, Hashable {
  public var id = UUID().uuidString, name: String
  public var deleted = false, date = Date(), cloudAccount: String?
  public var operation = UUID().uuidString
  public init(name: String) { self.name = name }
}
public struct Membership: Identifiable, Codable, Sendable {
  public var id = UUID().uuidString, project: String, label: String
  public var removes: Set<String> = []
  public init(project: String, label: String, removes: Set<String> = []) {
    self.project = project
    self.label = label
    self.removes = removes
  }
  public static func active(_ events: [Self]) -> [Self] {
    let removed = Set(events.flatMap(\.removes))
    return events.filter { $0.removes.isEmpty && !removed.contains($0.id) }
  }
}
public struct Activity: Identifiable, Codable, Sendable {
  public var id = UUID().uuidString
  public var project: String, action: String
  public var date = Date()
}
public struct Catalog: Sendable {
  public var projects: [Project] = [], labels: [CollectionLabel] = [], links: [Membership] = [],
    events: [Activity] = []
  public init() {}
  public func collections(for project: String) -> [CollectionLabel] {
    let ids = Set(links.lazy.filter { $0.project == project }.map(\.label))
    return labels.filter { ids.contains($0.id) }
  }
  public func contains(_ project: String, in label: String) -> Bool {
    links.contains { $0.project == project && $0.label == label }
  }
}

// All database calls are confined to one actor. Values are encoded with Codable to keep
// bookmarks and file references device-local and separate from the CloudKit change log.
final class Index {
  private var db: OpaquePointer?
  init(at file: URL) throws {
    guard sqlite3_open(file.path, &db) == SQLITE_OK else { throw DrawingError.permission }
    for table in ["projects", "labels", "memberships", "visits", "activity", "outbox", "changes", "chats"] {
      try exec("CREATE TABLE IF NOT EXISTS \(table)(id TEXT PRIMARY KEY,payload BLOB NOT NULL)")
    }
  }
  deinit { sqlite3_close(db) }
  func exec(_ sql: String) throws {
    if sqlite3_exec(db, sql, nil, nil, nil) != SQLITE_OK { throw DrawingError.permission }
  }
  func transaction<T>(_ body: () throws -> T) throws -> T {
    try exec("BEGIN IMMEDIATE")
    do {
      let v = try body()
      try exec("COMMIT")
      return v
    } catch {
      try? exec("ROLLBACK")
      throw error
    }
  }
  func query(_ sql: String, _ id: String? = nil, _ bytes: Data? = nil) throws -> [Data] {
    var st: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else {
      throw DrawingError.permission
    }
    defer { sqlite3_finalize(st) }
    let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    if let id { sqlite3_bind_text(st, 1, id, -1, copy) }
    if let bytes {
      _ = bytes.withUnsafeBytes { sqlite3_bind_blob(st, 2, $0.baseAddress, Int32($0.count), copy) }
    }
    var results = [Data]()
    while true {
      switch sqlite3_step(st) {
      case SQLITE_ROW:
        if let ptr = sqlite3_column_blob(st, 0) {
          results.append(Data(bytes: ptr, count: Int(sqlite3_column_bytes(st, 0))))
        }
      case SQLITE_DONE: return results
      default: throw DrawingError.permission
      }
    }
  }
  func rows<T: Decodable>(_ table: String, _ type: T.Type, id: String? = nil) throws -> [T] {
    try query("SELECT payload FROM \(table)" + (id == nil ? "" : " WHERE id=?"), id).map {
      try JSONDecoder().decode(T.self, from: $0)
    }
  }
  func put<T: Encodable & Identifiable>(_ table: String, _ v: T) throws where T.ID == String {
    _ = try query("INSERT OR REPLACE INTO \(table) VALUES (?,?)", v.id, JSONEncoder().encode(v))
  }
  func remove(_ table: String, _ id: String) throws {
    _ = try query("DELETE FROM \(table) WHERE id=?", id)
  }
}
public actor Library {
  let db: Index, root: URL
  var held = Set<URL>(), fileIDs: [String: String] = [:]
  var account: String?
  var cloudDirectory: URL?
  var accountToken: (any NSCoding & NSCopying & NSObjectProtocol)?
  public init(root: URL) throws {
    self.root = root
    try FileManager.default.createDirectory(
      at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    db = try Index(at: root.appending(path: "projects.sqlite"))
  }
  deinit { for url in held { url.stopAccessingSecurityScopedResource() } }
  public func catalog() throws -> Catalog {
    var c = Catalog()
    c.projects = try db.rows("projects", Project.self).filter {
      $0.source != .cloud || ($0.cloudAccount == account && account != nil)
    }.sorted { $0.modified > $1.modified }
    c.labels = try db.rows("labels", CollectionLabel.self).filter {
      !$0.deleted && ($0.cloudAccount == nil || $0.cloudAccount == account)
    }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    let activeLabels = Set(c.labels.map(\.id))
    c.links = Membership.active(try db.rows("memberships", Membership.self)).filter {
      activeLabels.contains($0.label)
    }
    let ids = Set(c.projects.map(\.id))
    c.events = try db.rows("activity", Activity.self).filter { ids.contains($0.project) }.sorted {
      $0.date > $1.date
    }
    return c
  }
  func record(_ item: Project, _ verb: String) throws {
    var p = item
    if let owner = p.cloudAccount, verb != "Opened" {
      let identity = CloudIdentity(
        project: p.id, name: p.name, modified: p.modified, trashed: p.trashed)
      p.cloudWritten = identity.written
      try enqueue(Change(id: UUID().uuidString, account: owner, identity: identity))
    }
    try db.put("projects", p)
    let e = Activity(project: p.id, action: verb)
    try db.put("activity", e)
    if verb == "Opened" { try db.put("visits", e) }
  }
  private func hold(_ url: URL) {
    if !held.contains(url), url.startAccessingSecurityScopedResource() { held.insert(url) }
  }
  private func bookmark(_ url: URL) -> Data? {
    #if os(macOS)
      try? url.bookmarkData(options: .withSecurityScope)
    #else
      try? url.bookmarkData(options: .minimalBookmark)
    #endif
  }
  private func resolve(_ data: Data?) -> URL? {
    guard let data else { return nil }
    var stale = false
    #if os(macOS)
      let options: URL.BookmarkResolutionOptions = [.withSecurityScope, .withoutUI]
    #else
      let options: URL.BookmarkResolutionOptions = [.withoutUI]
    #endif
    guard
      let u = try? URL(
        resolvingBookmarkData: data, options: options, relativeTo: nil, bookmarkDataIsStale: &stale)
    else { return nil }
    hold(u)
    return u
  }
  func inspect(_ original: Project, accept: Bool = false) throws -> Project {
    var p = original
    let attrs = try p.url.resourceValues(forKeys: [
      .contentModificationDateKey, .ubiquitousItemDownloadingStatusKey,
      .ubiquitousItemHasUnresolvedConflictsKey, .fileResourceIdentifierKey,
    ])
    if attrs.ubiquitousItemDownloadingStatus == .notDownloaded {
      p.status = "Waiting for iCloud"
      return p
    }
    if attrs.ubiquitousItemHasUnresolvedConflicts == true {
      p.status = "Conflict"
      return p
    }
    let data = try Files.read(p.url)
    let hash = digest(data)
    let scene = try Scene(data: data)
    let ids = scene.elements.map(\.id)
    if !p.revision.isEmpty && p.revision != hash,
      p.roomID != nil || Set(p.sample).isDisjoint(with: ids)
    {
      // A replacement can share element IDs with the original. Never upload it to the old room.
      guard accept else {
        p.status = "Confirm replacement"
        return p
      }
      p.roomID = nil
      p.roomDevice = nil
    }
    if let resource = attrs.fileResourceIdentifier { fileIDs[String(describing: resource)] = p.id }
    p.sample = Array(ids.prefix(64))
    p.revision = hash
    p.modified = attrs.contentModificationDate ?? p.modified
    p.status = scene.protectedFile ? "Protected" : scene.incomplete ? "Partial preview" : ""
    p.search = String(scene.visible.map { $0.s("text") }.joined(separator: " ").prefix(32768))
    if p.source == .external { p.bookmark = bookmark(p.url) ?? p.bookmark }
    return p
  }
  private func lookup(_ id: String) throws -> Project {
    guard let p = try db.rows("projects", Project.self, id: id).first,
      p.source != .cloud || (account != nil && p.cloudAccount == account)
    else { throw DrawingError.permission }
    return p
  }
  @discardableResult public func discover(_ rootURL: URL, label: String? = nil) throws -> [Project]
  {
    hold(rootURL)
    let folder = (try rootURL.resourceValues(forKeys: [.isDirectoryKey])).isDirectory == true
    let permission = folder ? bookmark(rootURL) : nil
    let files =
      folder
      ? (FileManager.default.enumerator(
        at: rootURL, includingPropertiesForKeys: [.isRegularFileKey],
        options: [.skipsHiddenFiles, .skipsPackageDescendants])?.compactMap { $0 as? URL } ?? [])
      : [rootURL]
    let known = try catalog().projects
    let byPath = Dictionary(
      known.map { ($0.url.standardizedFileURL.path, $0) }, uniquingKeysWith: { a, _ in a })
    var moved = [String: Project]()
    for p in known
    where p.source == .external && !FileManager.default.fileExists(atPath: p.url.path) {
      if let u = resolve(p.bookmark) { moved[u.standardizedFileURL.path] = p }
    }
    return try db.transaction {
      var found = [Project]()
      for url in files where url.pathExtension.lowercased() == "excalidraw" {
        try Task.checkCancellation()
        let info = try? url.resourceValues(forKeys: [
          .fileResourceIdentifierKey, .isSymbolicLinkKey,
        ])
        if info?.isSymbolicLink == true { continue }
        var existing = byPath[url.standardizedFileURL.path]
        if existing == nil, let key = info?.fileResourceIdentifier,
          let id = fileIDs[String(describing: key)], let old = known.first(where: { $0.id == id }),
          !FileManager.default.fileExists(atPath: old.url.path)
        {
          existing = old
        }
        if existing == nil { existing = moved[url.standardizedFileURL.path] }
        var p = existing ?? Project(url: url, source: .external)
        p.url = url
        p.folder = permission ?? p.folder
        do { p = try inspect(p) } catch { p.status = "Unavailable" }
        if existing == nil { try record(p, "Added") } else { try db.put("projects", p) }
        if let label { try assign(p.id, label, true) }
        found.append(p)
      }
      return found
    }
  }
  public func refresh() throws {
    for var p in try catalog().projects {
      if p.source == .external {
        _ = resolve(p.folder)
        if let moved = resolve(p.bookmark) { p.url = moved }
      }
      if p.source == .local, let trashed = p.trashed, Date().timeIntervalSince(trashed) > 30 * 86400
      {
        try purge(p.id)
        continue
      }
      do { p = try inspect(p) } catch {
        p.status = p.source == .cloud ? "Waiting for iCloud" : "Locate file"
      }
      try db.put("projects", p)
    }
  }
  public func locate(_ id: String, _ url: URL) throws {
    var p = try lookup(id)
    if p.source == .external {
      hold(url)
      p.url = url
      p.folder = nil
      p.bookmark = bookmark(url)
    } else if p.status != "Confirm replacement" || p.url != url {
      throw DrawingError.permission
    }
    try db.put("projects", inspect(p, accept: true))
  }
  public func linkRoom(
    _ id: String, room: String, device: String, expected: String? = nil
  ) throws -> Project {
    guard !room.isEmpty, !device.isEmpty else { throw DrawingError.invalid }
    return try db.transaction {
      var p = try lookup(id)
      guard p.trashed == nil, expected == nil || expected == p.revision,
        p.roomID == nil || (p.roomID == room && p.roomDevice == device),
        try digest(Files.read(p.url)) == p.revision
      else { throw DrawingError.changed }
      guard p.status != "Protected" else { throw DrawingError.protectedFile }
      p.roomID = room
      p.roomDevice = device
      try db.put("projects", p)
      return p
    }
  }
  public func open(_ id: String) throws -> (Project, Scene) {
    var p = try inspect(lookup(id))
    try db.put("projects", p)
    if p.status == "Waiting for iCloud" {
      try FileManager.default.startDownloadingUbiquitousItem(at: p.url)
      throw DrawingError.unavailable
    }
    if ["Conflict", "Confirm replacement"].contains(p.status) { throw DrawingError.changed }
    let bytes = try Files.read(p.url)
    guard digest(bytes) == p.revision else { throw DrawingError.changed }
    let scene = try Scene(data: bytes)
    p.opened = Date()
    try record(p, "Opened")
    return (p, scene)
  }
  public func create(_ name: String, data: Data? = nil, cloud: Bool = false) throws -> Project {
    let bytes = try data ?? Scene().data()
    _ = try Scene(data: bytes)
    var p = Project(url: root, source: cloud ? .cloud : .local)
    var folder = root.appending(path: "Drawings")
    if cloud {
      guard cloudReady, let account, let drive = cloudDirectory
      else { throw DrawingError.unavailable }
      p.cloudAccount = account
      folder = drive
    }
    let dir = folder.appending(path: p.id)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    p.url = dir.appending(path: try safeName(name))
    try bytes.write(to: p.url, options: .withoutOverwriting)
    p = try inspect(p, accept: true)
    try record(p, "Created")
    return p
  }
  func safeName(_ text: String) throws -> String {
    let n = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !n.isEmpty, !n.contains("/"), !n.contains(":"), !n.hasPrefix("."), n.utf8.count < 220
    else { throw CocoaError(.fileWriteInvalidFileName) }
    return n + ".excalidraw"
  }
  public func save(_ id: String, scene: Scene, expected: String, remote: Bool = false) throws -> Project {
    var p = try lookup(id)
    guard p.trashed == nil, p.revision == expected, !remote || p.roomID != nil else {
      throw DrawingError.changed
    }
    let data = try Files.save(scene, to: p.url, expected: expected)
    p.revision = digest(data)
    p = try inspect(p)
    guard p.status != "Confirm replacement" else { throw DrawingError.changed }
    if remote {
      try db.put("projects", p)
    } else {
      p.edited = Date()
      try record(p, "Edited")
    }
    return p
  }
  public func rename(_ id: String, to name: String) throws {
    var p = try lookup(id)
    let url = p.url.deletingLastPathComponent().appending(path: try safeName(name))
    guard url != p.url else { return }
    try FileManager.default.moveItem(at: p.url, to: url)
    p.url = url
    try record(inspect(p), "Renamed")
  }
  public func forget(_ id: String) throws {
    try db.transaction {
      try db.remove("projects", id)
      try db.remove("chats", id)
    }
  }
  /// The agent chat saved for a project on this device.
  public func chat(_ id: String) throws -> Data? {
    try db.query("SELECT payload FROM chats WHERE id=?", id).first
  }
  /// Replaces a project's saved agent chat, or removes it when `data` is nil.
  public func saveChat(_ id: String, _ data: Data?) throws {
    if let data {
      _ = try db.query("INSERT OR REPLACE INTO chats VALUES (?,?)", id, data)
    } else {
      try db.remove("chats", id)
    }
  }
  public func trash(_ id: String, restore: Bool = false) throws {
    var p = try lookup(id)
    guard p.source != .external else { throw DrawingError.permission }
    p.trashed = restore ? nil : Date()
    try record(p, restore ? "Restored" : "Moved to Trash")
  }
  public func purge(_ id: String) throws {
    let p = try lookup(id)
    guard p.source != .external, p.trashed != nil, try digest(Files.read(p.url)) == p.revision
    else { throw DrawingError.changed }
    try FileManager.default.removeItem(at: p.url)
    try forget(id)
  }
  public func label(_ item: CollectionLabel, cloud: Bool = false, roomDevice: String? = nil) throws {
    var v = item
    v.date = Date()
    try changingCollections { files in
      let old = try db.rows("labels", CollectionLabel.self, id: item.id).first
      if old != nil { v.operation = UUID().uuidString }
      guard old?.cloudAccount == item.cloudAccount, old?.deleted != true else {
        throw DrawingError.changed
      }
      if cloud || item.cloudAccount != nil {
        guard cloudReady, let account, let folder = cloudDirectory,
          item.cloudAccount == nil || item.cloudAccount == account
        else { throw DrawingError.unavailable }
        v.cloudAccount = account
        if let old, old.cloudAccount == nil {
          guard !v.deleted, old.operation == item.operation else { throw DrawingError.changed }
          try migrateMembers(
            of: v.id, owner: account, folder: folder, roomDevice: roomDevice,
            files: &files)
        }
        guard cloudReady else { throw DrawingError.unavailable }
        try enqueue(Change(id: v.operation, account: account, label: v))
      }
      try db.put("labels", v)
    }
  }

  /// Apply all picker changes together. A cloud copy of an external file can be
  /// shared between multiple destinations selected in the same operation.
  public func updateCollections(
    _ edits: [CollectionLabel: Bool], projects: Set<String>, new: CollectionLabel? = nil,
    syncNew: Bool = false, roomDevice: String? = nil
  ) throws {
    try changingCollections { files in
      var destinations = edits
      if var label = new {
        guard !label.deleted, label.cloudAccount == nil,
          try db.rows("labels", CollectionLabel.self, id: label.id).isEmpty
        else {
          throw DrawingError.changed
        }
        if syncNew {
          guard cloudReady, let account else { throw DrawingError.unavailable }
          label.cloudAccount = account
          try enqueue(Change(id: label.operation, account: account, label: label))
        }
        try db.put("labels", label)
        destinations[label] = true
      }
      for label in destinations.keys {
        guard let current = try db.rows("labels", CollectionLabel.self, id: label.id).first,
          !current.deleted, current.cloudAccount == label.cloudAccount
        else { throw DrawingError.changed }
      }
      for id in projects {
        try Task.checkCancellation()
        let project = try lookup(id)
        guard project.trashed == nil else { throw DrawingError.changed }
        var cloudID: String?
        for (label, add) in destinations {
          if add, let owner = label.cloudAccount {
            guard cloudReady, account == owner, let cloudDirectory else {
              throw DrawingError.unavailable
            }
            if cloudID == nil {
              cloudID = try cloudProject(
                project, owner: owner, folder: cloudDirectory, roomDevice: roomDevice, files: &files
              ).id
            }
            try assign(cloudID ?? id, label.id, true)
          } else {
            try assign(id, label.id, add)
          }
        }
      }
    }
  }

  private struct CloudFiles {
    var created = [URL]()
    var originals = [Project]()
  }

  private func changingCollections(_ change: (inout CloudFiles) throws -> Void) throws {
    var files = CloudFiles()
    do {
      try db.transaction { try change(&files) }
    } catch {
      for url in files.created.reversed() {
        try? FileManager.default.removeItem(at: url)
        // rmdir only succeeds if nothing else was added to the directory.
        _ = rmdir(url.deletingLastPathComponent().path)
      }
      throw error
    }
    // Never remove the only copy or an original that changed during the move.
    for p in files.originals where (try? digest(Files.read(p.url))) == p.revision {
      try? FileManager.default.removeItem(at: p.url)
      _ = rmdir(p.url.deletingLastPathComponent().path)
    }
  }

  private func migrateMembers(
    of label: String, owner: String, folder: URL, roomDevice: String?,
    files: inout CloudFiles
  ) throws {
    let links = Membership.active(try db.rows("memberships", Membership.self)).filter {
      $0.label == label
    }
    let groups = Dictionary(grouping: links, by: \.project)
    for (id, events) in groups {
      try Task.checkCancellation()
      // A forgotten drawing can still have local membership history.
      guard let project = try db.rows("projects", Project.self, id: id).first, project.trashed == nil else {
        for event in events { try db.remove("memberships", event.id) }
        continue
      }
      let p = try cloudProject(
        project, owner: owner, folder: folder, roomDevice: roomDevice, files: &files)
      // This collection has never synced. Publish exactly one active add per drawing.
      for event in events { try db.remove("memberships", event.id) }
      let link = Membership(project: p.id, label: label)
      try db.put("memberships", link)
      try enqueue(Change(id: link.id, account: owner, link: link))
    }
  }

  private func cloudProject(
    _ project: Project, owner: String, folder: URL, roomDevice: String?, files: inout CloudFiles
  ) throws -> Project {
    var p = project
    guard p.roomID == nil || (roomDevice != nil && roomDevice == p.roomDevice),
      p.source != .cloud || p.cloudAccount == owner
    else { throw DrawingError.permission }
    if p.source != .cloud {
      let bytes = try Files.read(p.url)
      guard digest(bytes) == p.revision, p.status != "Conflict", p.status != "Confirm replacement"
      else { throw DrawingError.changed }
      if p.source == .external {
        // Keep the external index entry and its bookmarks independent of this copy.
        p = Project(url: p.url, source: .cloud)
      } else {
        files.originals.append(p)
      }
      let dir = folder.appending(path: p.id)
      let target = dir.appending(path: try safeName(p.name))
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
      do {
        try bytes.write(to: target, options: .withoutOverwriting)
      } catch {
        _ = rmdir(dir.path)
        throw error
      }
      files.created.append(target)
      p.url = target
      p.source = .cloud
      p.cloudAccount = owner
      let verified = try inspect(p)
      guard verified.revision == digest(bytes) else { throw DrawingError.changed }
      try record(verified, "Moved to iCloud")
    }
    return p
  }

  public func assign(_ project: String, _ label: String, _ add: Bool) throws {
    let observed = Membership.active(try db.rows("memberships", Membership.self)).filter {
      $0.project == project && $0.label == label
    }
    guard observed.isEmpty == add else { return }
    let m = Membership(project: project, label: label, removes: Set(observed.map(\.id)))
    if let a = try db.rows("labels", CollectionLabel.self, id: label).first?.cloudAccount {
      guard cloudReady, try lookup(project).cloudAccount == a else { throw DrawingError.unavailable }
      try enqueue(Change(id: m.id, account: a, link: m))
    }
    try db.put("memberships", m)
  }
}
