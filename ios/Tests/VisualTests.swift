#if os(macOS)
  import CoreGraphics
  import DrawingCore
  import DrawingRenderer
  import Foundation
  import ImageIO
  import Testing

  private struct VisualCase: Decodable {
    let name, fixture: String
    let scale, x, y, limit, blockLimit: Double
    let dark: Bool
    struct Label: Decodable {
      let id: String
      let x, y, width, height: Double
    }
    let labels: [Label]
  }

  private func bitmap(_ image: CGImage) throws -> CGContext {
    try #require(
      CGContext(
        data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
        bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
  }

  private func save(_ context: CGContext, to url: URL) throws {
    let image = try #require(context.makeImage())
    let destination = try #require(
      CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, nil)
    try #require(CGImageDestinationFinalize(destination))
  }

  // A single missing word can be lost in a whole-image average. Check local
  // contrast in the original label boxes, including text over hatched fills.
  private func contrast(_ pixels: UnsafePointer<UInt8>, width: Int, region: CGRect) -> Double {
    var sum = 0.0
    var squares = 0.0
    for y in Int(region.minY)..<Int(region.maxY) {
      for x in Int(region.minX)..<Int(region.maxX) {
        let i = (y * width + x) * 4
        let value = Double(pixels[i]) + Double(pixels[i + 1]) + Double(pixels[i + 2])
        sum += value
        squares += value * value
      }
    }
    let count = region.width * region.height
    let mean = sum / count
    return sqrt(max(0, squares / count - mean * mean))
  }

  private func compare(_ actual: CGContext, to reference: CGImage, item: VisualCase, diff: URL)
    throws
    -> (Double, Double)
  {
    let expected = try bitmap(reference)
    let bounds = CGRect(x: 0, y: 0, width: reference.width, height: reference.height)
    expected.draw(reference, in: bounds)
    let a = try #require(actual.data).assumingMemoryBound(to: UInt8.self)
    let b = try #require(expected.data).assumingMemoryBound(to: UInt8.self)
    for label in item.labels {
      let region = CGRect(
        x: label.x + item.x, y: label.y + item.y,
        width: label.width, height: label.height
      )
      .applying(CGAffineTransform(scaleX: item.scale, y: item.scale)).integral.intersection(bounds)
      try #require(!region.isEmpty)
      let original = contrast(b, width: reference.width, region: region)
      let native = contrast(a, width: reference.width, region: region)
      #expect(native >= original * 0.65, "\(item.name) label \(label.id) lost contrast")
    }
    let block = Int(8 * item.scale)
    let count = reference.width * reference.height
    var error = 0
    var blockError = 0
    // Also compare average colors in 8-point squares. A missing label can otherwise
    // score better than correctly drawn glyphs with a slightly different baseline.
    for y in stride(from: 0, to: reference.height, by: block) {
      for x in stride(from: 0, to: reference.width, by: block) {
        let w = min(block, reference.width - x)
        let h = min(block, reference.height - y)
        for channel in 0..<3 {
          var sum = 0
          for row in y..<(y + h) {
            var i = (row * reference.width + x) * 4 + channel
            for _ in 0..<w {
              let delta = Int(a[i]) - Int(b[i])
              sum += delta
              // Allow two levels of rounding per channel. Amplify differences in the PNG.
              error += max(0, abs(delta) - 2)
              b[i] = UInt8(clamping: abs(delta) * 4)
              i += 4
            }
          }
          blockError += max(0, abs(sum) - 2 * w * h)
        }
      }
    }
    try save(expected, to: diff)
    return (Double(error) / Double(count * 3), Double(blockError) / Double(count * 3))
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["FLOWCY_VISUAL"] != nil))
  func visualComparison() throws {
    let path = try #require(ProcessInfo.processInfo.environment["FLOWCY_VISUAL"])
    let folder = URL(fileURLWithPath: path)
    let shared = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().appending(path: "shared")
    let cases = try JSONDecoder().decode(
      [VisualCase].self, from: Data(contentsOf: folder.appending(path: "cases.json")))
    try #require(!cases.isEmpty)
    for item in cases {
      let scene = try Scene(
        data: Data(contentsOf: shared.appending(path: item.fixture + ".excalidraw")))
      let url = folder.appending(path: item.name + "-excalidraw.png")
      let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
      let reference = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
      let ctx = try bitmap(reference)
      ctx.setFillColor(Ink.color(scene.background, dark: item.dark))
      ctx.fill(CGRect(x: 0, y: 0, width: reference.width, height: reference.height))
      // Use the exporter's viewport. Fitting Swift's bounds separately can hide layout drift.
      ctx.translateBy(x: 0, y: CGFloat(reference.height))
      ctx.scaleBy(x: item.scale, y: -item.scale)
      ctx.translateBy(x: item.x, y: item.y)
      Ink.draw(scene, in: ctx, dark: item.dark)
      try save(ctx, to: folder.appending(path: item.name + "-swift.png"))
      let (error, blockError) = try compare(
        ctx, to: reference, item: item,
        diff: folder.appending(path: item.name + "-diff.png"))
      print(
        "\(item.name) RGB error \(String(format: "%.3f", error)) / \(item.limit), blocks \(String(format: "%.3f", blockError)) / \(item.blockLimit)"
      )
      #expect(blockError <= item.blockLimit, "\(item.name) — see \(path)")
      #expect(error <= item.limit, "\(item.name) — see \(path)")
    }
  }
#endif
