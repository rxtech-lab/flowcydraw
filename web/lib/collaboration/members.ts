import { t } from "../i18n";
import type { Member } from "./client";

export function memberName(member: Member) {
  const name = member.name?.trim();
  return name && name !== member.user_id ? name : t("Member");
}

export function memberColor(member: Member) {
  const palette = [
    "#265dc2",
    "#ae3831",
    "#08765f",
    "#7943bc",
    "#a33872",
    "#92610c",
  ];
  let hash = 0;
  for (const byte of new TextEncoder().encode(member.user_id))
    hash = (hash * 31 + byte) % palette.length;
  return palette[hash];
}

// Compare relative luminance in the displayed color space, including
// Excalidraw's dark-mode invert(93%) hue-rotate(180deg) filter.
export function pointerColor(
  base: string,
  pixel: Uint8ClampedArray,
  dark: boolean,
) {
  const [r, g, b] = Array.from(pixel, (v) => v / 255);
  const luma = 0.213 * r + 0.715 * g + 0.072 * b;
  function luminance(channels: number[]) {
    const [red, green, blue] = channels.map((v) =>
      v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4,
    );
    return 0.2126 * red + 0.7152 * green + 0.0722 * blue;
  }
  const bg = luminance(
    [r, g, b].map((v) =>
      dark ? Math.min(1, Math.max(0, 0.93 + 0.86 * (v - 2 * luma))) : v,
    ),
  );
  const fg = luminance(
    [1, 3, 5].map((i) => parseInt(base.slice(i, i + 2), 16) / 255),
  );
  const contrast = (Math.max(bg, fg) + 0.05) / (Math.min(bg, fg) + 0.05);
  return contrast >= 3 ? base : bg > 0.179 ? "#000" : "#fff";
}

export function participants(members: Member[]) {
  const seen = new Set<string>();
  return members.filter((m) => {
    if (!m.user_id || m.role === "pending" || seen.has(m.user_id)) return false;
    seen.add(m.user_id);
    return true;
  });
}
