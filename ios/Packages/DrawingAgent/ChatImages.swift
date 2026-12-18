import Foundation
import ImageIO
import RxAgentSDK
import UniformTypeIdentifiers

#if os(iOS)
  import PhotosUI
  import SwiftUI
#endif

/// Turns picked photos into chat attachments the canvas can show.
enum ChatImages {
  static let maximumBytes = 4 * 1024 * 1024
  private static let supported = ["image/png", "image/jpeg", "image/webp", "image/gif"]

  /// Keeps PNG, JPEG, GIF and WebP as they are and converts anything else, like HEIC, to JPEG.
  static func attachment(_ data: Data, label: String) -> AgentAttachment? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
      let type = CGImageSourceGetType(source)
    else { return nil }
    if let mime = UTType(type as String)?.preferredMIMEType, supported.contains(mime),
      data.count <= maximumBytes
    {
      return AgentAttachment(kind: .image(data, mimeType: mime), label: label)
    }
    guard
      let image = CGImageSourceCreateThumbnailAtIndex(
        source, 0,
        [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceCreateThumbnailWithTransform: true,
          kCGImageSourceThumbnailMaxPixelSize: 2048,
        ] as CFDictionary)
    else { return nil }
    let output = NSMutableData()
    guard
      let destination = CGImageDestinationCreateWithData(
        output, UTType.jpeg.identifier as CFString, 1, nil)
    else { return nil }
    CGImageDestinationAddImage(
      destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
    guard CGImageDestinationFinalize(destination), output.length <= maximumBytes else { return nil }
    return AgentAttachment(kind: .image(output as Data, mimeType: "image/jpeg"), label: label)
  }

  #if os(iOS)
    static func load(_ items: [PhotosPickerItem]) async -> [AgentAttachment] {
      var result = [AgentAttachment]()
      for (offset, item) in items.enumerated() {
        guard let data = try? await item.loadTransferable(type: Data.self),
          let image = attachment(data, label: String(localized: "Photo \(offset + 1)"))
        else { continue }
        result.append(image)
      }
      return result
    }
  #endif
}
