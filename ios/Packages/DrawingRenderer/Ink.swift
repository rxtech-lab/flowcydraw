import CoreGraphics
import CoreText
import DrawingCore
import Foundation
import ImageIO

// Seed sequence and cubic control points ported from Rough.js (MIT, see notices).
public struct Rough {
  var seed: UInt32
  let roughness: Double
  public init(seed: Int, roughness: Double) {
    self.seed = UInt32(truncatingIfNeeded: seed)
    self.roughness = roughness
  }
  public mutating func next() -> Double {
    seed = seed &* 48271
    return Double(seed & 0x7fff_ffff) / 2_147_483_648
  }
  mutating func segment(_ path: CGMutablePath, _ a: CGPoint, _ b: CGPoint) {
    let dx = b.x - a.x
    let dy = b.y - a.y
    let l = hypot(dx, dy)
    if roughness == 0 {
      path.move(to: a)
      path.addLine(to: b)
      return
    }
    let gain = (l < 200 ? 1 : l > 500 ? 0.4 : 1.233334 - l * 0.0016668) * roughness
    for pass in 1...2 {
      let d = next() * 0.2 + 0.2
      let mx = (2 * next() - 1) * dy * gain / 100
      let my = (1 - 2 * next()) * dx * gain / 100
      let o = min(2, l / 10) * gain / Double(pass)
      func point(_ x: Double, _ y: Double, _ r1: Double, _ r2: Double) -> CGPoint {
        CGPoint(x: x + o * (2 * r1 - 1), y: y + o * (2 * r2 - 1))
      }
      path.move(to: point(a.x, a.y, next(), next()))
      let c1 = point(mx + a.x + dx * d, my + a.y + dy * d, next(), next())
      let c2 = point(mx + a.x + 2 * dx * d, my + a.y + 2 * dy * d, next(), next())
      path.addCurve(to: point(b.x, b.y, next(), next()), control1: c1, control2: c2)
    }
  }
}
public enum Ink {
  public static let registerFonts: Void = {
    for family in ["Virgil-Regular", "Excalifont-Regular"] {
      if let url = Bundle.module.url(forResource: family, withExtension: "ttf") {
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
      }
    }
  }()
  public static let installedFonts: [String] = {
    _ = registerFonts
    return (CTFontManagerCopyAvailablePostScriptNames() as? [String] ?? [])
      .filter { !$0.hasPrefix(".") && DrawingStyle.validFont($0) }.sorted()
  }()
  public static func installedFont(_ name: String) -> String? {
    guard DrawingStyle.validFont(name) else { return nil }
    let font = CTFontCreateWithName(name as CFString, 20, nil)
    let names = [CTFontCopyPostScriptName(font), CTFontCopyFamilyName(font), CTFontCopyFullName(font)]
    guard names.contains(where: { ($0 as String).caseInsensitiveCompare(name) == .orderedSame }) else { return nil }
    return CTFontCopyPostScriptName(font) as String
  }
  public static func family(_ e: Element) -> String {
    if let name = e.raw["customData"]?.fields["flowcyFont"]?.text, let installed = installedFont(name) {
      return installed
    }
    return switch e.n("fontFamily", 1) {
    case 2: "Helvetica"
    case 3: "Menlo"
    case 5: "Excalifont-Regular"
    default: "Virgil-Regular"
    }
  }

  private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

  public static func color(_ hex: String, dark: Bool = false) -> CGColor {
    let code = String(hex.dropFirst())
    let bits =
      UInt64(
        code.count == 3
          ? code.map { String(repeating: String($0), count: 2) }.joined()
          : code.prefix(6).description, radix: 16) ?? 0x243046
    let red = Double((bits >> 16) & 255) / 255
    let green = Double((bits >> 8) & 255) / 255
    let blue = Double(bits & 255) / 255
    let alpha = hex == "transparent" ? 0.0 : 1.0
    // Excalidraw's CSS filter is invert(93%) hue-rotate(180deg).
    // At 180 degrees the hue matrix reflects each channel about the luma.
    let luma = 0.213 * red + 0.715 * green + 0.072 * blue
    func filtered(_ channel: Double) -> Double {
      dark ? min(1, max(0, 0.93 + 0.86 * (channel - 2 * luma))) : channel
    }
    return CGColor(
      colorSpace: sRGB, components: [filtered(red), filtered(green), filtered(blue), alpha])!
  }
  public static func fit(_ scene: Scene, _ size: CGSize, padding: Double = 18, maximum: Double = 10)
    -> CGAffineTransform
  {
    let b = scene.bounds
    guard !b.isNull else { return .identity }
    let z = max(
      0.000001,
      min(
        maximum, (size.width - 2 * padding) / max(1, b.width),
        (size.height - 2 * padding) / max(1, b.height)))
    return CGAffineTransform(translationX: size.width / 2, y: size.height / 2).scaledBy(x: z, y: z)
      .translatedBy(x: -b.midX, y: -b.midY)
  }
  public static func outline(_ e: Element, rough: Bool) -> CGPath {
    let b = e.localBounds
    let p = CGMutablePath()
    var rng = Rough(seed: Int(e.n("seed", 1)), roughness: rough ? e.n("roughness", 1) : 0)
    var ps = e.points
    if !["line", "arrow", "freedraw"].contains(e.kind) {
      if !rough { return e.shapeOutline }
      if let vertices = e.shapeVertices {
        ps = vertices + [vertices[0]]
      } else {
        p.addPath(e.shapeOutline)
        if e.n("roughness", 1) > 0 {
          if e.kind == "ellipse" {
            p.addEllipse(in: b.offsetBy(dx: rng.next() * 3 - 1.5, dy: 1.2))
          } else {
            let radius = e.cornerRadius
            p.addRoundedRect(
              in: b.insetBy(dx: rng.next() * 3 - 1.5, dy: -1.1), cornerWidth: radius,
              cornerHeight: radius)
          }
        }
        return p
      }
    }
    if !rough {
      if let first = ps.first {
        p.move(to: first)
        for pt in ps.dropFirst() { p.addLine(to: pt) }
      }
    } else {
      for (a, b) in zip(ps, ps.dropFirst()) { rng.segment(p, a, b) }
    }
    if e.kind == "arrow" && ps.count >= 2 {
      for (end, start, key) in [
        (ps[ps.count - 1], ps[ps.count - 2], "endArrowhead"), (ps[0], ps[1], "startArrowhead"),
      ] where e.raw[key] != .null && (key == "endArrowhead" || !e.s(key).isEmpty) {
        let angle = atan2(start.y - end.y, start.x - end.x)
        for a in [angle - 0.42, angle + 0.42] {
          rng.segment(p, end, CGPoint(x: end.x + cos(a) * 16, y: end.y + sin(a) * 16))
        }
      }
    }
    return p
  }
  static func drawStroke(_ e: Element, _ ctx: CGContext) {
    let ps = e.points
    let pressures = e.raw["pressures"]?.items ?? []
    guard var last = ps.first else { return }
    var pressure = 0.5
    for i in ps.indices {
      let pt = ps[i]
      let d = hypot(pt.x - last.x, pt.y - last.y)
      let target = i < pressures.count ? pressures[i].num ?? 0.5 : 1 / (1 + d / 7)
      pressure = 0.65 * pressure + 0.35 * target
      let w = max(1, e.n("strokeWidth", 2) * (0.6 + pressure * 2.6))
      let end =
        i + 1 < ps.count ? CGPoint(x: (pt.x + ps[i + 1].x) / 2, y: (pt.y + ps[i + 1].y) / 2) : pt
      ctx.setLineWidth(w)
      ctx.move(to: last)
      ctx.addQuadCurve(to: end, control: pt)
      ctx.strokePath()
      last = end
      if ps.count == 1 {
        ctx.fillEllipse(in: CGRect(x: pt.x - w / 2, y: pt.y - w / 2, width: w, height: w))
      }
    }
  }
  static func text(_ e: Element, _ ctx: CGContext, _ stroke: CGColor) {
    _ = registerFonts
    let f = max(1, e.n("fontSize", 20))
    let font = CTFontCreateWithName(family(e) as CFString, f, nil)
    let b = e.localBounds
    ctx.textMatrix = .identity
    ctx.scaleBy(x: 1, y: -1)
    for (i, line) in e.s("text").components(separatedBy: "\n").enumerated() {
      let l = CTLineCreateWithAttributedString(
        NSAttributedString(
          string: line,
          attributes: [
            .init(kCTFontAttributeName as String): font,
            .init(kCTForegroundColorAttributeName as String): stroke,
          ]))
      let w = CTLineGetTypographicBounds(l, nil, nil, nil)
      let x =
        e.s("textAlign") == "center"
        ? (b.width - w) / 2 : e.s("textAlign") == "right" ? b.width - w : 0
      ctx.textPosition = CGPoint(x: x, y: -(f + Double(i) * f * e.n("lineHeight", 1.25)))
      CTLineDraw(l, ctx)
    }
  }
  static func image(_ str: String) -> CGImage? {
    guard str.hasPrefix("data:image/"), let comma = str.firstIndex(of: ","),
      let data = Data(base64Encoded: String(str[str.index(after: comma)...])),
      data.count < 16_000_000,
      let src = CGImageSourceCreateWithData(data as CFData, nil),
      let uti = CGImageSourceGetType(src),
      ["public.jpeg", "public.png", "org.webmproject.webp", "com.compuserve.gif"].contains(
        uti as String)
    else { return nil }
    return CGImageSourceCreateThumbnailAtIndex(
      src, 0,
      [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceThumbnailMaxPixelSize: 2048, kCGImageSourceCreateThumbnailWithTransform: true,
      ] as CFDictionary)
  }
  // Clip only the connector. The canvas, grid and any shapes under it stay visible.
  public static func arrowClip(_ arrow: Element, gap: CGRect) -> CGPath {
    let path = CGMutablePath()
    let inverse = arrow.transform.inverted()
    path.addRect(arrow.padded.union(gap), transform: inverse)
    path.addRect(gap, transform: inverse)
    return path
  }

  public static func draw(_ scene: Scene, in ctx: CGContext, dark: Bool = false, hiding id: String? = nil) {
    ctx.setLineJoin(.round)
    ctx.setLineCap(.round)
    let clip = ctx.boundingBoxOfClipPath
    let layout = scene.layout
    for e in layout.elements where e.id != id && clip.intersects(e.padded) {
      ctx.saveGState()
      defer { ctx.restoreGState() }
      ctx.concatenate(e.transform)
      if e.kind == "arrow", let gap = layout.arrowGaps[e.id] {
        ctx.addPath(arrowClip(e, gap: gap))
        ctx.clip(using: .evenOdd)
      }
      let stroke = color(e.s("strokeColor", "#222222"), dark: dark)
      let fill = color(e.s("backgroundColor", "transparent"), dark: dark)
      let w = max(0.25, e.n("strokeWidth", 2))
      let b = e.localBounds
      ctx.setAlpha(max(0, min(1, e.n("opacity", 100) / 100)))
      ctx.setLineWidth(w)
      ctx.setStrokeColor(stroke)
      ctx.setFillColor(stroke)
      if e.kind == "text" {
        text(e, ctx, stroke)
        continue
      }
      if e.kind == "freedraw" {
        drawStroke(e, ctx)
        continue
      }
      if e.kind == "image", let url = scene.imageURL(e), var im = image(url) {
        if let crop = e.raw["crop"]?.fields, let width = crop["naturalWidth"]?.num,
          let height = crop["naturalHeight"]?.num, width > 0, height > 0
        {
          let sx = Double(im.width) / width
          let sy = Double(im.height) / height
          im =
            im.cropping(
              to: .init(
                x: (crop["x"]?.num ?? 0) * sx, y: (crop["y"]?.num ?? 0) * sy,
                width: (crop["width"]?.num ?? width) * sx,
                height: (crop["height"]?.num ?? height) * sy)) ?? im
        }
        let s = e.raw["scale"]?.items ?? []
        ctx.translateBy(x: b.midX, y: b.midY)
        ctx.scaleBy(x: s.first?.num ?? 1, y: -(s.last?.num ?? 1))
        ctx.draw(im, in: b.offsetBy(dx: -b.midX, dy: -b.midY))
        continue
      }
      if fill.alpha > 0 {
        ctx.saveGState()
        ctx.addPath(outline(e, rough: false))
        ctx.clip()
        if e.s("fillStyle") == "solid" {
          ctx.setFillColor(fill)
          ctx.fill(b)
        } else {
          ctx.setStrokeColor(fill)
          ctx.setLineWidth(w * 0.65)
          for pass in 0..<(e.s("fillStyle") == "cross-hatch" ? 2 : 1) {
            for x in stride(
              from: b.minX - b.height, through: b.maxX,
              by: max(6, w * 4, (b.width + b.height) / 2048))
            {
              ctx.move(to: .init(x: x, y: pass == 0 ? b.maxY : b.minY))
              ctx.addLine(to: .init(x: x + b.height, y: pass == 0 ? b.minY : b.maxY))
            }
            ctx.strokePath()
          }
        }
        ctx.restoreGState()
      }
      if e.s("strokeStyle") == "dashed" { ctx.setLineDash(phase: 0, lengths: [5 * w, 3 * w]) }
      if e.s("strokeStyle") == "dotted" { ctx.setLineDash(phase: 0, lengths: [0.1, 3 * w]) }
      ctx.addPath(outline(e, rough: true))
      ctx.strokePath()
    }
  }
  /// Sample only the pixel at the pointer tip. The same clipping, opacity,
  /// transforms and dark-mode colors apply as on the main canvas.
  public static func pointerColor(_ base: String, over scene: Scene, at point: CGPoint,
    zoom: CGFloat, dark: Bool) -> String
  {
    guard let ctx = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
      bytesPerRow: 4, space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
      let data = ctx.data, let rgb = color(base).components else { return base }
    ctx.setFillColor(color(scene.background, dark: dark))
    ctx.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
    ctx.translateBy(x: 0.5, y: 0.5)
    ctx.scaleBy(x: zoom, y: -zoom)
    ctx.translateBy(x: -point.x, y: -point.y)
    draw(scene, in: ctx, dark: dark)
    let pixel = data.assumingMemoryBound(to: UInt8.self)
    func luminance(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGFloat {
      func linear(_ v: CGFloat) -> CGFloat {
        v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
      }
      return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }
    let bg = luminance(CGFloat(pixel[0]) / 255, CGFloat(pixel[1]) / 255, CGFloat(pixel[2]) / 255)
    let fg = luminance(rgb[0], rgb[1], rgb[2])
    let contrast = (max(bg, fg) + 0.05) / (min(bg, fg) + 0.05)
    return contrast >= 3 ? base : bg > 0.179 ? "#000000" : "#ffffff"
  }

  public static func render(_ scene: Scene, size: CGSize, dark: Bool = false) -> CGImage? {
    guard size.width > 0, size.height > 0, max(size.width, size.height) <= 8192,
      let ctx = CGContext(
        data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
        bytesPerRow: 0, space: sRGB,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    ctx.translateBy(x: 0, y: size.height)
    ctx.scaleBy(x: 1, y: -1)
    ctx.setFillColor(color(scene.background, dark: dark))
    ctx.fill(CGRect(origin: .zero, size: size))
    ctx.concatenate(fit(scene, size, padding: size.width * 0.055))
    draw(scene, in: ctx, dark: dark)
    return ctx.makeImage()
  }
}
