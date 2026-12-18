import {
  convertToExcalidrawElements,
  exportToBlob,
  exportToSvg,
  newElementWith,
  restoreElements,
} from "@excalidraw/excalidraw";
import type {
  BinaryFileData,
  DataURL,
  ExcalidrawImperativeAPI as API,
} from "@excalidraw/excalidraw/types";
import type {
  ExcalidrawArrowElement,
  ExcalidrawElement,
  ExcalidrawLinearElement,
  ExcalidrawTextElement,
  FileId,
} from "@excalidraw/excalidraw/element/types";
import type { Edit, Link, SelectionChanges, ShapeSpec, TextSpec } from "./chat";
import { edge } from "../connector";
import { id } from "../projects";
import type { Style } from "../styles";
import { localFont } from "../styleElements";

export type AttachedImage = {
  id: string;
  name: string;
  mimeType: "image/png" | "image/jpeg" | "image/webp" | "image/gif";
  dataURL: string;
  width: number;
  height: number;
};

export function selectedKinds(editor: API, ids: Set<string>): string[] {
  return editor
    .getSceneElements()
    .filter((e) => {
      if (!ids.has(e.id)) return false;
      const container = "containerId" in e ? e.containerId : null;
      return !container || !ids.has(container);
    })
    .map((e) => e.type);
}

function nextSlot(editor: API) {
  const live = editor.getSceneElements();
  if (!live.length) return { x: 100, y: 120 };
  const minX = live.reduce((n, e) => Math.min(n, e.x), Infinity);
  const maxY = live.reduce((n, e) => Math.max(n, e.y + e.height), -Infinity);
  return { x: Number.isFinite(minX) ? minX : 100, y: maxY + 60 };
}

export function addTextElement(editor: API, spec: TextSpec, style?: Style) {
  const origin = nextSlot(editor);
  const app = editor.getAppState();
  const added = convertToExcalidrawElements([
    {
      type: "text",
      x: origin.x,
      y: origin.y,
      text: spec.text,
      strokeColor:
        spec.color ??
        style?.textColor ??
        app.currentItemStrokeColor ??
        "#1e1e1e",
      fontSize:
        spec.fontSize ?? style?.fontSize ?? app.currentItemFontSize ?? 20,
      fontFamily:
        spec.fontFamily ??
        (style ? localFont(style.fontName, style.fontFamily) : undefined) ??
        app.currentItemFontFamily ??
        5,
    },
  ]);
  return {
    added,
    elements: [...editor.getSceneElementsIncludingDeleted(), ...added],
  };
}

export function addShapeElement(editor: API, spec: ShapeSpec, style?: Style) {
  const origin = nextSlot(editor);
  const app = editor.getAppState();
  const strokeColor =
    spec.strokeColor ??
    style?.strokeColor ??
    app.currentItemStrokeColor ??
    "#1e1e1e";
  const backgroundColor =
    spec.backgroundColor ??
    style?.backgroundColor ??
    app.currentItemBackgroundColor ??
    "transparent";
  const strokeWidth =
    spec.strokeWidth ?? style?.strokeWidth ?? app.currentItemStrokeWidth ?? 2;
  const strokeStyle =
    spec.strokeStyle ??
    style?.strokeStyle ??
    app.currentItemStrokeStyle ??
    "solid";
  const roughness = style?.roughness ?? app.currentItemRoughness ?? 1;

  if (spec.shape === "line" || spec.shape === "arrow") {
    const w = spec.width ?? 200;
    const h = spec.height ?? 0;
    const dx = w === 0 && h === 0 ? 200 : w;
    const added = convertToExcalidrawElements([
      {
        type: spec.shape,
        x: origin.x,
        y: origin.y,
        points: [
          [0, 0],
          [dx, h],
        ] as [number, number][],
        strokeColor,
        strokeWidth,
        strokeStyle,
        roughness,
      },
    ]);
    return {
      added,
      elements: [...editor.getSceneElementsIncludingDeleted(), ...added],
    };
  }

  const defaults =
    spec.shape === "circle"
      ? { width: 140, height: 140 }
      : spec.shape === "diamond"
        ? { width: 180, height: 140 }
        : spec.shape === "ellipse"
          ? { width: 180, height: 120 }
          : { width: 200, height: 100 };
  let width = spec.width ?? defaults.width;
  let height = spec.height ?? defaults.height;
  if (spec.shape === "circle") {
    const side = spec.width ?? spec.height ?? defaults.width;
    width = side;
    height = side;
  }
  const type = spec.shape === "circle" ? "ellipse" : spec.shape;
  const fillStyle =
    spec.backgroundColor && spec.backgroundColor !== "transparent"
      ? "solid"
      : (style?.fillStyle ?? app.currentItemFillStyle ?? "solid");

  const added = convertToExcalidrawElements([
    {
      type,
      x: origin.x,
      y: origin.y,
      width,
      height,
      strokeColor,
      backgroundColor,
      fillStyle,
      strokeWidth,
      strokeStyle,
      roughness,
      ...(style && { roundness: style.rounded ? { type: 3 as const } : null }),
      ...(spec.label
        ? {
            label: {
              text: spec.label,
              ...(style && {
                strokeColor: style.textColor,
                fontFamily: localFont(style.fontName, style.fontFamily),
                fontSize: style.fontSize,
              }),
            },
          }
        : {}),
    },
  ]);
  return {
    added,
    elements: [...editor.getSceneElementsIncludingDeleted(), ...added],
  };
}

export function updateSelectedElements(
  editor: API,
  selected: Set<string>,
  c: SelectionChanges,
) {
  const elements = editor.getSceneElementsIncludingDeleted();
  const expanded = new Set(selected);
  for (const e of elements) {
    if (e.isDeleted || e.type !== "text") continue;
    if (e.containerId && selected.has(e.containerId)) expanded.add(e.id);
  }
  const targets = elements.filter(
    (e) => !e.isDeleted && !e.locked && expanded.has(e.id),
  );
  if (!targets.length)
    throw Error("Select the elements to change and try again.");

  const shapes = new Set(["rectangle", "ellipse", "diamond"]);
  const linear = new Set(["line", "arrow", "freedraw"]);
  const changes = new Map<string, ExcalidrawElement>();
  let needsRefresh = false;

  for (const e of targets) {
    if (e.type === "text") {
      const free = !e.containerId;
      const patch: Record<string, unknown> = {};
      const color = c.textColor ?? (free ? c.strokeColor : undefined);
      if (color) patch.strokeColor = color;
      let size = c.fontSize ?? e.fontSize;
      if (c.scale !== undefined) {
        size = Math.min(96, Math.max(8, Math.round(size * c.scale)));
      }
      if (size !== e.fontSize) {
        patch.fontSize = size;
        needsRefresh = true;
      }
      if (c.fontFamily !== undefined && c.fontFamily !== e.fontFamily) {
        patch.fontFamily = c.fontFamily;
        needsRefresh = true;
      }
      if (Object.keys(patch).length) {
        changes.set(e.id, newElementWith(e, patch));
      }
      continue;
    }

    const patch: Record<string, unknown> = {};
    if (e.type !== "image") {
      if (c.strokeColor) patch.strokeColor = c.strokeColor;
      if (c.strokeWidth !== undefined) patch.strokeWidth = c.strokeWidth;
      if (c.strokeStyle) patch.strokeStyle = c.strokeStyle;
    }
    if (shapes.has(e.type) && c.backgroundColor) {
      patch.backgroundColor = c.backgroundColor;
      if (c.backgroundColor !== "transparent" && !e.fillStyle) {
        patch.fillStyle = "solid";
      }
    }
    const scale = c.scale ?? 1;
    const resize =
      c.width !== undefined || c.height !== undefined || scale !== 1;
    if (resize) {
      const cx = e.x + e.width / 2;
      const cy = e.y + e.height / 2;
      if (linear.has(e.type) && "points" in e) {
        const pts = (e as ExcalidrawLinearElement).points;
        const sx =
          (c.width !== undefined ? c.width / Math.max(1, e.width) : 1) * scale;
        const sy =
          (c.height !== undefined ? c.height / Math.max(1, e.height) : 1) *
          scale;
        const nextPts = pts.map(
          ([px, py]) => [px * sx, py * sy] as readonly [number, number],
        );
        const xs = nextPts.map(([px]) => px);
        const ys = nextPts.map(([, py]) => py);
        const minX = Math.min(...xs);
        const maxX = Math.max(...xs);
        const minY = Math.min(...ys);
        const maxY = Math.max(...ys);
        const w = maxX - minX;
        const h = maxY - minY;
        const shifted = nextPts.map(
          ([px, py]) => [px - minX, py - minY] as readonly [number, number],
        );
        patch.points = shifted;
        patch.x = cx - w / 2;
        patch.y = cy - h / 2;
        patch.width = w;
        patch.height = h;
      } else {
        const nextW = Math.max(4, (c.width ?? e.width) * scale);
        const nextH = Math.max(4, (c.height ?? e.height) * scale);
        patch.width = nextW;
        patch.height = nextH;
        patch.x = cx - nextW / 2;
        patch.y = cy - nextH / 2;
        if (e.boundElements?.some((b) => b.type === "text")) {
          needsRefresh = true;
        }
      }
    }
    if (Object.keys(patch).length) {
      changes.set(e.id, newElementWith(e, patch));
    }
  }

  const updated = elements.map((e) => changes.get(e.id) ?? e);
  if (needsRefresh) {
    const restored = restoreElements(updated, null, {
      repairBindings: true,
      refreshDimensions: true,
    });
    for (const e of restored) {
      if (e.type !== "text") continue;
      const prev = changes.get(e.id) ?? elements.find((el) => el.id === e.id);
      if (
        prev?.type === "text" &&
        (changes.has(e.id) || (e.containerId && changes.has(e.containerId)))
      ) {
        const { x, y, width, height, text } = e;
        changes.set(e.id, { ...prev, x, y, width, height, text });
      }
    }
  }
  return {
    count: changes.size,
    elements: elements.map((e) => changes.get(e.id) ?? e),
  };
}

export function addImageElement(
  editor: API,
  image: AttachedImage,
  requestedWidth?: number,
) {
  const origin = nextSlot(editor);
  const fileId = id() as FileId;
  const width = Math.min(requestedWidth ?? Math.min(image.width, 480), 2000);
  const height = Math.max(
    10,
    Math.round((width * image.height) / Math.max(1, image.width)),
  );
  const file: BinaryFileData = {
    id: fileId,
    dataURL: image.dataURL as DataURL,
    mimeType: image.mimeType,
    created: Date.now(),
  };
  editor.addFiles([file]);
  const added = convertToExcalidrawElements([
    {
      type: "image",
      x: origin.x,
      y: origin.y,
      width,
      height,
      fileId,
      status: "saved",
      scale: [1, 1],
      crop: null,
      strokeColor: "transparent",
    },
  ]);
  return {
    added,
    elements: [...editor.getSceneElementsIncludingDeleted(), ...added],
  };
}

export function editableLabels(editor: API, ids: Set<string>) {
  const elements = editor.getSceneElements();
  const locked = new Set(elements.filter((e) => e.locked).map((e) => e.id));
  return elements
    .filter(
      (e): e is typeof e & ExcalidrawTextElement =>
        e.type === "text" &&
        !e.locked &&
        !(e.containerId && locked.has(e.containerId)) &&
        (ids.has(e.id) || !!(e.containerId && ids.has(e.containerId))),
    )
    .sort(readingOrder);
}

export function editGraph(
  editor: API,
  targets: ExcalidrawTextElement[],
  edits: Edit[],
) {
  const elements = editor.getSceneElementsIncludingDeleted();
  const changes = new Map<string, ExcalidrawElement>();
  for (const edit of edits) {
    const text = targets[edit.index - 1];
    if (!text)
      throw Error("Select the labeled shapes you want to edit and try again.");
    if (edit.backgroundColor) {
      const box = elements.find(
        (e) => e.id === text.containerId && !e.isDeleted,
      );
      if (
        !box ||
        !["rectangle", "ellipse", "diamond"].includes(box.type) ||
        box.strokeColor === "transparent"
      )
        throw Error(
          "Choose a labeled rectangle, ellipse or diamond to change its fill.",
        );
      changes.set(
        box.id,
        newElementWith(box, { backgroundColor: edit.backgroundColor }),
      );
    }
    if (edit.label || edit.textColor) {
      const next = newElementWith(text, {
        ...(edit.label && { text: edit.label, originalText: edit.label }),
        ...(edit.textColor && { strokeColor: edit.textColor }),
      });
      changes.set(text.id, next);
    }
  }
  // Let Excalidraw wrap and measure text against the original containers.
  // Keep unrelated elements, bindings and custom metadata untouched.
  const updated = elements.map((e) => changes.get(e.id) ?? e);
  if (edits.some((edit) => edit.label)) {
    for (const e of restoreElements(updated, null, {
      repairBindings: true,
      refreshDimensions: true,
    })) {
      const next = changes.get(e.id);
      if (next?.type === "text" && e.type === "text") {
        const { x, y, width, height, text } = e;
        changes.set(e.id, { ...next, x, y, width, height, text });
      }
    }
  }
  return elements.map((e) => changes.get(e.id) ?? e);
}

type Line = {
  strokeColor?: string;
  strokeStyle?: "solid" | "dashed" | "dotted";
  strokeWidth?: number;
  roughness?: number;
};
const normal = (s: string) => s.replace(/\s+/g, " ").trim().toLowerCase();
const GAP = 8;

function readingOrder(a: ExcalidrawElement, b: ExcalidrawElement) {
  return (
    a.x + a.width / 2 - (b.x + b.width / 2) ||
    a.y + a.height / 2 - (b.y + b.height / 2)
  );
}

// Draw bound arrows between existing shapes. Shapes are resolved locally from
// label text (or the selection), so the model never needs to see the canvas.
export function connectShapes(
  editor: API,
  target: "selection" | "labels" | "all",
  links: Link[],
  selected: Set<string>,
  line?: Line,
) {
  const elements = editor.getSceneElementsIncludingDeleted();
  const live = new Map(
    elements.filter((e) => !e.isDeleted).map((e) => [e.id, e] as const),
  );
  const nodes = [...live.values()].filter(
    (e) =>
      !e.locked &&
      e.width > 0 &&
      e.height > 0 &&
      (["rectangle", "ellipse", "diamond"].includes(e.type) ||
        (e.type === "text" && !e.containerId)),
  );
  const nodeIds = new Set(nodes.map((e) => e.id));
  const chosen = new Set(selected);
  const labels = new Map<string, Set<string>>();
  for (const text of live.values()) {
    if (text.type !== "text" || text.locked) continue;
    const id = text.containerId || text.id;
    if (!nodeIds.has(id)) continue;
    if (selected.has(text.id)) chosen.add(id);
    const key = normal(text.originalText ?? text.text);
    const matches = labels.get(key) ?? new Set<string>();
    matches.add(id);
    labels.set(key, matches);
  }
  const pairs: [ExcalidrawElement, ExcalidrawElement][] = [];
  if (target !== "labels") {
    const shapes = nodes
      .filter((e) => target === "all" || chosen.has(e.id))
      .sort(readingOrder);
    if (shapes.length < 2)
      throw Error(
        target === "all"
          ? "Add at least two unlocked shapes or text elements to connect."
          : "Select at least two unlocked shapes or text elements to connect.",
      );
    for (let i = 1; i < shapes.length; i++)
      pairs.push([shapes[i - 1], shapes[i]]);
  } else {
    const find = (label: string, all = false) => {
      let found = [...(labels.get(normal(label)) ?? [])];
      if (!all && found.length > 1) {
        const narrowed = found.filter((id) => chosen.has(id));
        if (narrowed.length) found = narrowed;
      }
      if (!found.length)
        throw Error(
          "Could not find the shapes to connect. Select them and try again.",
        );
      if (!all && found.length > 1)
        throw Error(
          "Several shapes share that label. If the user requested every match, retry with allFrom or allTo. Otherwise ask which nodes to connect.",
        );
      return found.map((id) => live.get(id)!);
    };
    for (const link of links) {
      const sources = find(link.from, link.allFrom);
      const destinations = find(link.to, link.allTo);
      if (pairs.length + sources.length * destinations.length > 1000)
        throw Error("Too many connections. Choose fewer nodes.");
      for (const a of sources) for (const b of destinations) pairs.push([a, b]);
    }
  }

  const changes = new Map<string, ExcalidrawElement>();
  const arrows: ExcalidrawElement[] = [];
  const linked = new Set(
    elements
      .filter((e) => e.type === "arrow" && !e.isDeleted)
      .map(
        (e) =>
          (e as ExcalidrawArrowElement).startBinding?.elementId +
          ">" +
          (e as ExcalidrawArrowElement).endBinding?.elementId,
      ),
  );
  for (const [a, b] of pairs) {
    if (a.id === b.id || linked.has(a.id + ">" + b.id)) continue;
    linked.add(a.id + ">" + b.id);
    const dx = b.x + b.width / 2 - (a.x + a.width / 2),
      dy = b.y + b.height / 2 - (a.y + a.height / 2);
    if (!dx && !dy)
      throw Error("Move overlapping nodes apart before connecting them.");
    const [sx, sy] = edge(a, dx, dy, GAP),
      [ex, ey] = edge(b, -dx, -dy, GAP);
    const [arrow] = convertToExcalidrawElements([
      {
        ...line,
        type: "arrow",
        x: sx,
        y: sy,
        points: [
          [0, 0],
          [ex - sx, ey - sy],
        ] as [number, number][],
      },
    ]);
    arrows.push({
      ...arrow,
      startBinding: { elementId: a.id, focus: 0, gap: GAP },
      endBinding: { elementId: b.id, focus: 0, gap: GAP },
    } as ExcalidrawElement);
    for (const shape of [a, b]) {
      const current = changes.get(shape.id) ?? shape;
      changes.set(
        shape.id,
        newElementWith(current, {
          boundElements: [
            ...(current.boundElements ?? []),
            { id: arrow.id, type: "arrow" },
          ],
        }),
      );
    }
  }
  return {
    count: arrows.length,
    elements: [...elements.map((e) => changes.get(e.id) ?? e), ...arrows],
  };
}

export async function exportImage(
  editor: API,
  name: string,
  format: "png" | "svg" | "pdf",
  signal: AbortSignal,
) {
  const options = {
    elements: editor.getSceneElements(),
    files: editor.getFiles(),
    appState: { ...editor.getAppState(), exportEmbedScene: false },
  };
  if (!options.elements.length)
    throw Error("Add something to the drawing before exporting it.");
  let file =
    format !== "svg"
      ? await exportToBlob({ ...options, mimeType: "image/png" })
      : new Blob([(await exportToSvg(options)).outerHTML], {
          type: "image/svg+xml",
        });
  signal.throwIfAborted();
  if (format === "pdf") {
    const { PDFDocument } = await import("pdf-lib");
    const pdf = await PDFDocument.create();
    const image = await pdf.embedPng(await file.arrayBuffer());
    const { width, height } = image.scaleToFit(14400, 14400);
    const page = pdf.addPage([
      Math.min(width, image.width),
      Math.min(height, image.height),
    ]);
    page.drawImage(image, page.getSize());
    file = new Blob([new Uint8Array(await pdf.save())], {
      type: "application/pdf",
    });
    signal.throwIfAborted();
  }
  const link = document.createElement("a");
  const url = URL.createObjectURL(file);
  link.href = url;
  link.download = name + "." + format;
  link.click();
  setTimeout(() => URL.revokeObjectURL(url), 5000);
}
