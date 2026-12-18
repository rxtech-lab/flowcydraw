@preconcurrency import CloudKit
import DrawingCore
import Foundation

struct CloudIdentity: Codable, Sendable {
  var project: String, name: String, modified: Date, trashed: Date?
  var written = Date()
}
struct Change: Codable, Identifiable, Sendable {
  var id: String, account: String, label: CollectionLabel? = nil, link: Membership? = nil,
    identity: CloudIdentity? = nil
}
extension Library {
  func enqueue(_ change: Change) throws { try db.put("outbox", change) }
  func bindCloud(_ owner: String?, folder: URL?) {
    account = owner
    cloudDirectory = folder
  }
  public var cloudReady: Bool {
    guard account != nil, cloudDirectory != nil else { return false }
    guard let accountToken else { return true }
    return accountToken.isEqual(FileManager.default.ubiquityIdentityToken)
  }

  #if DEBUG
    package func prepareReviewCloud() {
      bindCloud("Review", folder: root.appending(path: "ReviewDrive"))
    }
  #endif
  func merge(_ change: Change) throws {
    guard change.account == account else { return }
    try db.transaction {
      try db.put("changes", change)
      if let item = change.identity, let folder = cloudDirectory,
        UUID(uuidString: item.project) != nil
      {
        let file = folder.appending(path: item.project).appending(path: try safeName(item.name))
        var project =
          try db.rows("projects", Project.self, id: item.project).first
          ?? Project(
            id: item.project, url: file, source: .cloud, status: "Waiting for iCloud",
            modified: item.modified, cloudAccount: change.account)
        guard project.cloudAccount == change.account else { return }
        if (project.cloudWritten ?? .distantPast) < item.written {
          project.cloudWritten = item.written
          project.trashed = item.trashed
          if !FileManager.default.fileExists(atPath: project.url.path) { project.url = file }
          try db.put("projects", project)
        }
      }
      if let l = change.label {
        if let old = try db.rows("labels", CollectionLabel.self, id: l.id).first,
          (old.date, old.operation) >= (l.date, l.operation)
        {
          return
        }
        try db.put("labels", l)
      }
      if let m = change.link { try db.put("memberships", m) }
    }
  }
  public func sync() async throws {
    try await connectCloud()
    try await syncChanges()
  }

  package func connectCloud() async throws {
    guard let token = FileManager.default.ubiquityIdentityToken,
      let drive = FileManager.default.url(forUbiquityContainerIdentifier: nil)?.appending(
        path: "Documents/FlowcyDraw")
    else {
      bindCloud(nil, folder: nil)
      return
    }
    if let prior = accountToken, !prior.isEqual(token) { bindCloud(nil, folder: nil) }
    accountToken = token
    let owner = try await CKContainer.default().userRecordID().recordName
    guard token.isEqual(FileManager.default.ubiquityIdentityToken) else { return }
    bindCloud(owner, folder: drive)
  }

  package func syncChanges() async throws {
    guard cloudReady, let owner = account, let drive = cloudDirectory else { return }
    let database = CKContainer.default().privateCloudDatabase
    if let dirs = try? FileManager.default.contentsOfDirectory(
      at: drive, includingPropertiesForKeys: nil)
    {
      for dir in dirs where UUID(uuidString: dir.lastPathComponent) != nil {
        let urls =
          ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil))
          ?? []).filter { $0.pathExtension == "excalidraw" }
        guard urls.count == 1, let url = urls.first else { continue }
        let id = dir.lastPathComponent
        var p =
          try db.rows("projects", Project.self, id: id).first
          ?? Project(id: id, url: url, source: .cloud, cloudAccount: owner)
        guard p.cloudAccount == owner else { continue }
        p.url = url
        if let verified = try? inspect(p) { try db.put("projects", verified) }
      }
    }
    for change in try db.rows("outbox", Change.self) where change.account == owner {
      guard account == owner, cloudReady else { return }
      let rec = CKRecord(recordType: "DrawingChange", recordID: .init(recordName: change.id))
      rec["payload"] = try JSONEncoder().encode(change) as NSData
      do { _ = try await database.save(rec) } catch let err as CKError
        where err.code == .serverRecordChanged
      {
        guard let saved = err.serverRecord?["payload"] as? Data,
          try JSONDecoder().decode(Change.self, from: saved).id == change.id
        else { throw err }
      }
      try db.remove("outbox", change.id)
    }
    var page = try await database.records(
      matching: .init(recordType: "DrawingChange", predicate: NSPredicate(value: true)))
    while account == owner {
      for (_, row) in page.matchResults {
        if let bytes = try row.get()["payload"] as? Data {
          try merge(JSONDecoder().decode(Change.self, from: bytes))
        }
      }
      guard let next = page.queryCursor else { break }
      page = try await database.records(continuingMatchFrom: next)
    }
  }
}

extension Library {
  public func pendingCount() throws -> Int {
    try db.rows("outbox", Change.self).filter { $0.account == account }.count
  }
}
