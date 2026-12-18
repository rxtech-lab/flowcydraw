import DrawingCollaboration
import SwiftUI

struct FlowcyUsage: View {
  let chat: DrawingChat
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    AccountRequired {
      usage
    }
  }

  private var usage: some View {
    NavigationStack {
      Form {
        if let error = chat.usageError { Text(error).foregroundStyle(.secondary) }
        ForEach(chat.meters) { meter in
          VStack(alignment: .leading, spacing: 6) {
            Text(meter.key.replacingOccurrences(of: "agent_cost_", with: "").capitalized).bold()
            if meter.limit == nil {
              Text("Unlimited")
            } else {
              Text("\(meter.fraction.formatted(.percent.precision(.fractionLength(0)))) used")
              ProgressView(value: meter.fraction)
            }
            if meter.fraction >= 1 { Text("Limit reached").foregroundStyle(.red) }
            if let reset = meter.resetsAt {
              Text(String(localized: "Resets ") + reset).font(.caption)
            }
          }
        }
        Button("Refresh") { Task { await chat.refresh() } }
      }
      .formStyle(.grouped).disabled(chat.loading)
      .overlay {
        if chat.loading {
          ProgressView().padding().background(.regularMaterial, in: Capsule())
        }
      }
      .navigationTitle("Flowcy usage")
      .toolbar { Button("Done") { dismiss() } }
    }
    .frame(minWidth: 320, maxWidth: .infinity, minHeight: 360, maxHeight: .infinity)
    .task { await chat.refresh() }
  }
}
