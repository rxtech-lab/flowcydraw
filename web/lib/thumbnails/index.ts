import { restoreElements, exportToCanvas } from "@excalidraw/excalidraw";
import { db, type Project } from "../projects";
import { localScene } from "../collaboration/storage";
let queue = Promise.resolve<void>(undefined);
export function preview(
  p: Project,
  signal: AbortSignal,
): Promise<Blob | undefined> {
  const job = queue.then(async () => {
    if (signal.aborted) return;
    const d = await db(),
      previous = await d.get("previews", p.id);
    if (previous?.rev === p.rev) return previous.blob;
    const scene = p.room
      ? await localScene(p.room)
      : await d.get("scenes", p.id);
    if (!scene || signal.aborted) return;
    const elements = restoreElements(scene.elements, null).filter(
      (e) => !e.isDeleted && e.type !== "iframe" && e.type !== "embeddable",
    );
    if (!elements.length) return;
    const files = Object.fromEntries(
      Object.entries(scene.files ?? {}).filter(
        ([, v]) =>
          /^data:image\/(png|jpeg|webp|gif);base64,/.test(v.dataURL) &&
          v.dataURL.length < 16000000,
      ),
    );
    const canvas = await exportToCanvas({
      elements,
      files,
      appState: {
        viewBackgroundColor: scene.appState?.viewBackgroundColor ?? "#fff",
        exportBackground: true,
      },
      maxWidthOrHeight: 620,
      exportPadding: 22,
    });
    const blob = await new Promise<Blob | null>((resolve) =>
      canvas.toBlob(resolve, "image/png"),
    );
    if (!blob || signal.aborted) return;
    // Never write shared content into the unauthenticated preview cache.
    if (p.room) return blob;
    const tx = d.transaction(["projects", "previews"], "readwrite");
    if ((await tx.objectStore("projects").get(p.id))?.rev !== p.rev) return;
    await tx.objectStore("previews").put({ rev: p.rev, blob }, p.id);
    await tx.done;
    return blob;
  });
  queue = job.then(
    () => {},
    () => {},
  );
  return job;
}
