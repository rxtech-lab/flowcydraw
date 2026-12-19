import DrawingUI
import SwiftUI

#if os(macOS)
  import AppKit
#endif
#if FLOWCY_DIRECT
  import Sparkle
#endif
@main struct FlowcyDrawApp: App {
  #if FLOWCY_DIRECT
    private let updates: SPUStandardUpdaterController? = {
      #if DEBUG
        return nil
      #else
        guard let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String,
          Data(base64Encoded: key)?.count == 32,
          let feed = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String,
          URL(string: feed)?.scheme == "https"
        else { return nil }
        return SPUStandardUpdaterController(
          startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
      #endif
    }()
  #endif
  #if DEBUG
    private var reviewAppearance: ColorScheme? {
      let args = ProcessInfo.processInfo.arguments
      guard args.contains("-Review") else { return nil }
      return args.contains("-ReviewLight") ? .light : args.contains("-ReviewDark") ? .dark : nil
    }
  #endif
  private func workspace(project: String? = nil) -> some View {
    Workspace(project: project)
      #if DEBUG
        .preferredColorScheme(reviewAppearance)
      #endif
      #if os(macOS)
        .frame(minWidth: 800, minHeight: 540)
        .background(WorkspaceTabbing())
      #endif
  }
  var body: some Scene {
    WindowGroup("Projects", id: "projects") { workspace() }
    #if os(macOS)
      .defaultSize(width: 1320, height: 860)
      .commands {
        ProjectsCommands()
        #if FLOWCY_DIRECT
          CommandGroup(after: .appInfo) {
            if let updates { Button("Check for Updates…") { updates.checkForUpdates(nil) } }
          }
        #endif
      }
    #endif
    #if os(macOS)
      Settings { AgentSettings() }
    #endif
    WindowGroup("Drawing", id: "drawing", for: String.self) { $id in
      workspace(project: id)
    }
    #if os(macOS)
      .defaultSize(width: 1320, height: 860)
    #endif
  }
}
#if os(macOS)
  private struct WorkspaceTabbing: NSViewRepresentable {
    final class WindowView: NSView {
      override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        window.tabbingIdentifier = "FlowcyDraw.Workspace"
        window.tabbingMode = .preferred
      }
    }

    func makeNSView(context: Context) -> WindowView { WindowView() }
    func updateNSView(_ view: WindowView, context: Context) {}
  }

  struct ProjectsCommands: Commands {
    @Environment(\.openWindow) var openWindow
    var body: some Commands {
      CommandGroup(replacing: .newItem) {
        Button("New Tab") { openWindow(id: "projects") }.keyboardShortcut("t")
      }
      CommandGroup(after: .windowList) { Button("Projects") { openWindow(id: "projects") } }
    }
  }
#endif
