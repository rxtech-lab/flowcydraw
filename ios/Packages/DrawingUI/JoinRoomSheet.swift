import DrawingCollaboration
import SwiftUI

struct JoinRoomSheet: View {
  let join: (String) -> Void
  @State private var link = ""
  @FocusState private var focused: Bool

  private var invitation: String? { RoomInvitation.identifier(in: link) }
  private var invalid: Bool { !link.isEmpty && invitation == nil }

  var body: some View {
    ScrollView {
      VStack(spacing: 22) {
        RoomIllustration()
        VStack(spacing: 8) {
          Text("Join a shared drawing").font(.title2.bold()).accessibilityAddTraits(.isHeader)
          Text("Paste the invitation link from the room owner.")
            .font(.body).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        VStack(alignment: .leading, spacing: 8) {
          Text("Invitation link").font(.subheadline.weight(.semibold))
          linkField
          if invalid {
            Label(
              "Enter a valid FlowcyDraw invitation link.", systemImage: "exclamationmark.circle"
            )
            .font(.footnote).foregroundStyle(.red)
          }
        }
        VStack(spacing: 12) {
          Button(action: submit) {
            Text(LocalizedStringKey(Account.shared.isSignedIn ? "Join Room" : "Sign In to Join"))
              .fontWeight(.semibold).frame(maxWidth: .infinity)
          }
          .controlSize(.large).buttonStyle(.borderedProminent)
          .keyboardShortcut(.defaultAction)
          .disabled(invitation == nil || Account.shared.isRestoring)
          .accessibilityIdentifier("join-submit")
          Label("The owner approves each new device.", systemImage: "lock")
            .font(.footnote).foregroundStyle(.secondary)
        }
      }
      .padding(.horizontal, 26).padding(.vertical, 20)
      .frame(maxWidth: 460)
      .frame(maxWidth: .infinity)
    }
    .scrollBounceBehavior(.basedOnSize)
    .defaultScrollAnchor(.center, for: .alignment)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .overlay(alignment: .topTrailing) { FloatingCloseButton() }
    .task { await Account.shared.restore() }
    .sensoryFeedback(.selection, trigger: invitation != nil) { _, valid in valid }
    #if os(macOS)
      .frame(width: 460, height: 420)
    #else
      .presentationDetents(
        UIDevice.current.userInterfaceIdiom == .phone ? [.height(500), .large] : [.large]
      )
      .presentationDragIndicator(.automatic)
    #endif
  }

  private var linkField: some View {
    HStack(spacing: 10) {
      Image(systemName: "link").foregroundStyle(.secondary)
      TextField(
        "Invitation link", text: $link, prompt: Text(verbatim: "https://draw.flowcy.app/r/…")
      )
      .textFieldStyle(.plain)
      .focused($focused)
      .autocorrectionDisabled()
      #if os(iOS)
        .keyboardType(.URL).textInputAutocapitalization(.never)
      #endif
      .submitLabel(.go).onSubmit(submit)
      .accessibilityIdentifier("invitation-link")
      if link.isEmpty {
        PasteButton(payloadType: String.self) { strings in
          link = strings.first ?? ""
        }
        .labelStyle(.titleOnly).controlSize(.small)
      } else {
        Button {
          link = ""
          focused = true
        } label: {
          Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
        }.buttonStyle(.plain).accessibilityLabel("Clear link")
      }
    }
    .padding(.horizontal, 12).frame(minHeight: 46)
    .background(.background.secondary, in: .rect(cornerRadius: 12))
    .overlay {
      RoundedRectangle(cornerRadius: 12)
        .strokeBorder(
          invalid ? Color.red : focused ? Color.accentColor : .secondary.opacity(0.24),
          lineWidth: focused ? 1.5 : 1
        )
        .allowsHitTesting(false)
    }
  }

  private func submit() {
    guard let invitation, !Account.shared.isRestoring else { return }
    join(invitation)
  }
}

private struct RoomIllustration: View {
  var body: some View {
    ZStack {
      Dots().mask(
        RadialGradient(colors: [.black, .clear], center: .center, startRadius: 52, endRadius: 164))
      Circle().fill(.orange.opacity(0.22)).stroke(.orange, lineWidth: 2.5)
        .frame(width: 55, height: 55).offset(x: 25, y: 10)
      RoundedRectangle(cornerRadius: 12)
        .fill(.indigo.opacity(0.22)).stroke(.indigo, lineWidth: 2.5)
        .frame(width: 69, height: 51)
        .padding(6)
        .overlay {
          Rectangle().stroke(.indigo.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
          ForEach(0..<4, id: \.self) { i in
            Circle().fill(.background).stroke(.indigo, lineWidth: 1.5)
              .frame(width: 7, height: 7).offset(
                x: i.isMultiple(of: 2) ? -40 : 40, y: i < 2 ? -31 : 31)
          }
        }
        .rotationEffect(.degrees(-9)).offset(x: -18, y: -5)
      cursor(.indigo).rotationEffect(.degrees(94)).offset(x: -73, y: 30)
      cursor(.orange).offset(x: 63, y: 24)
    }
    .frame(height: 104)
    .accessibilityHidden(true)
  }

  private func cursor(_ color: Color) -> some View {
    Image(systemName: "cursorarrow").font(.system(size: 27, weight: .bold))
      .foregroundStyle(color.gradient).shadow(color: color.opacity(0.25), radius: 3, y: 3)
  }
}
