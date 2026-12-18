import { Fragment, type ReactNode } from "react";
import {
  parseMarkdown,
  type BlockNode,
  type InlineNode,
} from "../lib/agent/markdown";

function renderInline(nodes: InlineNode[], prefix: string): ReactNode[] {
  return nodes.map((node, i) => {
    const key = `${prefix}-${i}`;
    switch (node.type) {
      case "text":
        return <Fragment key={key}>{node.text}</Fragment>;
      case "code":
        return <code key={key}>{node.text}</code>;
      case "strong":
        return <strong key={key}>{renderInline(node.children, key)}</strong>;
      case "em":
        return <em key={key}>{renderInline(node.children, key)}</em>;
      case "del":
        return <del key={key}>{renderInline(node.children, key)}</del>;
      case "link":
        return (
          <a
            key={key}
            href={node.href}
            target="_blank"
            rel="noopener noreferrer"
          >
            {renderInline(node.children, key)}
          </a>
        );
    }
  });
}

function renderBlocks(blocks: BlockNode[], prefix: string): ReactNode[] {
  return blocks.map((block, i) => {
    const key = `${prefix}-${i}`;
    switch (block.type) {
      case "heading": {
        const children = renderInline(block.children, key);
        if (block.level === 1) return <h1 key={key}>{children}</h1>;
        if (block.level === 2) return <h2 key={key}>{children}</h2>;
        if (block.level === 3) return <h3 key={key}>{children}</h3>;
        if (block.level === 4) return <h4 key={key}>{children}</h4>;
        if (block.level === 5) return <h5 key={key}>{children}</h5>;
        return <h6 key={key}>{children}</h6>;
      }
      case "paragraph":
        return (
          <p key={key}>
            {block.lines.map((line, j) => (
              <Fragment key={`${key}-l${j}`}>
                {j > 0 && <br />}
                {renderInline(line, `${key}-l${j}`)}
              </Fragment>
            ))}
          </p>
        );
      case "code":
        return (
          <pre key={key}>
            <code className={block.lang ? `language-${block.lang}` : undefined}>
              {block.text}
            </code>
          </pre>
        );
      case "list": {
        const ListTag = block.ordered ? "ol" : "ul";
        return (
          <ListTag key={key}>
            {block.items.map((item, j) => (
              <li key={`${key}-i${j}`}>{renderInline(item, `${key}-i${j}`)}</li>
            ))}
          </ListTag>
        );
      }
      case "blockquote":
        return (
          <blockquote key={key}>
            {renderBlocks(block.children, `${key}-q`)}
          </blockquote>
        );
      case "hr":
        return <hr key={key} />;
    }
  });
}

export function Markdown({ text }: { text: string }) {
  const blocks = parseMarkdown(text);
  return <div className="agentMarkdown">{renderBlocks(blocks, "md")}</div>;
}
