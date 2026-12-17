import DrawingCollaboration
import SwiftUI

struct FlowcyUsage: View {
  let chat: DrawingChat
  @Environment(\.dismiss) private var dismiss
  @State private var signingIn = false
  @State private var failure: String?

  var body: some View {
    NavigationStack {
      Form {
        if chat.needsLogin || chat.usageError != nil {
          Text(
            "Sign in to use Flowcy models and view your allowance. No drawing will be sent when you sign in."
          )
          Button("Continue with Flowcy") {
            signingIn = true
            Task {
              defer { signingIn = false }
              do {
                try await Account.shared.signIn()
                await chat.refresh()
                if !chat.catalog.isEmpty { dismiss() }
              } catch { failure = error.localizedDescription }
            }
          }.buttonStyle(.borderedProminent)
        }
        if let error = chat.usageError { Text(error).foregroundStyle(.secondary) }
        ForEach(chat.meters) { meter in
          VStack(alignment: .leading, spacing: 6) {
            Text(meter.key.replacingOccurrences(of: "agent_cost_", with: "").capitalized).bold()
            Text(
              "\(Meter.dollars(meter.used)) / \(meter.limit.map(Meter.dollars) ?? String(localized: "Unlimited"))"
            )
            ProgressView(value: meter.fraction)
            if meter.fraction >= 1 { Text("Limit reached").foregroundStyle(.red) }
            if let reset = meter.resetsAt {
              Text(String(localized: "Resets ") + reset).font(.caption)
            }
          }
        }
        Button("Refresh") { Task { await chat.refresh() } }
      }
      .formStyle(.grouped).disabled(signingIn || chat.loading)
      .overlay {
        if signingIn || chat.loading {
          ProgressView().padding().background(.regularMaterial, in: Capsule())
        }
      }
      .navigationTitle("Flowcy usage")
      .toolbar { Button("Done") { dismiss() } }
      .alert("Flowcy", isPresented: Binding(get: { failure != nil }, set: { _ in failure = nil })) {
        Button("OK", role: .cancel) {}
      } message: {
        Text(failure ?? "")
      }
    }
    .frame(minWidth: 320, maxWidth: .infinity, minHeight: 360, maxHeight: .infinity)
    .task { await chat.refresh() }
  }
}
