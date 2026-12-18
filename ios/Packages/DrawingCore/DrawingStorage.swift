import Foundation

public enum DrawingStorage {
  public static let applicationSupport: URL = {
    #if os(macOS)
      if Bundle.main.bundleIdentifier == "app.flowcy.draw" {
        return mainAppSupport(library: .libraryDirectory)
      }
    #endif
    return .applicationSupportDirectory
  }()

  #if os(macOS)
    // Keep existing project URLs and pending room uploads in place. The standalone
    // Agents edition already owns ~/Library/Application Support/FlowcyDraw.
    static func mainAppSupport(library: URL) -> URL {
      let previous = library.appending(
        path: "Containers/app.flowcy.draw/Data/Library/Application Support")
      if FileManager.default.fileExists(atPath: previous.appending(path: "FlowcyDraw").path) {
        return previous
      }
      return library.appending(path: "Application Support/app.flowcy.draw")
    }
  #endif
}
