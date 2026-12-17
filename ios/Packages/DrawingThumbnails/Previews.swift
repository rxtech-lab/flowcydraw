import CoreGraphics
import DrawingCore
import DrawingDocuments
import DrawingRenderer
import Foundation

public actor Previews {
  public static let shared = Previews()
  private let cache = NSCache<NSString, CGImage>()
  public init() { cache.totalCostLimit = 48 * 1024 * 1024 }
  public func preview(url: URL, id: String, revision: String, dark: Bool, width: Int = 560) throws
    -> CGImage?
  {
    let key = "2/\(id)/\(revision)/\(dark)/\(width)" as NSString
    if let cached = cache.object(forKey: key) { return cached }
    let data = try Files.read(url)
    guard digest(data) == revision else { throw DrawingError.changed }
    let scene = try Scene(data: data)
    try Task.checkCancellation()
    guard !scene.visible.isEmpty,
      let image = Ink.render(scene, size: CGSize(width: width, height: width * 3 / 5), dark: dark)
    else { return nil }
    try Task.checkCancellation()
    cache.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
    return image
  }
  public func clear() { cache.removeAllObjects() }
}
