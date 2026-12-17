import SwiftUI

#if os(macOS)
  struct Input: NSViewRepresentable {
    var editor: Editor
    func makeNSView(context: Context) -> Surface { Surface(editor) }
    func updateNSView(_ view: Surface, context: Context) { view.editor = editor }
  }
  final class Surface: NSView {
    var editor: Editor
    init(_ editor: Editor) {
      self.editor = editor
      super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    func sample(_ e: NSEvent) -> Sample {
      .init(
        convert(e.locationInWindow, from: nil), time: e.timestamp,
        modifiers: e.modifierFlags.contains(.shift) ? 1 : 0)
    }
    override func mouseDown(with e: NSEvent) {
      window?.makeFirstResponder(self)
      editor.begin(sample(e), clickCount: e.clickCount)
    }
    override func mouseDragged(with e: NSEvent) { editor.drag(sample(e)) }
    override func mouseUp(with e: NSEvent) { editor.end() }
    override func cancelOperation(_ sender: Any?) { editor.end(cancel: true) }
    override func scrollWheel(with e: NSEvent) {
      editor.offset.x += e.scrollingDeltaX
      editor.offset.y += e.scrollingDeltaY
    }
    override func magnify(with e: NSEvent) {
      editor.scale(1 + e.magnification, around: sample(e).point)
    }
    override func rightMouseDown(with e: NSEvent) { editor.showingPropertiesSheet = true }
    override func resetCursorRects() {
      addCursorRect(
        bounds,
        cursor: editor.tool == .hand ? .openHand : editor.tool == .select ? .arrow : .crosshair)
    }
    override func keyDown(with e: NSEvent) {
      let keys = [
        "v": Pen.select, "h": .hand, "r": .rectangle, "o": .ellipse, "d": .diamond, "a": .arrow,
        "l": .line, "p": .freedraw, "t": .text, "e": .eraser,
      ]
      if (e.keyCode == 36 || e.keyCode == 76) && editor.tool == .select {
        editor.editSelection()
      } else if let pen = keys[e.charactersIgnoringModifiers ?? ""] {
        editor.tool = pen
      } else if e.keyCode == 53 {
        editor.end(cancel: true)
        editor.tool = .select
        editor.selected = []
      } else {
        super.keyDown(with: e)
      }
    }
  }
#else
  import UIKit
  struct Input: UIViewRepresentable {
    var editor: Editor
    func makeUIView(context: Context) -> Surface { Surface(editor) }
    func updateUIView(_ view: Surface, context: Context) { view.editor = editor }
  }
  final class Surface: UIView, UIGestureRecognizerDelegate {
    var editor: Editor
    weak var current: UITouch?
    init(_ editor: Editor) {
      self.editor = editor
      super.init(frame: .zero)
      isMultipleTouchEnabled = true
      let pan = UIPanGestureRecognizer(target: self, action: #selector(scroll))
      pan.minimumNumberOfTouches = 2
      pan.allowedScrollTypesMask = .all
      let pinch = UIPinchGestureRecognizer(target: self, action: #selector(magnify))
      let menu = UITapGestureRecognizer(target: self, action: #selector(options))
      // UIKit also recognizes ordinary finger taps unless the device type is restricted.
      menu.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
      menu.buttonMaskRequired = .secondary
      for gesture in [pan, pinch, menu] as [UIGestureRecognizer] {
        gesture.delegate = self
        addGestureRecognizer(gesture)
      }
      addInteraction(UIPointerInteraction(delegate: nil))
    }
    required init?(coder: NSCoder) { nil }
    func gestureRecognizer(
      _ gestureRecognizer: UIGestureRecognizer,
      shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool { true }
    @objc func options() { editor.properties = true }
    @objc func scroll(_ g: UIPanGestureRecognizer) {
      cancel()
      let p = g.translation(in: self)
      editor.offset.x += p.x
      editor.offset.y += p.y
      g.setTranslation(.zero, in: self)
    }
    @objc func magnify(_ g: UIPinchGestureRecognizer) {
      cancel()
      editor.scale(g.scale, around: g.location(in: self))
      g.scale = 1
    }
    func cancel() {
      if current != nil {
        editor.end(cancel: true)
        current = nil
      }
    }
    func sample(_ t: UITouch, _ event: UIEvent?) -> Sample {
      .init(
        t.location(in: self),
        source: t.type == .pencil ? .pencil : t.type == .indirectPointer ? .pointer : .touch,
        time: t.timestamp,
        pressure: t.type == .pencil && t.maximumPossibleForce > 0
          ? t.force / t.maximumPossibleForce : nil, buttons: Int(event?.buttonMask.rawValue ?? 1),
        modifiers: event?.modifierFlags.contains(.shift) == true ? 1 : 0)
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
      guard let t = touches.first, event?.buttonMask.contains(.secondary) != true else { return }
      if current != nil || (event?.allTouches?.count ?? 1) > 1 {
        cancel()
        return
      }
      current = t
      editor.begin(sample(t, event), clickCount: t.tapCount)
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
      guard let current, touches.contains(current) else { return }
      for t in event?.coalescedTouches(for: current) ?? [current] { editor.drag(sample(t, event)) }
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
      if let t = current, touches.contains(t) {
        editor.end()
        current = nil
      }
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { cancel() }
  }
#endif
