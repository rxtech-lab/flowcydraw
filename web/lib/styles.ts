export type Style = {
  version: 1;
  name: string;
  strokeColor: string;
  textColor: string;
  backgroundColor: string;
  strokeWidth: number;
  strokeStyle: "solid" | "dashed" | "dotted";
  fillStyle: "solid" | "hachure" | "cross-hatch";
  roughness: number;
  rounded: boolean;
  fontFamily: 1 | 2 | 3 | 5;
  fontSize: number;
  outline?: number[];
  fontName?: string;
};
export const lagoon: Style = {
  version: 1,
  name: "Lagoon",
  strokeColor: "#087e80",
  backgroundColor: "#ccf5ea",
  textColor: "#12454c",
  strokeWidth: 2,
  strokeStyle: "solid",
  fillStyle: "solid",
  roughness: 0,
  rounded: true,
  fontFamily: 2,
  fontSize: 22,
};
export const outlines = {
  Hexagon: [14, 0, 86, 0, 100, 50, 86, 100, 14, 100, 0, 50],
  Chevron: [0, 0, 85, 0, 100, 50, 85, 100, 0, 100, 12, 50],
  Ticket: [
    0, 0, 100, 0, 100, 30, 93, 50, 100, 70, 100, 100, 0, 100, 0, 70, 7, 50, 0,
    30,
  ],
};
export function validOutline(xy: unknown): xy is number[] {
  if (
    !Array.isArray(xy) ||
    xy.length < 6 ||
    xy.length > 48 ||
    xy.length % 2 ||
    !xy.every((v) => Number.isInteger(v) && v >= 0 && v <= 100)
  )
    return false;
  let area = 0;
  for (let i = 0; i < xy.length; i += 2) {
    const j = (i + 2) % xy.length;
    area += xy[i] * xy[j + 1] - xy[j] * xy[i + 1];
  }
  return Math.abs(area) >= 1000;
}
export function validFont(name: unknown): name is string {
  return (
    typeof name === "string" &&
    name.trim() === name &&
    /^[\p{L}\p{N} ._-]+$/u.test(name) &&
    new TextEncoder().encode(name).length <= 96
  );
}
export const starters: Style[] = [
  lagoon,
  {
    ...lagoon,
    name: "Blueprint",
    outline: outlines.Hexagon,
    strokeColor: "#3842ac",
    backgroundColor: "#e2e5ff",
    textColor: "#222869",
    fontFamily: 3,
    strokeStyle: "dashed",
    rounded: false,
  },
  {
    ...lagoon,
    name: "Apricot",
    strokeColor: "#ac4d1b",
    backgroundColor: "#ffd4a8",
    textColor: "#683418",
    fontFamily: 5,
    fontSize: 26,
    fillStyle: "hachure",
    roughness: 1,
  },
];
export const styleLimit = 16384;
export function validStyle(s: Style) {
  const color = (v: string) =>
    typeof v === "string" && /^#[0-9a-f]{6}$/i.test(v);
  const integer = (v: number, min: number, max: number) =>
    Number.isInteger(v) && v >= min && v <= max;
  return (
    s?.version === 1 &&
    (s.outline == null || validOutline(s.outline)) &&
    (s.fontName == null || validFont(s.fontName)) &&
    typeof s.name === "string" &&
    !!s.name &&
    s.name === s.name.trim() &&
    [...s.name].length <= 48 &&
    !/[\p{Cc}\p{Cf}\p{Zl}\p{Zp}/:\\]/u.test(s.name) &&
    color(s.strokeColor) &&
    color(s.textColor) &&
    (s.backgroundColor === "transparent" || color(s.backgroundColor)) &&
    integer(s.strokeWidth, 1, 6) &&
    ["solid", "dashed", "dotted"].includes(s.strokeStyle) &&
    ["solid", "hachure", "cross-hatch"].includes(s.fillStyle) &&
    integer(s.roughness, 0, 2) &&
    typeof s.rounded === "boolean" &&
    [1, 2, 3, 5].includes(s.fontFamily) &&
    integer(s.fontSize, 12, 36)
  );
}
export function parseStyle(data: string): Style {
  const invalid = Error("Invalid or unsupported FlowcyDraw style.");
  if (new TextEncoder().encode(data).length > styleLimit) throw invalid;
  let value;
  try {
    value = JSON.parse(data);
  } catch {
    throw invalid;
  }
  if (!validStyle(value)) throw invalid;
  return Object.fromEntries(
    [...Object.keys(lagoon), "outline", "fontName"]
      .filter((k) => value[k] != null)
      .map((k) => [k, value[k]]),
  ) as Style;
}
export function uniqueStyle(s: Style, styles: Style[]) {
  let name = s.name;
  for (
    let i = 2;
    styles.some((x) => x.name.toLowerCase() === name.toLowerCase());
    i++
  ) {
    const suffix = " (" + i + ")";
    name = [...s.name].slice(0, 48 - suffix.length).join("") + suffix;
  }
  return { ...s, name };
}
export type Catalog = { styles: Style[]; active?: string };
export function readStyles(): Catalog {
  const data = localStorage.getItem("drawingStyles.v1");
  if (data) {
    const c: Catalog = JSON.parse(data);
    if (Array.isArray(c.styles) && c.styles.every(validStyle)) return c;
  }
  return { styles: starters };
}
export function writeStyles(c: Catalog) {
  localStorage.setItem("drawingStyles.v1", JSON.stringify(c));
}
export function activeStyle(c: Catalog) {
  return c.styles.find((s) => s.name === c.active);
}
