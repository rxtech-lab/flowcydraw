import zh from "./zh-CN.json";

export const language =
  typeof navigator !== "undefined" &&
  /^zh(?:$|-(?:cn|hans|sg)(?:-|$))/i.test(navigator.language)
    ? "zh-CN"
    : "en";

export function t(key: string): string {
  return language === "zh-CN" && Object.hasOwn(zh, key)
    ? zh[key as keyof typeof zh]
    : key;
}
