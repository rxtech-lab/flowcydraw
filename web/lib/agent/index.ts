export type Meter = {
  key: string;
  used: number;
  limit: number | null;
  resetsAt?: string;
};
export const usd = (n: number) =>
  new Intl.NumberFormat("en-US", {
    style: "currency",
    currency: "USD",
    maximumFractionDigits: 6,
  }).format(n / 1e6);
export function labels(text: string) {
  const result: unknown = JSON.parse(
    text.trim().replace(/^```(?:json)?\s*|\s*```$/gi, ""),
  );
  if (
    !Array.isArray(result) ||
    result.length > 12 ||
    !result.length ||
    result.some((x) => typeof x !== "string" || !x.trim() || x.length > 48)
  )
    throw Error(
      "Could not produce a safe editable diagram. Try a shorter request.",
    );
  return result as string[];
}
