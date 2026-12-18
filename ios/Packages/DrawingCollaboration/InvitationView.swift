import DrawingEditor
import DrawingRenderer
import CryptoKit
import SwiftUI


struct InvitationLink: View {
  let link: URL
  @State private var copied = false

  var body: some View {
    VStack(spacing: 12) {
      Text(verbatim: link.absoluteString)
        .font(.callout.monospaced()).textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
        .padding(12).background(.background.secondary, in: .rect(cornerRadius: 12))
        .accessibilityLabel("Invitation link").accessibilityValue(link.absoluteString)
      HStack {
        Button {
          #if os(macOS)
            NSPasteboard.general.clearContents()
            copied = NSPasteboard.general.setString(link.absoluteString, forType: .string)
          #else
            UIPasteboard.general.string = link.absoluteString
            copied = true
          #endif
        } label: {
          Label("Copy Link", systemImage: "doc.on.doc")
            .fontWeight(.semibold).frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .accessibilityIdentifier("copy-invitation")
        .sensoryFeedback(.success, trigger: copied) { _, success in success }
        .overlay {
          if copied {
            Label("Link copied", systemImage: "checkmark").fontWeight(.semibold)
              .foregroundStyle(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
              .background(.tint, in: Capsule())
              .allowsHitTesting(false)
              .task {
                try? await Task.sleep(for: .seconds(2))
                copied = false
              }
          }
        }
        ShareLink(item: link) {
          Label("Share Link", systemImage: "square.and.arrow.up")
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered).tint(.primary)
        .accessibilityIdentifier("share-invitation")
      }
      #if os(macOS)
        .labelStyle(.titleAndIcon)
      #else
        .font(.subheadline).labelStyle(.titleOnly)
      #endif
      .multilineTextAlignment(.center)
      .fixedSize(horizontal: false, vertical: true)
      .controlSize(.large)
      Label("One device · Valid for one hour", systemImage: "clock")
        .font(.footnote).foregroundStyle(.secondary)
    }
  }
}

#if os(macOS)
  public struct RoomAvatars: View {
    let live: RoomSession
    public init(_ live: RoomSession) { self.live = live }

    public var body: some View {
      let members = live.participants
      HStack(spacing: -4) {
        ForEach(members.prefix(4)) { member in
          Text(verbatim: member.displayName.prefix(1).uppercased())
            .frame(width: 26, height: 26)
            .background(Color(cgColor: Ink.color(member.color)), in: Circle())
            .overlay(Circle().strokeBorder(.background, lineWidth: 1.5))
            .help(member.displayName).accessibilityLabel(Text(verbatim: member.displayName))
        }
        if members.count > 4 {
          Text("+\(members.count - 4)").frame(minWidth: 26, minHeight: 26)
            .background(.gray, in: Circle())
            .help(members.dropFirst(4).map(\.displayName).joined(separator: ", "))
        }
      }.font(.caption.bold()).foregroundStyle(.white).fixedSize()
    }
  }
#endif

public struct RoomActions: View {
  let live: RoomSession
  public init(_ live: RoomSession) { self.live = live }

  public var body: some View {
    Section {
      Label(LocalizedStringKey(live.status), systemImage: "cloud")
      if live.stopped {
        Button("Retry", systemImage: "arrow.clockwise") { live.retry += 1 }
      } else if live.owner {
        Button("Create Invitation", systemImage: "person.badge.plus") {
          Task { await live.createInvitation() }
        }.disabled(live.inviting)
        if let link = live.invite {
          ShareLink(item: link) { Label("Share Link", systemImage: "link") }
        }
      }
    }
    if !live.members.isEmpty {
      Menu("Room members", systemImage: "person.2") {
        ForEach(live.members) { member in
          Text(verbatim: member.displayName + " · " + NSLocalizedString(member.role, comment: ""))
        }
      }
    }
  }
}

public struct RoomOverlay: View {
  let live: RoomSession
  @Environment(\.colorScheme) private var scheme
  @State private var candidate: Member?
  @State private var dismissed: URL?

  public init(_ live: RoomSession) { self.live = live }

  public var body: some View {
    GeometryReader { proxy in
      let narrow = proxy.size.width < 670
      if let ed = live.editor {
        ForEach(live.people.keys.sorted(), id: \.self) { key in
          if let info = live.people[key]?.info,
            let member = live.members.first(where: { $0.device == key && $0.role != "pending" })
          {
            let point = CGPoint(x: info.pointer.x, y: info.pointer.y)
            let hex = Ink.pointerColor(member.color, over: ed.scene, at: point,
              zoom: ed.zoom, dark: scheme == .dark)
            let color = Color(cgColor: Ink.color(hex))
            let ink: Color = hex == "#ffffff" ? .black : .white
            VStack(alignment: .leading, spacing: 1) {
              Image(systemName: "cursorarrow").foregroundStyle(color)
                .shadow(color: ink, radius: 1)
              Text(verbatim: member.displayName).font(.caption.bold()).lineLimit(1)
                .foregroundStyle(ink).padding(.vertical, 4).padding(.horizontal, 8)
                .background(color, in: Capsule()).overlay(Capsule().stroke(ink))
                .padding(.leading, 10)
            }.frame(maxWidth: 200, alignment: .leading)
              .offset(x: point.x * ed.zoom + ed.offset.x, y: point.y * ed.zoom + ed.offset.y)
              .allowsHitTesting(false)
          }
        }
      }
      if live.editor?.editingText != true || live.requestCount > 0 {
        notice
          .padding(narrow ? 12 : 16)
          .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
          .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: narrow ? .bottom : .bottomTrailing)
          .padding(.horizontal, 14).padding(.bottom, narrow ? 76 : 14)
      }
    }
    .sensoryFeedback(.success, trigger: live.invite) { _, link in link != nil }
    .sensoryFeedback(.warning, trigger: live.requestCount) { old, new in new > old }
    .sensoryFeedback(.success, trigger: live.responding) { old, new in old && !new && live.error.isEmpty }
    .confirmationDialog(
      "Verify the participant’s public key",
      isPresented: Binding(get: { candidate != nil }, set: { if !$0 { candidate = nil } }),
      titleVisibility: .visible, presenting: candidate
    ) { member in
      Button("Allow Editing") { Task { await live.approve(member, "editor") } }
      Button("View Only") { Task { await live.approve(member, "viewer") } }
      Button("Decline", role: .destructive) { Task { await live.approve(member, "decline") } }
      Button("Cancel", role: .cancel) {}
    } message: { member in
      Text(verbatim: member.displayName + "\n" + member.pub)
    }
  }

  @ViewBuilder private var notice: some View {
    if live.inviting || live.responding {
      ProgressView(LocalizedStringKey(live.inviting ? "Creating invitation…" : "Updating"))
        .controlSize(.small)
    } else if !live.error.isEmpty {
      HStack {
        Text(live.error).font(.callout)
        if live.stopped {
          Button("Retry") { live.retry += 1 }
        } else {
          Button("Close", systemImage: "xmark") { live.error = "" }.labelStyle(.iconOnly)
        }
      }.frame(maxWidth: 320)
    } else if live.owner, let member = live.members.first(where: { $0.role == "pending" }) {
      HStack(spacing: 12) {
        Image(systemName: "person.badge.clock").font(.title2).foregroundStyle(.tint)
        VStack(alignment: .leading, spacing: 3) {
          Text("Request to join").font(.headline)
          Text(verbatim: member.displayName).font(.subheadline).foregroundStyle(.secondary)
            .lineLimit(1).truncationMode(.middle)
        }
        Spacer(minLength: 0)
        Button("Review Request") { candidate = member }
          .buttonStyle(.borderedProminent).accessibilityIdentifier("review-request")
      }.frame(maxWidth: 360)
    } else if let link = live.invite, dismissed != link {
      VStack(spacing: 12) {
        HStack {
          Label("Invite to collaborate", systemImage: "person.2.badge.plus").font(.headline)
          Spacer()
          Button("Close", systemImage: "xmark") { dismissed = link }
            .labelStyle(.iconOnly).buttonStyle(.borderless).tint(.secondary)
        }
        InvitationLink(link: link).id(link)
      }.frame(maxWidth: 350)
    } else {
      Label(LocalizedStringKey(live.status), systemImage: live.status == "Live" ? "checkmark.icloud" : "cloud")
        .font(.callout.weight(.medium)).foregroundStyle(live.status == "Live" ? Color.green : Color.primary)
        .accessibilityIdentifier("room-status")
    }
  }
}

public struct JoiningRoom: View {
  let live: RoomSession
  public init(_ live: RoomSession) { self.live = live }

  public var body: some View {
    VStack(spacing: 18) {
      Image(systemName: "person.2.wave.2").font(.largeTitle).foregroundStyle(.tint)
      Text("Join a drawing").font(.title2.bold())
      if live.error.isEmpty {
        ProgressView(LocalizedStringKey(live.status))
        if live.pending {
          Text("Confirm this public key with the owner").font(.callout).foregroundStyle(.secondary)
          Text(live.priv.publicKey.rawRepresentation.base64EncodedString())
            .font(.callout.monospaced()).textSelection(.enabled)
        }
      } else {
        Text(live.error)
        Button("Retry") { live.retry += 1 }.buttonStyle(.borderedProminent)
      }
    }.multilineTextAlignment(.center).padding(28)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

// The App Clip has no project library. It opens the same session directly in its root view.
public struct RoomView: View {
  @State private var live: RoomSession
  public init(invitation: String) { _live = State(initialValue: RoomSession(invitation: invitation)) }

  public var body: some View {
    AccountRequired {
      Group {
        if let ed = live.editor {
          Board(ed).overlay { RoomOverlay(live) }
            .onChange(of: ed.revision) { _, _ in live.stageChanges() }
            .onChange(of: ed.cursor) { _, p in if let p { live.pointer(p) } }
            .onDisappear { live.stageChanges() }
        } else {
          JoiningRoom(live)
        }
      }.task(id: live.retry) { await live.connect() }
    }
  }
}
