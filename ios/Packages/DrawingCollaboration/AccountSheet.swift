import RxAuthSwiftUI
import SwiftUI

public struct FloatingCloseButton: View {
  @Environment(\.dismiss) private var dismiss

  public init() {}

  public var body: some View {
    Button("Close", systemImage: "xmark") { dismiss() }
      .labelStyle(.iconOnly)
      .font(.body.weight(.semibold))
      .buttonStyle(.glass)
      .buttonBorderShape(.circle)
      .controlSize(.large)
      .keyboardShortcut(.cancelAction)
      .help("Close")
      .accessibilityIdentifier("sheet-close")
      .padding(16)
  }
}

/// Keep the original destination mounted only for the current signed-in account.
public struct AccountRequired<Content: View>: View {
  private let account = Account.shared
  private let content: () -> Content

  public init(@ViewBuilder content: @escaping () -> Content) { self.content = content }

  public var body: some View {
    Group {
      if account.isRestoring {
        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if account.isSignedIn {
        content().id(account.manager.currentUser?.id)
      } else {
        SignInSheet(dismissOnSuccess: false)
      }
    }
    .task { await account.restore() }
  }
}

public struct SignInSheet: View {
  private let dismissOnSuccess: Bool
  public init(dismissOnSuccess: Bool = true) { self.dismissOnSuccess = dismissOnSuccess }
  private let account = Account.shared
  @Environment(\.dismiss) private var dismiss

  public var body: some View {
    RxSignInView(
      manager: account.manager,
      appearance: RxSignInAppearance(
        icon: .systemImage("scribble.variable"),
        title: "Sign in to FlowcyDraw",
        subtitle: "Join shared drawings and use Flowcy models.",
        accentColor: Color(red: 0.35, green: 0.29, blue: 0.76), secondaryColor: .blue),
      style: .native
    )
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .safeAreaPadding(
      .top, account.manager.errorMessage != nil || account.manager.infoMessage != nil ? 50 : 0
    )
    #if os(iOS)
      .safeAreaPadding(.bottom, UIDevice.current.userInterfaceIdiom == .pad ? 22 : 0)
    #endif
    .overlay(alignment: .topTrailing) {
      FloatingCloseButton().disabled(account.manager.isAuthenticating)
    }
    .interactiveDismissDisabled(account.manager.isAuthenticating)
    .onAppear {
      account.manager.clearError()
      account.manager.clearInfo()
    }
    .onChange(of: account.isSignedIn) { _, signedIn in
      if signedIn && dismissOnSuccess { dismiss() }
    }
    .sensoryFeedback(.success, trigger: account.isSignedIn) { _, signedIn in signedIn }
    #if os(macOS)
      .frame(width: 480, height: 620)
    #endif
  }
}

public struct AccountSection: View {
  private let account = Account.shared
  private let signIn: () -> Void
  @State private var signOut = false
  @State private var signingOut = false

  public init(signIn: @escaping () -> Void) { self.signIn = signIn }

  @ViewBuilder private var avatar: some View {
    if account.isSignedIn {
      let url = account.manager.currentUser?.image.flatMap { URL(string: $0) }
      AsyncImage(url: url?.scheme == "https" ? url : nil) { phase in
        if let image = phase.image {
          image.resizable().scaledToFill()
        } else {
          Circle().fill(.tint.opacity(0.15))
            .overlay {
              Text(account.displayName.prefix(1).uppercased())
                .font(.headline).foregroundStyle(.tint)
            }
        }
      }
      .frame(width: 32, height: 32)
      .clipShape(Circle())
    } else {
      Image(systemName: "person.crop.circle.fill")
        .font(.largeTitle).foregroundStyle(.tint)
    }
  }

  public var body: some View {
    Group {
      if account.isRestoring {
        ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 44)
      } else {
        Button {
          if account.isSignedIn { signOut = true } else { signIn() }
        } label: {
          HStack(spacing: 10) {
            avatar.accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
              if account.isSignedIn {
                Text(account.displayName).fontWeight(.medium).lineLimit(1)
                Text("Sign Out").font(.caption).foregroundStyle(.secondary)
              } else {
                Text("Account").font(.caption).foregroundStyle(.secondary)
                Text("Sign In").fontWeight(.semibold)
              }
            }
            Spacer(minLength: 0)
            Image(
              systemName: account.isSignedIn
                ? "rectangle.portrait.and.arrow.right" : "chevron.right"
            )
            .font(.caption.weight(.medium)).foregroundStyle(.secondary)
          }
          .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("sidebar-account")
        .disabled(signingOut)
        .overlay { if signingOut { ProgressView().controlSize(.small) } }
        .confirmationDialog(
          "Sign out of FlowcyDraw?", isPresented: $signOut, titleVisibility: .visible
        ) {
          Button("Sign Out", role: .destructive) {
            signingOut = true
            Task {
              await account.logout()
              signingOut = false
            }
          }
        } message: {
          Text("Your personal drawings will stay on this device.")
        }
      }
    }
    .sensoryFeedback(.success, trigger: account.isSignedIn) { was, now in was && !now }
  }
}
