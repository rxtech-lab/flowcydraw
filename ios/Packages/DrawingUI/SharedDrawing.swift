import DrawingCollaboration
import DrawingCore
import DrawingEditor
import DrawingProjects
import SwiftUI

extension Model {
  func join(_ invitation: String) {
    title = invitation
    if Account.shared.isSignedIn {
      enterRoom(invitation)
    } else {
      panel = "Live Room"
    }
  }

  func enterRoom(_ invitation: String) {
    panel = ""
    run("Opening") { lib in
      self.editor?.finishText()
      try await self.save()
      if invitation.hasPrefix("room-"),
        let p = self.linked(String(invitation.dropFirst(5)), device: Account.shared.roomDevice)
      {
        try await self.open(p.id, lib)
        return
      }
      self.chat.stop()
      self.agent = false
      self.project = nil
      self.editor = nil
      self.live = RoomSession(invitation: invitation)
    }
  }

  private func linked(_ room: String, device: String?) -> Project? {
    catalog.projects.first {
      $0.roomID == room && $0.trashed == nil && device != nil && $0.roomDevice == device
    }
  }

  func openJoined(_ session: RoomSession, _ lib: Library) async throws {
    guard live === session, let ed = session.editor else { return }
    do {
      if let p = linked(session.room, device: session.device) {
        try await open(p.id, lib)
        return
      }
      // Room titles originate on other devices and may be invalid on this file system.
      let title = session.name.trimmingCharacters(in: .whitespacesAndNewlines)
      let safe = !title.isEmpty && !title.hasPrefix(".") && title.utf8.count < 220
        && !title.contains("/") && !title.contains(":") && !title.contains("\0")
      let initial = ed.scene
      let copy = try await lib.create(safe ? title : String(localized: "Drawing"), data: initial.data())
      let p = try await lib.linkRoom(copy.id, room: session.room, device: session.device, expected: copy.revision)
      guard live === session else { return }
      display(p, ed, session)
      if initial != ed.scene { remoteSaved = -1 }
    } catch {
      if live === session { live = nil }
      throw error
    }
  }

  func startSharing() {
    guard let ed = editor, !ed.readOnly, live == nil else { return }
    panel = ""
    ed.finishText()
    run("Connecting…") { lib in
      try await self.save()
      guard let p = self.project, ed === self.editor, self.live == nil else { return }
      let session = RoomSession(editor: ed)
      try await session.startSharing(title: p.name)
      let linked = try await lib.linkRoom(
        p.id, room: session.room, device: session.device, expected: p.revision)
      guard ed === self.editor else { return }
      self.project = linked
      self.live = session
      await session.createInvitation()
    }
  }

  func syncClosedRooms() async {
    guard Account.shared.isSignedIn else { return }
    while !Task.isCancelled {
      if let device = Account.shared.roomDevice {
        for p in catalog.projects where p.roomDevice == device && p.trashed == nil {
          guard !Task.isCancelled else { return }
          guard let room = p.roomID, room != live?.room else { continue }
          // The encrypted outbox stays on disk if the server is still unreachable.
          try? await RoomSession(room: room, device: device).syncPending()
        }
      }
      try? await Task.sleep(for: .seconds(10))
    }
  }
}

extension Workspace {
  func sharedBoard(_ editor: Editor) -> some View {
    Board(editor, insertImage: { m.picker = "Insert Image" })
      .overlay {
        if let live = m.live { RoomOverlay(live) }
      }
      .onChange(of: editor.revision) { _, _ in m.live?.stageChanges() }
      .onChange(of: editor.cursor) { _, point in
        if let point { m.live?.pointer(point) }
      }
      .onDisappear { m.live?.stageChanges() }
  }
}
