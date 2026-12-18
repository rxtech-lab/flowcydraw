import {
  convertToExcalidrawElements,
  FONT_FAMILY,
} from "@excalidraw/excalidraw";
import type { ExcalidrawElement } from "@excalidraw/excalidraw/element/types";
import { validFont, validOutline } from "./styles";
import { id } from "./projects";

// Excalidraw looks up canvas CSS by numeric font id. Keep these ids local to the
// editor and serialize the normal fallback id with a portable customData name.
const localFonts = new Map<number, { name: string; fallback: number }>();
export function localFont(name: unknown, fallback: number) {
  if (!validFont(name)) return fallback;
  const registry: Record<string, number> = FONT_FAMILY;
  const family = Object.keys(registry).find((k) => registry[k] === fallback);
  if (!family || fallback > 9) return fallback;
  const css = '"' + name + '", ' + family;
  if (!registry[css]) {
    const key = 1000 + localFonts.size;
    registry[css] = key;
    localFonts.set(key, { name, fallback });
  }
  return registry[css];
}
export function portableElement(e: ExcalidrawElement): ExcalidrawElement {
  if (e.type !== "text") return e;
  const font = localFonts.get(e.fontFamily);
  if (!font) return e;
  return {
    ...e,
    fontFamily: font.fallback,
    customData: { ...e.customData, flowcyFont: font.name },
  };
}

// The transparent rectangle remains the anchor for bound arrows and labels.
// Its grouped, closed line is editable in the stock Excalidraw editor.
export function shaped(e: ExcalidrawElement, xy: unknown): ExcalidrawElement[] {
  if (e.type !== "rectangle" || !validOutline(xy) || e.isDeleted) return [e];
  const points: [number, number][] = [];
  for (let i = 0; i < xy.length; i += 2)
    points.push([
      ((xy[i] - xy[0]) * e.width) / 100,
      ((xy[i + 1] - xy[1]) * e.height) / 100,
    ]);
  points.push([0, 0]);
  const groupIds = [id(), ...e.groupIds];
  const [outline] = convertToExcalidrawElements([
    {
      type: "line",
      x: e.x + (xy[0] * e.width) / 100,
      y: e.y + (xy[1] * e.height) / 100,
      points,
      strokeColor: e.strokeColor,
      strokeWidth: e.strokeWidth,
      strokeStyle: e.strokeStyle,
      backgroundColor: e.backgroundColor,
      fillStyle: e.fillStyle,
      roughness: e.roughness,
      angle: e.angle,
      opacity: e.opacity,
      roundness: null,
      locked: e.locked,
      frameId: e.frameId,
    },
  ]);
  const customData = { ...e.customData };
  delete customData.flowcyOutline;
  return [
    { ...outline, groupIds },
    {
      ...e,
      customData,
      groupIds,
      strokeColor: "transparent",
      backgroundColor: "transparent",
    },
  ];
}
export function restoreStyle(e: ExcalidrawElement): ExcalidrawElement[] {
  if (e.type === "line" && (e.startBinding || e.endBinding)) {
    return [{ ...e, type: "arrow", elbowed: false }];
  }
  if (e.type === "text" && validFont(e.customData?.flowcyFont)) {
    const customData = { ...e.customData };
    const fontFamily = localFont(customData.flowcyFont, e.fontFamily);
    delete customData.flowcyFont;
    return [{ ...e, customData, fontFamily }];
  }
  return shaped(e, e.customData?.flowcyOutline);
}
