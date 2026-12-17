import DrawingCore
import DrawingDocuments
import DrawingRenderer
import QuickLookThumbnailing

final class Thumbnail: QLThumbnailProvider {
  override func provideThumbnail(
    for request: QLFileThumbnailRequest, _ handler: @escaping (QLThumbnailReply?, Error?) -> Void
  ) {
    do {
      let scene = try Scene(data: Files.bounded(request.fileURL))
      let size = request.maximumSize
      let reply = QLThumbnailReply(
        contextSize: size,
        drawing: { ctx in
          ctx.translateBy(x: 0, y: size.height)
          ctx.scaleBy(x: 1, y: -1)
          ctx.setFillColor(Ink.color(scene.background))
          ctx.fill(CGRect(origin: .zero, size: size))
          ctx.concatenate(Ink.fit(scene, size))
          Ink.draw(scene, in: ctx)
          return true
        })
      handler(reply, nil)
    } catch { handler(nil, error) }
  }
}
