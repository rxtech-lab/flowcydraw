import Foundation
import Testing

@testable import DrawingCollaboration

@Test func sharedGalleryKeepsSameTitleRoomsAndShowsRecentUpdatesFirst() {
  let rooms = [
    RoomCard(id: "a", title: "Untitled scene", role: "owner", updated: nil),
    RoomCard(id: "b", title: "Untitled scene", role: "editor", updated: Date(timeIntervalSince1970: 10)),
    RoomCard(id: "c", title: "Roadmap", role: "viewer", updated: Date(timeIntervalSince1970: 20)),
  ]
  #expect(RoomCard.visible(rooms, query: "").map(\.id) == ["c", "b", "a"])
  #expect(RoomCard.visible(rooms, query: "SCENE").map(\.id) == ["b", "a"])
  #expect(RoomCard.visible(rooms, query: "Sketch").isEmpty)
}

@Test func sharedGalleryRestrictsLocalPreviews() {
  for role in ["owner", "editor", "viewer", "offline", "pending", "unknown"] {
    let room = RoomCard(id: "a", title: "Drawing", role: role, updated: nil)
    #expect(room.allowsPreview == (role != "pending" && role != "unknown"))
  }
}
