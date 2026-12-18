import { openDB, type DBSchema } from "idb";
import { forgetChat } from "../agent";
import type { ExcalidrawElement } from "@excalidraw/excalidraw/element/types";
import type { BinaryFiles, AppState } from "@excalidraw/excalidraw/types";

export type Scene = {
  type: "excalidraw";
  version: number;
  source?: string;
  elements: readonly ExcalidrawElement[];
  appState: Partial<AppState>;
  files: BinaryFiles;
};
export type Project = {
  id: string;
  name: string;
  created: number;
  modified: number;
  visited?: number;
  edited?: number;
  trash?: number;
  labels: string[];
  rev: string;
  search: string;
  protected?: boolean;
  room?: string;
  source?: string;
  handle?: FileSystemFileHandle;
  hash?: string;
};
export type Label = { id: string; name: string };
export type Item = {
  id: string;
  project: string;
  time: number;
  action: string;
};
interface DB extends DBSchema {
  projects: { key: string; value: Project };
  scenes: { key: string; value: Scene };
  labels: { key: string; value: Label };
  activity: { key: string; value: Item };
  previews: { key: string; value: { rev: string; blob: Blob } };
}
let connection: ReturnType<typeof openDB<DB>> | undefined;
export function db() {
  return (connection ??= openDB<DB>("flowcydraw", 1, {
    upgrade(d) {
      d.createObjectStore("projects", { keyPath: "id" });
      d.createObjectStore("scenes");
      d.createObjectStore("labels", { keyPath: "id" });
      d.createObjectStore("activity", { keyPath: "id" });
      d.createObjectStore("previews");
    },
  }));
}
export const blank = (): Scene => ({
  type: "excalidraw",
  version: 2,
  elements: [],
  appState: { viewBackgroundColor: "#ffffff" },
  files: {},
});
export const id = () => crypto.randomUUID();
export function parse(value: string): Scene {
  if (value.length > 32 * 1024 * 1024)
    throw Error("This file is too large to preview safely.");
  const v = JSON.parse(value);
  if (
    v?.type !== "excalidraw" ||
    !Array.isArray(v.elements) ||
    v.elements.length > 30000 ||
    v.elements.some(
      (e: ExcalidrawElement) =>
        !e ||
        typeof e.type !== "string" ||
        ![e.x, e.y, e.width ?? 0, e.height ?? 0].every(
          (n) => Number.isFinite(n) && Math.abs(n) < 1e8,
        ),
    )
  )
    throw Error("Invalid Excalidraw file");
  return { ...blank(), ...v };
}
const supported = new Set([
  "line",
  "rectangle",
  "ellipse",
  "diamond",
  "arrow",
  "image",
  "text",
  "freedraw",
  "frame",
  "embeddable",
  "iframe",
  "magicframe",
  "draw",
]);
export function protectedScene(scene: Scene) {
  return (
    scene.version > 2 || scene.elements.some((e) => !supported.has(e.type))
  );
}
export const searchable = (s: Scene) =>
  s.elements
    .flatMap((e) => (e.type === "text" && !e.isDeleted ? [e.text] : []))
    .join(" ")
    .slice(0, 32768);
export function preserve(original: Scene, saved: Scene): Scene {
  const byID = new Map(original.elements.map((e) => [e.id, e]));
  return {
    ...original,
    ...saved,
    appState: { ...original.appState, ...saved.appState },
    files: { ...original.files, ...saved.files },
    elements: saved.elements.map((e) => ({ ...byID.get(e.id), ...e })),
  };
}
export async function metadata(
  p: Project,
  action: string,
  scene?: Scene,
  expected?: string,
) {
  const d = await db(),
    tx = d.transaction(
      ["projects", "scenes", "activity", "previews"],
      "readwrite",
    );
  const projects = tx.objectStore("projects"),
    current = await projects.get(p.id);
  if (
    (scene && (current?.room || p.room)) ||
    (expected !== undefined &&
      (!current || current.rev !== expected || current.trash))
  ) {
    tx.abort();
    await tx.done.catch(() => {});
    throw Error(
      "Another tab changed this drawing. Download a copy before reopening.",
    );
  }
  // A stale Projects tab must not undo a rename or remove a live link.
  if (current) p = { ...p, name: current.name };
  if (current?.room) p = { ...p, room: current.room, rev: current.rev };
  if (p.room) p = { ...p, search: "" };
  if (p.room && !current?.room) {
    // The existing project now opens the encrypted offline copy in the vault.
    await tx.objectStore("scenes").delete(p.id);
    await tx.objectStore("previews").delete(p.id);
  }
  if (scene) {
    if (current && expected)
      p = {
        ...current,
        modified: p.modified,
        edited: p.edited,
        rev: p.rev,
        hash: p.hash,
      };
    p.search = searchable(scene);
    p.protected = protectedScene(scene);
    await tx.objectStore("scenes").put(scene, p.id);
    await tx.objectStore("previews").delete(p.id);
  }
  await projects.put(p);
  await tx
    .objectStore("activity")
    .put({ id: id(), project: p.id, action, time: Date.now() });
  await tx.done;
  return p;
}
export async function renameProject(target: Project | { room: string }, name: string) {
  const d = await db();
  const tx = d.transaction(["projects", "activity"], "readwrite");
  const projects = tx.objectStore("projects");
  // A room opened from a link has no local project ID. Only update an
  // existing shortcut, never create a plaintext record for a guest.
  const current = "id" in target
    ? await projects.get(target.id)
    : (await projects.getAll()).find((p) => p.room === target.room);
  if ("id" in target && (!current || current.trash || current.room ||
      current.rev !== target.rev || current.name !== target.name)) {
    throw Error("Drawing changed. Try again.");
  }
  if (current && current.name !== name) {
    await projects.put({ ...current, name });
    await tx.objectStore("activity").put({
      id: id(), project: current.id, action: "Renamed", time: Date.now(),
    });
  }
  await tx.done;
}
export async function create(
  name: string,
  scene = blank(),
  label?: string,
  file?: File,
  handle?: FileSystemFileHandle,
) {
  const now = Date.now();
  return metadata(
    {
      name: name || "Untitled scene",
      id: id(),
      labels: label ? [label] : [],
      created: now,
      modified: file?.lastModified || now,
      rev: id(),
      search: "",
      source: file?.webkitRelativePath || file?.name,
      handle,
      hash: handle && file ? await fingerprint(file) : undefined,
    },
    file ? "Imported" : "Created",
    scene,
  );
}
export async function fingerprint(f: Blob) {
  return Array.from(
    new Uint8Array(
      await crypto.subtle.digest("SHA-256", await f.arrayBuffer()),
    ),
    (n) => n.toString(16).padStart(2, "0"),
  ).join("");
}
export async function readFile(f: File) {
  if (f.size > 32 * 1024 * 1024) throw Error(f.name + " exceeds 32 MB");
  return parse(await f.text());
}
export async function discard(p: Project) {
  const d = await db(),
    tx = d.transaction(
      ["projects", "scenes", "activity", "previews"],
      "readwrite",
    );
  for (const s of ["projects", "scenes", "previews"] as const)
    await tx.objectStore(s).delete(p.id);
  for (const a of await tx.objectStore("activity").getAll())
    if (a.project === p.id) await tx.objectStore("activity").delete(a.id);
  await tx.done;
  forgetChat(p.id);
}
export function download(name: string, s: Scene) {
  const url = URL.createObjectURL(
    new Blob([JSON.stringify(s, null, 2)], { type: "application/json" }),
  );
  const a = document.createElement("a");
  a.href = url;
  a.download = name + ".excalidraw";
  a.click();
  setTimeout(() => URL.revokeObjectURL(url), 5000);
}
export async function folderFiles(items: DataTransferItemList) {
  const out: File[] = [];
  async function walk(entry: FileSystemEntry) {
    if (entry.isFile) {
      if (entry.name.toLowerCase().endsWith(".excalidraw"))
        out.push(
          await new Promise<File>((ok, fail) =>
            (entry as FileSystemFileEntry).file(ok, fail),
          ),
        );
    } else {
      const reader = (entry as FileSystemDirectoryEntry).createReader();
      for (;;) {
        const list = await new Promise<FileSystemEntry[]>((ok, fail) =>
          reader.readEntries(ok, fail),
        );
        if (!list.length) break;
        for (const child of list) await walk(child);
      }
    }
  }
  const entries = Array.from(items, (i) => i.webkitGetAsEntry());
  for (const entry of entries) if (entry) await walk(entry);
  return out;
}
