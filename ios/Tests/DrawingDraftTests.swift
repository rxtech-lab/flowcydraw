import DrawingCore
import Testing

@testable import DrawingAgent

@Test func foundationConversationWithoutTools() async throws {
  let draft = Draft()
  let reply = try await draft.reply("  How many steps do you want?\n")
  #expect(reply.text == "How many steps do you want?")
  #expect(reply.action == nil)
  await #expect(throws: DrawingError.invalid) { try await draft.reply(" \n") }
}

@Test func foundationDiagramAndRenameReplies() async throws {
  let diagram = Draft()
  try await diagram.stage(["Start", "Finish "])
  let created = try await diagram.reply("Here's a two-step flow.")
  #expect(created.action == .diagram(["Start", "Finish"]))
  #expect(created.text == "Here's a two-step flow.")

  let rename = Draft()
  try await rename.rename([" Begin ", "End"])
  let renamed = try await rename.reply("")
  #expect(renamed.action == .rename(["Begin", "End"]))
}

@Test func foundationRejectsInvalidLabels() async {
  for labels in [
    [], ["  "], [String(repeating: "x", count: 41)], Array(repeating: "x", count: 13),
  ] {
    let draft = Draft()
    await #expect(throws: DrawingError.invalid) { try await draft.rename(labels) }
    await #expect(throws: DrawingError.invalid) { try await draft.reply("Renamed.") }
  }
}

@Test func foundationRejectsPartialOrConflictingTools() async throws {
  let partial = Draft()
  try await partial.create(DrawingStyle())
  await #expect(throws: DrawingError.invalid) { try await partial.reply("Saved.") }

  let mixed = Draft()
  try await mixed.stage(["A", "B"])
  await #expect(throws: DrawingError.invalid) { try await mixed.rename(["X", "Y"]) }
  await #expect(throws: DrawingError.invalid) { try await mixed.reply("Done.") }

  let repeated = Draft()
  try await repeated.create(DrawingStyle())
  try await repeated.save("Ocean")
  await #expect(throws: DrawingStyle.Failure.invalid) { try await repeated.save("Sky") }
  await #expect(throws: DrawingError.invalid) { try await repeated.reply("Saved.") }
}
