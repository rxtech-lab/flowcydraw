export type InlineNode =
  | { type: "text"; text: string }
  | { type: "code"; text: string }
  | { type: "strong"; children: InlineNode[] }
  | { type: "em"; children: InlineNode[] }
  | { type: "del"; children: InlineNode[] }
  | { type: "link"; href: string; children: InlineNode[] };

export type BlockNode =
  | { type: "heading"; level: 1 | 2 | 3 | 4 | 5 | 6; children: InlineNode[] }
  | { type: "paragraph"; lines: InlineNode[][] }
  | { type: "code"; lang?: string; text: string }
  | { type: "list"; ordered: boolean; items: InlineNode[][] }
  | { type: "blockquote"; children: BlockNode[] }
  | { type: "hr" };

export function safeHref(raw: string): string | null {
  const trimmed = raw.trim();
  if (!trimmed) return null;
  try {
    const url = new URL(trimmed);
    if (
      url.protocol === "http:" ||
      url.protocol === "https:" ||
      url.protocol === "mailto:"
    ) {
      return url.href;
    }
  } catch {
    return null;
  }
  return null;
}

const WORD = /[A-Za-z0-9]/;

export function parseInline(input: string): InlineNode[] {
  const nodes: InlineNode[] = [];
  let buf = "";
  const flush = () => {
    if (buf) {
      nodes.push({ type: "text", text: buf });
      buf = "";
    }
  };

  let i = 0;
  while (i < input.length) {
    // Backslash escape for ASCII punctuation
    if (
      input[i] === "\\" &&
      i + 1 < input.length &&
      /[\\`*_{}[\]()#+\-.!~|]/.test(input[i + 1])
    ) {
      buf += input[i + 1];
      i += 2;
      continue;
    }

    // Inline code span (`...`)
    if (input[i] === "`") {
      let ticks = 0;
      while (input[i + ticks] === "`") ticks++;
      const delim = "`".repeat(ticks);
      const end = input.indexOf(delim, i + ticks);
      if (end !== -1) {
        flush();
        nodes.push({ type: "code", text: input.slice(i + ticks, end) });
        i = end + ticks;
        continue;
      }
    }

    // Link [label](url)
    if (input[i] === "[") {
      const closeBracket = input.indexOf("]", i + 1);
      if (closeBracket !== -1 && input[closeBracket + 1] === "(") {
        const closeParen = input.indexOf(")", closeBracket + 2);
        if (closeParen !== -1) {
          const label = input.slice(i + 1, closeBracket);
          const rawUrl = input.slice(closeBracket + 2, closeParen);
          const href = safeHref(rawUrl);
          if (href) {
            flush();
            nodes.push({
              type: "link",
              href,
              children: parseInline(label || rawUrl),
            });
            i = closeParen + 1;
            continue;
          }
        }
      }
    }

    // Strikethrough ~~...~~
    if (input.startsWith("~~", i)) {
      const end = input.indexOf("~~", i + 2);
      if (end > i + 2) {
        flush();
        nodes.push({
          type: "del",
          children: parseInline(input.slice(i + 2, end)),
        });
        i = end + 2;
        continue;
      }
    }

    // Bold **...** or __...__
    if (input.startsWith("**", i) || input.startsWith("__", i)) {
      const marker = input.slice(i, i + 2);
      const intraword =
        marker === "__" && i > 0 && WORD.test(input[i - 1]);
      if (!intraword) {
        let end = input.indexOf(marker, i + 2);
        while (
          end !== -1 &&
          marker === "__" &&
          end + 2 < input.length &&
          WORD.test(input[end + 2])
        ) {
          end = input.indexOf(marker, end + 1);
        }
        if (end > i + 2 && input[i + 2] !== " " && input[end - 1] !== " ") {
          flush();
          nodes.push({
            type: "strong",
            children: parseInline(input.slice(i + 2, end)),
          });
          i = end + 2;
          continue;
        }
      }
    }

    // Italic *...* or _..._
    if (input[i] === "*" || input[i] === "_") {
      const marker = input[i];
      const intraword =
        marker === "_" && i > 0 && WORD.test(input[i - 1]);
      if (!intraword && input[i + 1] !== marker) {
        let end = input.indexOf(marker, i + 1);
        while (
          end !== -1 &&
          ((marker === "_" &&
            end + 1 < input.length &&
            WORD.test(input[end + 1])) ||
            input[end + 1] === marker)
        ) {
          end = input.indexOf(marker, end + 1);
        }
        if (end > i + 1 && input[i + 1] !== " " && input[end - 1] !== " ") {
          flush();
          nodes.push({
            type: "em",
            children: parseInline(input.slice(i + 1, end)),
          });
          i = end + 1;
          continue;
        }
      }
    }

    buf += input[i];
    i++;
  }

  flush();
  return nodes;
}

const HEADING = /^(#{1,6})\s+(.+?)\s*#*$/;
const FENCE = /^```([a-zA-Z0-9_+-]*)\s*$/;
const HR = /^(?:[-*_]\s*){3,}$/;
const UL = /^\s*[-*+]\s+(.*)$/;
const OL = /^\s*\d+[.)]\s+(.*)$/;
const QUOTE = /^\s*>\s?(.*)$/;

function isBlockStart(line: string): boolean {
  return (
    FENCE.test(line) ||
    HEADING.test(line) ||
    HR.test(line.trim()) ||
    UL.test(line) ||
    OL.test(line) ||
    QUOTE.test(line)
  );
}

export function parseMarkdown(source: string): BlockNode[] {
  const lines = source.replace(/\r\n?/g, "\n").split("\n");
  const blocks: BlockNode[] = [];
  let i = 0;

  while (i < lines.length) {
    const line = lines[i];
    if (!line.trim()) {
      i++;
      continue;
    }

    // Fenced code block
    const fence = FENCE.exec(line.trim());
    if (fence) {
      const codeLines: string[] = [];
      i++;
      while (i < lines.length && !/^```\s*$/.test(lines[i].trim())) {
        codeLines.push(lines[i]);
        i++;
      }
      if (i < lines.length) i++;
      blocks.push({
        type: "code",
        lang: fence[1] || undefined,
        text: codeLines.join("\n"),
      });
      continue;
    }

    // Heading
    const heading = HEADING.exec(line.trim());
    if (heading) {
      blocks.push({
        type: "heading",
        level: heading[1].length as 1 | 2 | 3 | 4 | 5 | 6,
        children: parseInline(heading[2]),
      });
      i++;
      continue;
    }

    // Horizontal rule
    if (HR.test(line.trim())) {
      blocks.push({ type: "hr" });
      i++;
      continue;
    }

    // Blockquote
    if (QUOTE.test(line)) {
      const quoteLines: string[] = [];
      while (i < lines.length && QUOTE.test(lines[i])) {
        quoteLines.push(QUOTE.exec(lines[i])![1]);
        i++;
      }
      blocks.push({
        type: "blockquote",
        children: parseMarkdown(quoteLines.join("\n")),
      });
      continue;
    }

    // Unordered or ordered list
    const isUl = UL.test(line);
    const isOl = !isUl && OL.test(line);
    if (isUl || isOl) {
      const pattern = isUl ? UL : OL;
      const items: InlineNode[][] = [];
      while (i < lines.length) {
        const match = pattern.exec(lines[i]);
        if (!match) break;
        items.push(parseInline(match[1]));
        i++;
      }
      blocks.push({ type: "list", ordered: isOl, items });
      continue;
    }

    // Paragraph
    const paraLines: InlineNode[][] = [];
    while (i < lines.length && lines[i].trim() && !isBlockStart(lines[i])) {
      paraLines.push(parseInline(lines[i]));
      i++;
    }
    if (paraLines.length) {
      blocks.push({ type: "paragraph", lines: paraLines });
    }
  }

  return blocks;
}
