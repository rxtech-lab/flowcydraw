import DrawingCore

struct Edit {
  let prior: Scene
  let result: Scene

  // Room undo produces a new change on top of the received state. A peer may
  // have touched the same element, so revert only the items we still own.
  func reversed(in current: Scene, shared: Bool) -> Scene {
    guard shared else { return prior }
    var output = current
    let originals = Dictionary(uniqueKeysWithValues: prior.elements.map { ($0.id, $0) })
    let written = Dictionary(uniqueKeysWithValues: result.elements.map { ($0.id, $0) })
    for i in current.elements.indices {
      let item = current.elements[i]
      guard let expected = written[item.id], expected != originals[item.id],
        sameContent(item, expected)
      else { continue }
      var replacement = originals[item.id] ?? item
      if originals[item.id] == nil { replacement.raw["isDeleted"] = .flag(true) }
      replacement.raw["version"] = item.raw["version"]
      replacement.touch()
      output.elements[i] = replacement
    }
    return output
  }

  private func sameContent(_ a: Element, _ b: Element) -> Bool {
    let ignored: Set<String> = ["version", "versionNonce", "updated"]
    return a.raw.filter { !ignored.contains($0.key) } == b.raw.filter { !ignored.contains($0.key) }
  }
}
