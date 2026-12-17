import CoreGraphics
import DrawingCore
import DrawingDocuments
import DrawingRenderer
import Foundation
import Testing

@Test func excalidrawCanvasColors() throws {
  for (hex, expected) in [
    ("#ffffff", [18, 18, 18]), ("#1971c2", [87, 162, 232]), ("#a5d8ff", [21, 65, 99]),
    ("#2f9e44", [58, 153, 76]), ("#b2f2bb", [4, 59, 12]),
  ] {
    let color = Ink.color(hex, dark: true)
    #expect(color.colorSpace?.name == CGColorSpace.sRGB)
    let channels = try #require(color.components)
    for i in 0..<3 {
      #expect(abs(channels[i] * 255 - CGFloat(expected[i])) <= 1)
    }
  }
  let light = Ink.color("#2f9e44")
  #expect(light.colorSpace?.name == CGColorSpace.sRGB)
  #expect(light.components?.map { Int(($0 * 255).rounded()) } == [47, 158, 68, 255])
  #expect(Ink.color("transparent", dark: true).alpha == 0)
}

@Test func arrowLabelGap() throws {
  var arrow = Element(kind: "arrow", at: CGPoint(x: 50, y: 10), color: "#000000")
  arrow.points = [.zero, CGPoint(x: 0, y: 180)]
  arrow.raw["roughness"] = .number(0)
  var label = Element.label("sign in", at: CGPoint(x: 500, y: 500), width: 80)
  label.raw["containerId"] = .string(arrow.id)
  arrow.bind(to: label.id, type: "text")
  var scene = Scene()
  scene.elements = [arrow, label]
  let layout = scene.layout
  #expect(layout.elements[1].origin == CGPoint(x: 10, y: 86))
  #expect(layout.arrowGaps[arrow.id] == CGRect(x: 5, y: 81, width: 90, height: 38))
  #expect(scene.bounds.maxY < 500)

  // The five-point margin should expose the underlying red pixels.
  let ctx = try #require(
    CGContext(
      data: nil, width: 100, height: 200, bitsPerComponent: 8, bytesPerRow: 400,
      space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
  ctx.translateBy(x: 0, y: 200)
  ctx.scaleBy(x: 1, y: -1)
  ctx.setFillColor(Ink.color("#ff0000"))
  ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 200))
  Ink.draw(scene, in: ctx)
  let bytes = try #require(ctx.data).assumingMemoryBound(to: UInt8.self)
  #expect(bytes[400 * 78 + 4 * 50] == 0)
  #expect(bytes[400 * 83 + 4 * 50] == 255)
  #expect(bytes[400 * 116 + 4 * 50] == 255)
  #expect(bytes[400 * 121 + 4 * 50] == 0)
  let svg = String(decoding: try Files.export(scene, .svg), as: UTF8.self)
  #expect(svg.contains("clip-rule=\"evenodd\""))
  #expect(scene.elements[1] == label)

  scene.elements[0].points = [.zero, CGPoint(x: 40, y: 50), CGPoint(x: 0, y: 180)]
  #expect(scene.layout.elements[1].origin == CGPoint(x: 50, y: 46))
  scene.elements[1].raw["isDeleted"] = .flag(true)
  #expect(scene.layout.arrowGaps.isEmpty)
}
