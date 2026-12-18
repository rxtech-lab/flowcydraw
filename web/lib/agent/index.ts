export type Meter = {
  key: string;
  used: number;
  limit: number | null;
  resetsAt?: string;
};
// Share of the allowance used, 0–1. Unlimited meters have no share.
export function fraction(m: Meter) {
  if (m.limit === null) return null;
  return m.limit <= 0 ? 1 : Math.min(1, Math.max(0, m.used / m.limit));
}
export const percent = (n: number, locale = "en-US") =>
  new Intl.NumberFormat(locale, {
    style: "percent",
    maximumFractionDigits: 0,
  }).format(n);
export function labels(text: string, limit = 40) {
  const result: unknown = JSON.parse(
    text.trim().replace(/^```(?:json)?\s*|\s*```$/gi, ""),
  );
  if (
    !Array.isArray(result) ||
    result.length > 12 ||
    !result.length ||
    result.some(
      (x) => typeof x !== "string" || !x.trim() || [...x.trim()].length > limit,
    )
  )
    throw Error(
      "Could not produce a safe editable diagram. Try a shorter request.",
    );
  return (result as string[]).map((label) => label.trim());
}

// The model last picked in any document, and each document's chat, stay on
// this device. Storage can be full or blocked, which only costs the memory.
const modelKey = "agent/model";
export const chatKey = (project: string) => "agent/chat/" + project;
function storage() {
  try {
    return globalThis.localStorage;
  } catch {
    return undefined;
  }
}
export function rememberedModel(available: string[]) {
  const saved = storage()?.getItem(modelKey);
  return saved && available.includes(saved) ? saved : available[0];
}
export function rememberModel(id: string) {
  try {
    storage()?.setItem(modelKey, id);
  } catch {}
}
export type SavedChat<T> = { turns: T[]; latest: string[]; made?: string[] };
export function readChat<T>(project: string): SavedChat<T> | undefined {
  try {
    const saved = JSON.parse(storage()?.getItem(chatKey(project)) ?? "null");
    if (Array.isArray(saved?.turns) && Array.isArray(saved.latest))
      return saved;
  } catch {}
}
// Keeps the latest turns, which is all a request sends anyway.
export function writeChat<T>(project: string, chat: SavedChat<T>) {
  try {
    if (!chat.turns.length) storage()?.removeItem(chatKey(project));
    else
      storage()?.setItem(
        chatKey(project),
        JSON.stringify({ ...chat, turns: chat.turns.slice(-40) }),
      );
  } catch {}
}
export function forgetChat(project: string) {
  try {
    storage()?.removeItem(chatKey(project));
  } catch {}
}
