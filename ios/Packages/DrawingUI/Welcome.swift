import MotionSwiftUI
import SwiftUI

struct Welcome: View {
  let done: (Bool) -> Void
  @Environment(\.accessibilityReduceMotion) private var reduced
  @Environment(\.scenePhase) private var phase
  @State private var player = MotionPlayer(
    configuration: .init(scale: 0.625, cacheBytes: 12 << 20, retainsModules: true))
  @State private var unavailable = false
  @State private var index = 0
  @Environment(\.locale) private var locale
  private let chapters: [(LocalizedStringKey, LocalizedStringKey, String)] = [
    (
      "Your ideas start here", "Sketch a thought, connect the dots, and turn it into a diagram.",
      "scribble.variable"
    ),
    (
      "Draw on any device", "Use your finger, Apple Pencil, or mouse to draw and move shapes.",
      "pencil.tip"
    ),
    (
      "From words to a flowchart",
      "Describe a process to the agent, then edit each step on the canvas.", "sparkles"
    ),
    (
      "Draw together", "Invite others to a live room and work on a copy of your drawing.",
      "person.2"
    ),
  ]
  private var lastSlide: Bool { index == chapters.count - 1 }
  private var compositionID: String {
    "Slide" + String(index) + (locale.language.languageCode?.identifier == "zh" ? "CN" : "")
  }
  private func showSlide() {
    guard player.status == .ready else { return }
    player.pause()
    guard let slide = player.compositions.first(where: { $0.id == compositionID }) else {
      unavailable = true
      return
    }
    unavailable = false
    if player.composition?.id != slide.id || player.renderError != nil {
      player.select(compositionID: slide.id)
    }
    if reduced {
      let seconds = [4.83, 7.08, 6.88, 4.08][index]
      player.seek(to: Int((seconds * slide.fps).rounded()))
    } else if player.currentFrame != 0 {
      player.seek(to: 0)
    }
    syncPlayback()
  }
  private var accent: Color { Color(red: 0.36, green: 0.29, blue: 0.78) }
  private func syncPlayback() {
    guard let composition = player.composition else { return }
    if reduced || phase != .active || unavailable {
      player.pause()
    } else if player.currentFrame < composition.durationInFrames - 1 {
      player.play()
    }
  }
  var body: some View {
    GeometryReader { proxy in
      ScrollView {
        VStack(spacing: 0) {
          HStack {
            Image(systemName: "scribble.variable").font(.title2.bold()).foregroundStyle(.white)
              .frame(width: 38, height: 38).background(
                accent, in: RoundedRectangle(cornerRadius: 12))
            Text("FlowcyDraw").font(.title3.bold())
            Spacer()
            Button("Skip") { done(false) }.buttonStyle(.plain).foregroundStyle(.secondary)
              .keyboardShortcut(.cancelAction)
          }.padding(.bottom, 20)
          Spacer(minLength: 0)
          Color(red: 0.996, green: 0.98, blue: 0.94).aspectRatio(16.0 / 9, contentMode: .fit)
            .overlay {
              if unavailable {
                Image(systemName: chapters[index].2).font(.system(size: 64)).foregroundStyle(accent)
              } else {
                WelcomeAnimation(player: player)
              }
            }
            .clipShape(RoundedRectangle(cornerRadius: 22))
          HStack(spacing: 0) {
            ForEach(chapters.indices, id: \.self) { i in
              Button {
                index = i
              } label: {
                Capsule().fill(i == index ? accent : Color.secondary.opacity(0.27))
                  .frame(width: i == index ? 28 : 8, height: 8)
                  .frame(width: 40, height: 44).contentShape(Rectangle())
              }.buttonStyle(.plain).accessibilityLabel(Text(chapters[i].0))
                .accessibilityAddTraits(i == index ? .isSelected : [])
            }
          }.sensoryFeedback(.selection, trigger: index)
          Text(chapters[index].0).font(.system(.largeTitle, design: .rounded, weight: .bold))
            .minimumScaleFactor(0.78).accessibilityAddTraits(.isHeader)
          Text(chapters[index].1).font(.body).foregroundStyle(.secondary)
            .frame(maxWidth: 390).padding(.top, 8).fixedSize(horizontal: false, vertical: true)
          Spacer(minLength: 26)
          Button {
            if lastSlide { done(true) } else { index += 1 }
          } label: {
            HStack {
              Text(lastSlide ? LocalizedStringKey("Start Drawing") : LocalizedStringKey("Next"))
              Image(systemName: "arrow.right")
            }.font(.headline).foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 54)
              .background(accent, in: Capsule())
          }.buttonStyle(.plain).frame(maxWidth: 390).keyboardShortcut(.defaultAction)
            .accessibilityIdentifier(lastSlide ? "welcome-start" : "welcome-next")
        }
        .multilineTextAlignment(.center).padding(24)
        .frame(minHeight: proxy.size.height)
      }.scrollBounceBehavior(.basedOnSize)
    }
    #if os(macOS)
      .frame(width: 620, height: 630)
    #endif
    .task {
      guard let project = Bundle.main.url(forResource: "Welcome", withExtension: nil) else {
        unavailable = true
        return
      }
      player.loops = false
      await player.load(
        .portable(project: project, entry: "src/index.tsx"), compositionID: compositionID)
      guard !Task.isCancelled else { return }
      guard player.status == .ready else {
        unavailable = true
        return
      }
      showSlide()
    }
    .onChange(of: compositionID) { showSlide() }
    .onChange(of: player.renderError) { _, error in
      if error != nil {
        unavailable = true
        player.pause()
      }
    }
    .onChange(of: reduced) { showSlide() }
    .onChange(of: phase) { syncPlayback() }
    .onDisappear { player.pause() }
  }
}

// Keep frame updates local to the artwork so the sheet doesn't relayout on every tick.
private struct WelcomeAnimation: View {
  let player: MotionPlayer

  var body: some View {
    if let frame = player.displayedFrame {
      Image(decorative: frame.image, scale: 1).resizable()
    } else {
      ProgressView()
    }
  }
}
