import DrawingCollaboration
import SwiftUI

@main struct Clip: App {
  private struct Invitation: Identifiable { let id: String }
  @State private var invite: Invitation?

  var body: some Scene {
    WindowGroup {
      VStack(spacing: 20) {
        Image(systemName: "person.2.wave.2").font(.system(size: 55)).foregroundStyle(.blue)
        Text("Join a drawing").font(.largeTitle.bold())
        Text("Open a FlowcyDraw invitation to get started.").multilineTextAlignment(.center)
      }
      .padding(30)
      .fullScreenCover(item: $invite) { RoomView(invitation: $0.id) }
      .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { event in
        if let url = event.webpageURL, let id = RoomInvitation.identifier(in: url.absoluteString) {
          invite = Invitation(id: id)
        }
      }
    }
  }
}
