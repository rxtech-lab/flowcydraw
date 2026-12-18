import DrawingCore
import Foundation
import Testing

@testable import DrawingProjects

@Test func roomLinkSurvivesRenameAndRestart() async throws {
  let root = try directory()
  let library = try Library(root: root)
  let original = try await library.create("Sketch")
  let data = try Data(contentsOf: original.url)
  let linked = try await library.linkRoom(
    original.id, room: "room", device: "device", expected: original.revision)
  #expect(linked.url == original.url)
  #expect(try Data(contentsOf: linked.url) == data)
  #expect(try await library.catalog().projects.count == 1)
  await #expect(throws: DrawingError.changed) {
    try await library.linkRoom(original.id, room: "other", device: "device")
  }
  await #expect(throws: DrawingError.changed) {
    try await library.linkRoom(original.id, room: "room", device: "other")
  }
  try await library.rename(linked.id, to: "Renamed")
  let restarted = try Library(root: root)
  try await restarted.refresh()
  let (reopened, _) = try await restarted.open(linked.id)
  #expect(reopened.name == "Renamed")
  #expect(reopened.roomID == "room" && reopened.roomDevice == "device")
  let copy = try await restarted.create("Renamed", data: Data(contentsOf: reopened.url))
  #expect(copy.roomID == nil && copy.roomDevice == nil)
}

@Test func roomRemoteUpdatesPersistWithoutLocalActivity() async throws {
  let root = try directory()
  let library = try Library(root: root)
  let original = try await library.create("Offline")
  var scene = Scene()
  scene.appendFlow(["Local"], at: .zero)
  let local = try await library.save(original.id, scene: scene, expected: original.revision)
  await #expect(throws: DrawingError.changed) {
    try await library.linkRoom(local.id, room: "room", device: "device", expected: original.revision)
  }
  let linked = try await library.linkRoom(local.id, room: "room", device: "device")
  let before = try await library.catalog().events.map(\.id)
  scene.appendFlow(["Peer"], at: .zero)
  let updated = try await library.save(
    linked.id, scene: scene, expected: linked.revision, remote: true)
  #expect(updated.revision != linked.revision)
  #expect(updated.edited == linked.edited)
  #expect(updated.search.contains("Peer"))
  #expect(try await library.catalog().events.map(\.id) == before)
  let restarted = try Library(root: root)
  let (project, offline) = try await restarted.open(linked.id)
  #expect(project.roomID == "room" && project.roomDevice == "device")
  #expect(offline == scene)
}

@Test func roomReplacementLosesBindingEvenWithOverlappingElements() async throws {
  let library = try Library(root: directory())
  var scene = Scene()
  scene.appendFlow(["Template"], at: .zero)
  let original = try await library.create("Shared", data: scene.data())
  let linked = try await library.linkRoom(original.id, room: "room", device: "device")
  scene.appendFlow(["Private"], at: .zero)
  try scene.data().write(to: linked.url, options: .atomic)
  await #expect(throws: DrawingError.changed) { try await library.open(linked.id) }
  try await library.locate(linked.id, linked.url)
  let (replacement, loaded) = try await library.open(linked.id)
  #expect(replacement.roomID == nil && replacement.roomDevice == nil)
  #expect(loaded == scene)
  await #expect(throws: DrawingError.changed) {
    try await library.save(linked.id, scene: Scene(), expected: replacement.revision, remote: true)
  }
}
