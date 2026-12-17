import CoreGraphics
import DrawingCore
import DrawingRenderer
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum SVG {
  static func escaped(_ text: String) -> String {
    text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
      .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
  }
  static func paint(_ text: String) -> String {
    if text == "transparent" { return "none" }
    guard text.hasPrefix("#"), [4, 7, 9].contains(text.count),
      text.dropFirst().allSatisfy(\.isHexDigit)
    else { return "#243046" }
    return text
  }
  static func d(_ path: CGPath) -> String {
    var data = ""
    path.applyWithBlock { ref in
      let e = ref.pointee
      func point(_ i: Int) -> String { " \(e.points[i].x) \(e.points[i].y)" }
      switch e.type {
      case .moveToPoint: data += "M" + point(0)
      case .addLineToPoint: data += "L" + point(0)
      case .addQuadCurveToPoint: data += "Q" + point(0) + point(1)
      case .addCurveToPoint: data += "C" + point(0) + point(1) + point(2)
      case .closeSubpath: data += "Z"
      @unknown default: break
      }
    }
    return data
  }
  static func encode(_ scene: Scene) throws -> Data {
    let bounds = scene.bounds
    let box =
      bounds.isNull ? CGRect(x: 0, y: 0, width: 800, height: 600) : bounds.insetBy(dx: -18, dy: -18)
    var xml =
      "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"\(box.minX) \(box.minY) \(box.width) \(box.height)\" stroke-linecap=\"round\" stroke-linejoin=\"round\">"
    xml +=
      "<rect x=\"\(box.minX)\" y=\"\(box.minY)\" width=\"100%\" height=\"100%\" fill=\"\(paint(scene.background))\"/>"
    let layout = scene.layout
    for (index, e) in layout.elements.enumerated() {
      let t = e.transform
      let b = e.localBounds
      let c = paint(e.s("strokeColor", "#242424"))
      let fill = paint(e.s("backgroundColor", "transparent"))
      let w = e.n("strokeWidth", 2)
      xml +=
        "<g transform=\"matrix(\(t.a) \(t.b) \(t.c) \(t.d) \(t.tx) \(t.ty))\" opacity=\"\(e.n("opacity",100)/100)\">"
      let gap = e.kind == "arrow" ? layout.arrowGaps[e.id] : nil
      if let gap {
        let path = d(Ink.arrowClip(e, gap: gap))
        xml += """
          <clipPath id="gap\(index)"><path clip-rule="evenodd" d="\(path)"/></clipPath>
          <g clip-path="url(#gap\(index))">
          """
      }
      if e.kind == "text" {
        let size = e.n("fontSize", 20)
        let align = e.s("textAlign")
        let x = align == "center" ? b.width / 2 : align == "right" ? b.width : 0
        let anchor = align == "center" ? "middle" : align == "right" ? "end" : "start"
        for (i, line) in e.s("text").components(separatedBy: "\n").enumerated() {
          let y = size * (1 + Double(i) * e.n("lineHeight", 1.25))
          xml +=
            "<text x=\"\(x)\" y=\"\(y)\" font-family=\"\(escaped(Ink.family(e))), sans-serif\" font-size=\"\(size)\" text-anchor=\"\(anchor)\" fill=\"\(c)\">\(escaped(line))</text>"
        }
      } else if e.kind == "image", let data = scene.imageURL(e),
        ["png", "jpeg", "gif", "webp"].contains(where: {
          data.hasPrefix("data:image/\($0);base64,")
        })
      {
        xml += "<image width=\"\(b.width)\" height=\"\(b.height)\" href=\"\(escaped(data))\"/>"
      } else {
        if fill != "none" {
          let style = e.s("fillStyle")
          if style != "solid" {
            xml +=
              "<pattern id=\"h\(index)\" width=\"8\" height=\"8\" patternUnits=\"userSpaceOnUse\"><path d=\"M0 8 L8 0\(style=="cross-hatch" ? " M0 0 L8 8":"")\" stroke=\"\(fill)\" stroke-width=\"\(w*0.65)\"/></pattern>"
          }
          let paint = style == "solid" ? fill : "url(#h\(index))"
          xml += "<path fill=\"\(paint)\" d=\"\(d(Ink.outline(e,rough:false)))\"/>"
        }
        let pattern =
          e.s("strokeStyle") == "dashed"
          ? "\(5*w) \(3*w)" : e.s("strokeStyle") == "dotted" ? "0.1 \(3*w)" : "none"
        xml +=
          "<path d=\"\(d(Ink.outline(e,rough:e.kind != "freedraw")))\" stroke=\"\(c)\" stroke-width=\"\(w)\" stroke-dasharray=\"\(pattern)\" fill=\"none\"/>"
      }
      if gap != nil { xml += "</g>" }
      xml += "</g>"
    }
    return Data((xml + "</svg>").utf8)
  }
}
