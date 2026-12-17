import CoreGraphics
import DrawingCore
import DrawingRenderer
import Foundation
import ImageIO
import UniformTypeIdentifiers

extension UTType {
  public static let excalidraw = UTType(importedAs: "com.excalidraw.scene", conformingTo: .json)
}
public enum Files {
  public static func read(_ url: URL) throws -> Data {
    var error: NSError?
    var result: Result<Data, Error> = .failure(DrawingError.permission)
    NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { u in
      result = Result { try bounded(u) }
    }
    if let error { throw error }
    return try result.get()
  }
  public static func bounded(_ url: URL) throws -> Data {
    let size = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
    guard size.isRegularFile == true, (size.fileSize ?? Int.max) <= Scene.maxBytes else {
      throw DrawingError.large
    }
    let f = try FileHandle(forReadingFrom: url)
    defer { try? f.close() }
    let data = try f.read(upToCount: Scene.maxBytes + 1) ?? Data()
    guard data.count <= Scene.maxBytes else { throw DrawingError.large }
    return data
  }
  public static func save(_ scene: Scene, to url: URL, expected: String) throws -> Data {
    let data = try scene.data()
    var error: NSError?
    var result: Result<Void, Error> = .failure(DrawingError.permission)
    NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &error) { u in
      result = Result {
        guard try digest(bounded(u)) == expected else { throw DrawingError.changed }
        try data.write(to: u, options: .atomic)
      }
    }
    if let error { throw error }
    try result.get()
    return data
  }
  public enum Format: String, CaseIterable, Sendable { case excalidraw, png, pdf, svg }
  public static func export(_ scene: Scene, _ format: Format) throws -> Data {
    if format == .excalidraw { return try scene.data() }
    if format == .svg { return try SVG.encode(scene) }
    let b = scene.bounds
    let z = min(2, 4096 / max(1, max(b.width, b.height)))
    let size =
      b.isNull
      ? CGSize(width: 1200, height: 800)
      : CGSize(width: ceil(b.width * z + 80), height: ceil(b.height * z + 80))
    let bytes = NSMutableData()
    if format == .pdf {
      var rect = CGRect(origin: .zero, size: size)
      guard let sink = CGDataConsumer(data: bytes),
        let ctx = CGContext(consumer: sink, mediaBox: &rect, nil)
      else { throw DrawingError.invalid }
      ctx.beginPDFPage(nil)
      ctx.translateBy(x: 0, y: size.height)
      ctx.scaleBy(x: 1, y: -1)
      ctx.setFillColor(Ink.color(scene.background))
      ctx.fill(rect)
      ctx.concatenate(Ink.fit(scene, size, padding: 40))
      Ink.draw(scene, in: ctx)
      ctx.endPDFPage()
      ctx.closePDF()
    } else {
      guard let im = Ink.render(scene, size: size),
        let dest = CGImageDestinationCreateWithData(
          bytes, UTType.png.identifier as CFString, 1, nil)
      else { throw DrawingError.invalid }
      CGImageDestinationAddImage(dest, im, nil)
      guard CGImageDestinationFinalize(dest) else { throw DrawingError.invalid }
    }
    return bytes as Data
  }
}

public struct DrawingLibrary: Codable, Sendable {
  public var type: String
  public var version: Int
  public var libraryItems: [Value]
  public init(data: Data) throws {
    guard data.count <= Scene.maxBytes else { throw DrawingError.large }
    self = try JSONDecoder().decode(Self.self, from: data)
    guard type == "excalidrawlib", version <= 2 else { throw DrawingError.invalid }
  }
  public func data() throws -> Data { try JSONEncoder().encode(self) }
}

extension UTType {
  public static let excalidrawLibrary = UTType(
    importedAs: "com.excalidraw.library", conformingTo: .json)
}
extension DrawingLibrary {
  public init(elements: [Element]) throws {
    guard !elements.isEmpty else { throw DrawingError.invalid }
    type = "excalidrawlib"
    version = 2
    libraryItems = [
      .object([
        "id": .string(UUID().uuidString), "status": .string("unpublished"),
        "created": .number(Date().timeIntervalSince1970 * 1000),
        "elements": .array(elements.map { .object($0.raw) }),
      ])
    ]
  }
  public func scenes() throws -> [Scene] {
    try libraryItems.compactMap { item in
      guard let elements = item.fields["elements"] else { return nil }
      let data = try JSONEncoder().encode(
        Value.object(["type": .string("excalidraw"), "version": .number(2), "elements": elements]))
      let scene = try Scene(data: data)
      guard !scene.protectedFile else { throw DrawingError.protectedFile }
      return scene
    }
  }
}

extension Files {
  public static func insertImage(_ data: Data, at point: CGPoint, into scene: inout Scene) throws {
    guard data.count <= 12 * 1024 * 1024,
      let src = CGImageSourceCreateWithData(data as CFData, nil),
      let uti = CGImageSourceGetType(src), let type = UTType(uti as String),
      [UTType.png, .jpeg, .webP].contains(type), let mime = type.preferredMIMEType,
      let info = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
      let w = info[kCGImagePropertyPixelWidth] as? Double,
      let h = info[kCGImagePropertyPixelHeight] as? Double, w > 0, h > 0, w * h < 64_000_000
    else { throw DrawingError.invalid }
    let ratio = min(1, 400 / max(w, h))
    let id = digest(data)
    var image = Element(kind: "image", at: point, size: .init(width: w * ratio, height: h * ratio))
    image.raw["fileId"] = .string(id)
    image.raw["status"] = .string("saved")
    image.raw["scale"] = .array([.number(1), .number(1)])
    image.raw["crop"] = .null
    var files = scene.meta["files"]?.fields ?? [:]
    files[id] = .object([
      "id": .string(id), "mimeType": .string(mime),
      "dataURL": .string("data:" + mime + ";base64," + data.base64EncodedString()),
      "created": .number(Date().timeIntervalSince1970 * 1000),
    ])
    var copy = scene
    copy.meta["files"] = .object(files)
    copy.elements.append(image)
    _ = try copy.data()
    scene = copy
  }
}
