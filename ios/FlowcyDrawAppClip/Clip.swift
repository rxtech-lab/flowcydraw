import DrawingCollaboration
import SwiftUI

@main struct Clip: App {
  @State var invite: URL?
  var body: some Scene {
    WindowGroup {
      Group {
        if let invite {
          RoomView(invitation: invite.lastPathComponent)
        } else {
          VStack(spacing: 20) {
            Image(systemName: "person.2.wave.2").font(.system(size: 55)).foregroundStyle(.blue)
            Text("Join a drawing").font(.largeTitle.bold())
            Text("Open a FlowcyDraw invitation to get started.").multilineTextAlignment(.center)
          }.padding(30)
        }
      }.onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { event in
        if let url = event.webpageURL, url.host == "draw.flowcy.app", url.path.hasPrefix("/r/") {
          invite = url
        }
      }
    }
  }
}
