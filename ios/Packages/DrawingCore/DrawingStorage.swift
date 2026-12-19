import Foundation
#if os(macOS)
  import Security
#endif

public enum DrawingStorage {
  public static let applicationSupport: URL = {
    #if os(macOS)
      if Bundle.main.bundleIdentifier == "app.flowcy.draw" {
        let sandboxed = SecTaskCreateFromSelf(nil).flatMap {
          SecTaskCopyValueForEntitlement($0, "com.apple.security.app-sandbox" as CFString, nil)
        } as? Bool
        return mainAppSupport(library: .libraryDirectory, sandboxed: sandboxed == true)
      }
    #endif
    return .applicationSupportDirectory
  }()

  #if os(macOS)
    static func mainAppSupport(library: URL, sandboxed: Bool) -> URL {
      // In the sandbox, Foundation already resolves Library inside the container.
      if sandboxed { return library.appending(path: "Application Support") }

      // Keep the direct download's library and room uploads in place, even if
      // the Store app subsequently creates its own container. The old Agents
      // edition owns ~/Library/Application Support/FlowcyDraw.
      let direct = library.appending(path: "Application Support/app.flowcy.draw")
      let previous = library.appending(
        path: "Containers/app.flowcy.draw/Data/Library/Application Support")
      for root in [direct, previous] {
        if FileManager.default.fileExists(atPath: root.appending(path: "FlowcyDraw").path) {
          return root
        }
      }
      return direct
    }
  #endif
}
