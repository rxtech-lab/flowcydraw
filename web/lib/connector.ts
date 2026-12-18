import {
  newElementWith,
  CaptureUpdateAction,
  viewportCoordsToSceneCoords,
} from "@excalidraw/excalidraw";
import type {
  ExcalidrawImperativeAPI as API,
  PointerDownState,
} from "@excalidraw/excalidraw/types";
import type {
  ExcalidrawElement,
  ExcalidrawBindableElement,
  NonDeleted,
  ExcalidrawArrowElement,
} from "@excalidraw/excalidraw/element/types";

type Point = { x: number; y: number };

// Distance along a ray to a rotated node outline. The input vector is in scene coordinates.
function radius(e: ExcalidrawElement, dx: number, dy: number) {
  const cos = Math.cos(e.angle),
    sin = Math.sin(e.angle);
  const x = Math.abs(dx * cos + dy * sin) / (e.width / 2);
  const y = Math.abs(dy * cos - dx * sin) / (e.height / 2);
  if (e.type === "ellipse") return Math.hypot(x, y);
  if (e.type === "diamond") return x + y;
  return Math.max(x, y);
}

export function edge(
  e: ExcalidrawElement,
  dx: number,
  dy: number,
  gap: number,
) {
  const factor = 1 / radius(e, dx, dy) + gap / Math.hypot(dx, dy);
  return [
    e.x + e.width / 2 + dx * factor,
    e.y + e.height / 2 + dy * factor,
  ] as const;
}

// Use the perpendicular distance to the contour, including on long thin
// shapes. A ray from the center can miss a nearby edge by a large margin.
let context: CanvasRenderingContext2D | null;
function outlineBinding(
  nodes: readonly ExcalidrawElement[],
  point: Point,
  other: Point,
  tolerance: number,
) {
  const ctx = (context ??= document.createElement("canvas").getContext("2d"));
  if (!ctx) return;
  for (let i = nodes.length - 1; i >= 0; i--) {
    const node = nodes[i];
    if (
      node.isDeleted ||
      node.locked ||
      node.opacity === 0 ||
      node.width <= 0 ||
      node.height <= 0 ||
      !(
        node.type === "rectangle" ||
        node.type === "diamond" ||
        node.type === "ellipse" ||
        (node.type === "text" && !node.containerId && node.text)
      )
    )
      continue;
    const w = node.width / 2,
      h = node.height / 2;
    const cos = Math.cos(node.angle),
      sin = Math.sin(node.angle);
    const px = point.x - node.x - w,
      py = point.y - node.y - h;
    const x = px * cos + py * sin,
      y = py * cos - px * sin;
    if (Math.abs(x) > w + tolerance || Math.abs(y) > h + tolerance) continue;
    const path = new Path2D();
    if (node.type === "ellipse") path.ellipse(0, 0, w, h, 0, 0, 2 * Math.PI);
    else if (node.type === "diamond") {
      path.moveTo(0, -h);
      path.lineTo(w, 0);
      path.lineTo(0, h);
      path.lineTo(-w, 0);
      path.closePath();
    } else {
      const r = node.roundness ? Math.min(32, 0.5 * Math.min(w, h)) : 0;
      path.roundRect(-w, -h, node.width, node.height, r);
    }
    const within = (distance: number) => {
      ctx.lineWidth = 2 * distance;
      ctx.lineJoin = "round";
      return ctx.isPointInStroke(path, x, y);
    };
    if (!within(tolerance)) continue;

    // Store Excalidraw's gap and signed focus so the first move doesn't
    // reset an off-center line to a center-to-center connection.
    let low = 0,
      gap = tolerance;
    while (gap - low > 0.1) {
      const mid = (gap + low) / 2;
      if (within(mid)) gap = mid;
      else low = mid;
    }
    const dx = other.x - point.x,
      dy = other.y - point.y;
    const u = dx * cos + dy * sin,
      v = dy * cos - dx * sin;
    const a = Math.abs(u * h),
      b = Math.abs(v * w);
    const span = node.type === "diamond" ? Math.max(a, b) : a + b;
    const focus = span ? Math.max(-1, Math.min(1, (u * y - v * x) / span)) : 0;
    return {
      target: node as NonDeleted<ExcalidrawBindableElement>,
      binding: { elementId: node.id, gap: Math.max(1, gap), focus },
      ...point,
    };
  }
}

function lineBinding(editor: API, down: PointerDownState, event: PointerEvent) {
  const state = editor.getAppState();
  if (down.withCmdOrCtrl || state.multiElement || !state.isBindingEnabled)
    return;
  const elements = editor.getSceneElementsIncludingDeleted();
  const selected = state.selectedLinearElement?.elementId;
  const line = state.newElement ?? elements.find((e) => e.id === selected);
  if (
    line?.type !== "line" ||
    line.locked ||
    line.isDeleted ||
    line.points.length !== 2 ||
    line.angle !== 0
  )
    return;
  const pointer = viewportCoordsToSceneCoords(event, state);
  let from: Point | undefined, to: Point | undefined;
  if (state.newElement) {
    if (!down.drag.hasOccurred) return;
    from = down.origin;
    to = pointer;
  } else {
    // Only bind the handle that moved. A whole-line move changes both endpoints.
    const old = down.originalElements.get(line.id);
    if (old?.type !== "line" || old.points.length !== 2 || old.angle !== 0)
      return;
    const movedStart = old.x !== line.x || old.y !== line.y;
    const movedEnd =
      Math.hypot(
        old.x + old.points[1][0] - line.x - line.points[1][0],
        old.y + old.points[1][1] - line.y - line.points[1][1],
      ) > 0.001;
    if (movedStart === movedEnd) return;
    if (movedStart) from = pointer;
    else to = pointer;
  }
  const tolerance =
    (event.pointerType === "touch" ? 22 : 12) / state.zoom.value;
  const start =
    from &&
    outlineBinding(
      elements,
      from,
      to ?? { x: line.x + line.points[1][0], y: line.y + line.points[1][1] },
      tolerance,
    );
  const end = to && outlineBinding(elements, to, from ?? line, tolerance);
  if ((!start && !end) || start?.target.id === end?.target.id) return;
  const x = start?.x ?? line.x,
    y = start?.y ?? line.y;
  const dx = (end?.x ?? line.x + line.points[1][0]) - x;
  const dy = (end?.y ?? line.y + line.points[1][1]) - y;
  if (Math.hypot(dx, dy) < 3) return;
  return { elements, line, start, end, x, y, dx, dy };
}

// Excalidraw only maintains bindings on arrows. Keep unattached lines as
// ordinary lines, and represent attached ones as arrows with no arrowheads.
function bindDrawnLine(
  editor: API,
  result: NonNullable<ReturnType<typeof lineBinding>>,
) {
  const { elements, line, start, end, x, y, dx, dy } = result;
  const binding = (point: typeof start) => point?.binding ?? null;
  const connector = newElementWith(
    {
      ...line,
      type: "arrow",
      elbowed: false,
      startArrowhead: null,
      endArrowhead: null,
    } as ExcalidrawArrowElement,
    {
      x,
      y,
      width: Math.abs(dx),
      height: Math.abs(dy),
      points: [
        [0, 0],
        [dx, dy],
      ] as unknown as ExcalidrawArrowElement["points"],
      startBinding: binding(start),
      endBinding: binding(end),
    },
  );
  editor.updateScene({
    elements: elements.map((e) => {
      if (e.id === line.id) return connector;
      if (e.id !== start?.target.id && e.id !== end?.target.id) return e;
      return newElementWith(e, {
        boundElements: [
          ...(e.boundElements ?? []),
          { id: line.id, type: "arrow" },
        ],
      });
    }),
    captureUpdate: CaptureUpdateAction.IMMEDIATELY,
  });
}

// Use Excalidraw's transient binding layer, just as its arrow tool does.
export function watchLineBindings(editor: API) {
  let drag: PointerDownState | undefined;
  let frame = 0;
  function preview(event: PointerEvent) {
    cancelAnimationFrame(frame);
    frame = requestAnimationFrame(() => {
      if (!drag) return;
      const result = lineBinding(editor, drag, event);
      const suggestedBindings = [result?.start, result?.end].flatMap((hit) =>
        hit ? [hit.target] : [],
      );
      const current = editor.getAppState().suggestedBindings;
      if (
        current.length === suggestedBindings.length &&
        current.every((node, i) => node === suggestedBindings[i])
      )
        return;
      editor.updateScene({
        appState: { suggestedBindings },
        captureUpdate: CaptureUpdateAction.NEVER,
      });
    });
  }
  function clear() {
    if (!drag) return;
    drag = undefined;
    cancelAnimationFrame(frame);
    window.removeEventListener("pointermove", preview);
    window.removeEventListener("pointercancel", clear);
    window.removeEventListener("blur", clear);
    editor.updateScene({
      appState: { suggestedBindings: [] },
      captureUpdate: CaptureUpdateAction.NEVER,
    });
  }
  const offDown = editor.onPointerDown((tool, down) => {
    const selected = editor.getAppState().selectedLinearElement?.elementId;
    if (
      tool.type !== "line" &&
      !(
        tool.type === "selection" &&
        selected &&
        down.originalElements.get(selected)?.type === "line"
      )
    )
      return;
    drag = down;
    window.addEventListener("pointermove", preview);
    window.addEventListener("pointercancel", clear);
    window.addEventListener("blur", clear);
  });
  const offUp = editor.onPointerUp((_, down, event) => {
    if (drag !== down) return;
    const result = lineBinding(editor, down, event);
    clear();
    if (result) bindDrawnLine(editor, result);
  });
  return () => {
    offDown();
    offUp();
    clear();
  };
}
