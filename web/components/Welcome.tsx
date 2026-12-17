import { useEffect, useState } from "react";
import { ArrowRight, PencilLine } from "lucide-react";
import type { CSSProperties, ReactNode } from "react";
import type { CompiledFiles, SourceNode } from "@motionswift/wasm";
import { language, t } from "../lib/i18n";

const chapters = [
  [
    "Your ideas start here",
    "Sketch a thought, connect the dots, and turn it into a diagram.",
  ],
  [
    "Draw on any device",
    "Use your finger, stylus, or mouse to draw and move shapes.",
  ],
  [
    "From words to a flowchart",
    "Describe a process to the agent, then edit each step on the canvas.",
  ],
  [
    "Draw together",
    "Invite others to a live room and work on a copy of your drawing.",
  ],
];

// MotionSwift samples the original composition. Its DOM layers include embedded
// SVG, transforms and the app icon, which the WASM canvas surface cannot paint.
function paint(node: SourceNode): ReactNode {
  if (node.type === "#text") return node.text;
  const style = node.style as CSSProperties;
  if (node.type === "img") {
    const source = node.src ?? "";
    const src = /^static:[a-z0-9-]+\.png$/.test(source)
      ? "/Welcome/public/" + source.slice(7)
      : source.startsWith("data:image/svg+xml,")
        ? source
        : null;
    return src ? <img key={node.path} alt="" src={src} style={style} /> : null;
  }
  return (
    <div key={node.path} style={style}>
      {node.text ?? node.children.map(paint)}
    </div>
  );
}

function Slide({ index, reduced }: { index: number; reduced: boolean }) {
  const [picture, display] = useState<{ frame: number; nodes: SourceNode[] }>();
  const [failed, fail] = useState(false);
  const [player, load] = useState<CompiledFiles>();
  useEffect(() => {
    const controller = new AbortController();
    const { signal } = controller;
    async function start() {
      const [{ compileFiles }, response] = await Promise.all([
        import("@motionswift/wasm"),
        fetch("/Welcome/src/index.tsx", { signal }),
      ]);
      if (!response.ok) throw Error("Missing composition");
      const compiled = await compileFiles(
        { "index.tsx": await response.text() },
        {
          signal,
          composition: "Slide" + index + (language === "zh-CN" ? "CN" : ""),
        },
      );
      if (!signal.aborted) load(compiled);
    }
    void start().catch(() => {
      if (!signal.aborted) fail(true);
    });
    return () => controller.abort();
  }, [index]);

  useEffect(() => {
    if (!player) return;
    const { fps, durationInFrames } = player.composition;
    const lastFrame = durationInFrames - 1;
    const still = Math.round([4.83, 7.08, 6.88, 4.08][index] * fps);
    let elapsed = 0,
      previous: number | undefined;
    let timer = 0,
      rendered = -1,
      cancelled = false;

    // Sample once per display refresh at most, skipping late frames instead of queuing them.
    async function tick(now: number) {
      if (previous !== undefined && !document.hidden)
        elapsed += Math.min(now - previous, 150);
      previous = now;
      const next = reduced
        ? still
        : Math.min(lastFrame, Math.round((elapsed * fps) / 1000));
      if (next !== rendered) {
        try {
          const nodes = await player!.sampleFrame(next);
          if (cancelled) return;
          display({ frame: next, nodes });
          rendered = next;
        } catch {
          if (!cancelled) fail(true);
          return;
        }
      }
      if (!reduced && next < lastFrame) timer = requestAnimationFrame(tick);
    }
    timer = requestAnimationFrame(tick);
    return () => {
      cancelled = true;
      cancelAnimationFrame(timer);
    };
  }, [index, player, reduced]);
  return (
    <div className="tour-art">
      {failed ? (
        <PencilLine size={72} />
      ) : (
        <div
          className="tour-scene"
          aria-hidden="true"
          data-frame={picture?.frame}
        >
          {picture?.nodes.map(paint)}
        </div>
      )}
    </div>
  );
}

export default function Welcome({ done }: { done: (draw?: boolean) => void }) {
  const [index, select] = useState(0);
  const last = index === chapters.length - 1;
  const [reduced, reduce] = useState(
    () => matchMedia("(prefers-reduced-motion: reduce)").matches,
  );
  useEffect(() => {
    const media = matchMedia("(prefers-reduced-motion: reduce)");
    const update = () => reduce(media.matches);
    media.addEventListener("change", update);
    return () => media.removeEventListener("change", update);
  }, []);
  return (
    <div className="tour">
      <header>
        <strong>
          <PencilLine />
          FlowcyDraw
        </strong>
        <button onClick={() => done()}>{t("Skip")}</button>
      </header>
      <Slide key={index} index={index} reduced={reduced} />
      <nav>
        {chapters.map(([title], i) => (
          <button
            key={title}
            aria-label={t(title)}
            aria-current={i === index}
            onClick={() => {
              select(i);
            }}
          >
            <span />
          </button>
        ))}
      </nav>
      <h2>{t(chapters[index][0])}</h2>
      <p>{t(chapters[index][1])}</p>
      <button
        className="primary"
        onClick={() => (last ? done(true) : select(index + 1))}
      >
        {t(last ? "Start Drawing" : "Next")}
        <ArrowRight />
      </button>
    </div>
  );
}
