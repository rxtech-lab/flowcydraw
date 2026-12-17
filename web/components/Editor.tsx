import { language, t } from "../lib/i18n";
import { useEffect, useState, useRef } from "react";
import {
  Excalidraw,
  serializeAsJSON,
  restoreElements,
  CaptureUpdateAction,
} from "@excalidraw/excalidraw";
import type { ExcalidrawImperativeAPI as API } from "@excalidraw/excalidraw/types";
import {
  ArrowLeft,
  Sparkles,
  Share2,
  X,
  Download,
  Send,
  Palette,
} from "lucide-react";
import {
  type Project,
  type Scene,
  metadata,
  id,
  preserve,
  download,
  fingerprint,
} from "../lib/projects";
import {
  type LiveRoom,
  login,
  api,
  HttpFailure,
} from "../lib/collaboration/client";
import { type Meter, usd, labels } from "../lib/agent";
import {
  activeStyle,
  lagoon,
  parseStyle,
  readStyles,
  writeStyles,
  uniqueStyle,
  type Catalog,
} from "../lib/styles";
import { portableElement, restoreStyle, shaped } from "../lib/styleElements";
import { Styles, flowchart, itemStyle } from "./Styles";
import { Dialog } from "./Studio";
import { Share } from "./Rooms";
const signature = (a: API) =>
  JSON.stringify([
    a
      .getSceneElementsIncludingDeleted()
      .map((e) => [e.id, e.version, e.versionNonce]),
    a.getAppState().viewBackgroundColor,
    a.getAppState().gridSize,
  ]);
export default function Editor({
  project,
  scene,
  leave,
  room,
}: {
  project: Project;
  scene: Scene;
  leave: () => void;
  room?: LiveRoom;
}) {
  const [editor, attach] = useState<API>(),
    [share, toggle] = useState(false),
    [agent, panel] = useState(sessionStorage.agent === project.id),
    [status, set] = useState(""),
    [dark, theme] = useState(matchMedia("(prefers-color-scheme:dark)").matches);
  const [styles, showStyles] = useState(false);
  const [catalog, setCatalog] = useState(readStyles);
  const preset = activeStyle(catalog);
  const textTool = useRef(false);
  function saveStyles(next: Catalog) {
    writeStyles(next);
    setCatalog(next);
    const style = activeStyle(next);
    if (style !== preset)
      editor?.updateScene({
        appState: itemStyle(style, textTool.current),
        captureUpdate: CaptureUpdateAction.NEVER,
      });
  }
  const record = useRef(project),
    latest = useRef(scene),
    mark = useRef(""),
    saving = useRef(Promise.resolve()),
    timer = useRef(0),
    failed = useRef(false);
  const locked = !!project.protected || (!!room && !room.writable);
  const [initial] = useState(() => ({
    elements: restoreElements(scene.elements.flatMap(restoreStyle), null),
    files: Object.fromEntries(
      Object.entries(scene.files ?? {}).filter(([, v]) =>
        v.dataURL?.startsWith("data:image/"),
      ),
    ),
    appState: {
      ...(preset && itemStyle(preset)),
      viewBackgroundColor: scene.appState?.viewBackgroundColor ?? "#ffffff",
      gridSize: scene.appState?.gridSize,
    },
    scrollToContent: true,
  }));
  function snapshot() {
    if (!editor || project.protected) return latest.current;
    const els = editor.getSceneElementsIncludingDeleted().map(portableElement);
    const doc = preserve(
      latest.current,
      JSON.parse(
        serializeAsJSON(els, editor.getAppState(), editor.getFiles(), "local"),
      ),
    );
    if (room) doc.elements = els;
    return doc;
  }
  function flush() {
    clearTimeout(timer.current);
    if (!editor || locked) return saving.current;
    const sig = signature(editor);
    if (!mark.current || mark.current === sig) return saving.current;
    mark.current = sig;
    const doc = snapshot();
    latest.current = doc;
    set("Saving…");
    saving.current = saving.current
      .then(async () => {
        if (room) {
          await room.send(doc);
          set("");
          return;
        }
        const p = record.current;
        record.current = await metadata(
          { ...p, modified: Date.now(), edited: Date.now(), rev: id() },
          "Edited",
          doc,
          p.rev,
        );
        set("Saved");
        failed.current = false;
      })
      .catch((e) => {
        failed.current = true;
        mark.current = "retry";
        set(e.message);
      });
    return saving.current;
  }
  async function saveFile() {
    await flush();
    const p = record.current;
    if (!p.handle || p.protected) {
      download(p.name, snapshot());
      return;
    }
    try {
      if ((await fingerprint(await p.handle.getFile())) !== p.hash)
        throw Error("File changed on disk. Downloaded a separate copy.");
      const file = await p.handle.createWritable();
      await file.write(JSON.stringify(snapshot()));
      await file.close();
      record.current = await metadata(
        { ...p, hash: await fingerprint(await p.handle.getFile()) },
        "Saved to disk",
      );
      set("Saved to disk");
    } catch (e) {
      download(p.name, snapshot());
      set(
        e instanceof Error ? e.message : "Could not save. Downloaded a copy.",
      );
    }
  }
  useEffect(() => {
    if (!editor) return;
    if (room) room.editor = editor;
    // The API can arrive before Excalidraw has restored the saved elements.
    if (
      !mark.current &&
      (!initial.elements.length ||
        editor.getSceneElementsIncludingDeleted().length)
    ) {
      mark.current = signature(editor);
    }
    const mq = matchMedia("(prefers-color-scheme:dark)");
    const change = () => theme(mq.matches);
    function key(e: KeyboardEvent) {
      if ((e.metaKey || e.ctrlKey) && e.key === "s") {
        e.preventDefault();
        e.stopPropagation();
        void saveFile();
      }
    }
    const blur = () => {
      if (document.hidden) void flush();
    };
    mq.addEventListener("change", change);
    window.addEventListener("keydown", key, true);
    document.addEventListener("visibilitychange", blur);
    return () => {
      mq.removeEventListener("change", change);
      window.removeEventListener("keydown", key, true);
      document.removeEventListener("visibilitychange", blur);
      clearTimeout(timer.current);
    };
  }, [editor, locked]);
  return (
    <div className="editor">
      <header>
        <button
          aria-label={t("Projects")}
          onClick={async () => {
            await flush();
            if (
              !failed.current ||
              confirm(t("Your last edit could not be saved. Leave anyway?"))
            )
              leave();
          }}
        >
          <ArrowLeft />
          <span>{t("Projects")}</span>
        </button>
        <b>{project.name}</b>
        <small>
          {t(locked ? "View only" : room?.status || status || "Saved locally")}
        </small>
        <button
          aria-label={t("Download drawing")}
          title={t("Download drawing")}
          onClick={() => download(project.name, snapshot())}
        >
          <Download />
        </button>
        {project.handle && !locked && (
          <button onClick={saveFile}>{t("Save to file")}</button>
        )}
        {!locked && (
          <button
            aria-label={t("Drawing Styles")}
            title={t("Drawing Styles")}
            onClick={() => showStyles(true)}
          >
            <Palette />
          </button>
        )}
        {!locked && (
          <button onClick={() => panel(!agent)}>
            <Sparkles />
            {t("Agent")}
          </button>
        )}
        <button className="primary" onClick={() => toggle(true)}>
          <Share2 />
          {t("Share")}
        </button>
      </header>
      {failed.current && (
        <div role="alert" className="saveError">
          {t(status)}{" "}
          <button onClick={() => download(project.name, snapshot())}>
            {t("Download backup")}
          </button>
        </div>
      )}
      <div className="workbench">
        <div className="canvas">
          <Excalidraw
            langCode={language}
            name={project.name}
            excalidrawAPI={(a) => attach(a)}
            initialData={initial}
            theme={dark ? "dark" : "light"}
            viewModeEnabled={locked}
            isCollaborating={!!room}
            onPointerUp={(tool, down) => {
              if (
                !editor ||
                locked ||
                !preset?.outline ||
                tool.type !== "rectangle"
              )
                return;
              const items = editor.getSceneElementsIncludingDeleted();
              const box = items.findLast(
                (e) =>
                  e.type === "rectangle" &&
                  !e.isDeleted &&
                  !down.originalElements.has(e.id),
              );
              if (box)
                editor.updateScene({
                  elements: items.flatMap((e) =>
                    e === box ? shaped(e, preset.outline) : [e],
                  ),
                  captureUpdate: CaptureUpdateAction.IMMEDIATELY,
                });
            }}
            onPointerUpdate={
              room
                ? ({ pointer, button }) => {
                    room.active = button === "down";
                    void room.pointer({ pointer, button });
                  }
                : undefined
            }
            onChange={(_, state) => {
              if (!editor || locked) return;
              const text = state.activeTool.type === "text";
              if (textTool.current !== text) {
                textTool.current = text;
                if (preset)
                  editor.updateScene({
                    appState: {
                      currentItemStrokeColor: text
                        ? preset.textColor
                        : preset.strokeColor,
                    },
                    captureUpdate: CaptureUpdateAction.NEVER,
                  });
              }
              const sig = signature(editor);
              if (!mark.current) {
                if (
                  initial.elements.length &&
                  !editor.getSceneElementsIncludingDeleted().length
                )
                  return;
                mark.current = sig;
                return;
              }
              if (sig === mark.current) return;
              if (
                room &&
                JSON.stringify(
                  room.scene.elements.map((e) => [
                    e.id,
                    e.version,
                    e.versionNonce,
                  ]),
                ) ===
                  JSON.stringify(
                    editor
                      .getSceneElementsIncludingDeleted()
                      .map((e) => [e.id, e.version, e.versionNonce]),
                  )
              ) {
                mark.current = sig;
                return;
              }
              clearTimeout(timer.current);
              timer.current = window.setTimeout(flush, room ? 90 : 400);
            }}
          />
        </div>
        {agent && editor && (
          <Agent
            editor={editor}
            onCatalog={setCatalog}
            project={project}
            close={() => {
              sessionStorage.removeItem("agent");
              panel(false);
            }}
          />
        )}
      </div>
      {styles && (
        <Styles
          catalog={catalog}
          save={saveStyles}
          close={() => showStyles(false)}
        />
      )}
      {share && (
        <Dialog name="Share" close={() => toggle(false)}>
          <Share room={room} scene={snapshot} title={project.name} />
        </Dialog>
      )}
    </div>
  );
}
function Agent({
  editor,
  onCatalog,
  project,
  close,
}: {
  editor: API;
  onCatalog: (c: Catalog) => void;
  project: Project;
  close: () => void;
}) {
  const key = "draft/" + project.id;
  const [draft, type] = useState(sessionStorage.getItem(key) ?? ""),
    [models, setModels] = useState<string[]>([]),
    [model, select] = useState(""),
    [meters, usage] = useState<Meter[]>([]),
    [status, set] = useState("Checking account…"),
    [running, busy] = useState(false),
    [history, append] = useState<string[]>([]);
  const ctrl = useRef<AbortController | null>(null);
  async function refresh() {
    try {
      const [data, u] = await Promise.all([
        api<{ models: { modelId: string }[] }>("agent/models"),
        api<{ meters: Meter[] }>("agent/usage"),
      ]);
      setModels(data.models.map((m) => m.modelId));
      select(model || data.models[0]?.modelId);
      usage(u.meters);
      set("");
    } catch (e) {
      set(
        e instanceof HttpFailure && e.status === 401
          ? "Sign in to Flowcy"
          : "Usage temporarily unavailable",
      );
    }
  }
  useEffect(() => {
    void refresh();
    return () => ctrl.current?.abort();
  }, []);
  async function send() {
    const before = signature(editor),
      prompt = draft;
    ctrl.current = new AbortController();
    busy(true);
    try {
      const response = await fetch("/api/agent/chat", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          model,
          messages: [
            {
              role: "user",
              content:
                "Return only a JSON array of 2 to 8 short labels for a flowchart. For a style, custom shape or font preset request instead return a JSON object like " +
                JSON.stringify(lagoon) +
                ". Use #RRGGBB colors or transparent background, integer width 1-6, stroke solid/dashed/dotted, fill solid/hachure/cross-hatch, roughness 0-2, fonts 1 Virgil/2 Helvetica/3 mono/5 Excalifont, size 12-36. Optional fontName is an installed font with fontFamily fallback. For a custom shape design an outline array of 3-24 x,y pairs flattened into integers 0-100 around the center, e.g. outline:[14,0,86,0,100,50,86,100,14,100,0,50]. Request: " +
                prompt,
            },
          ],
        }),
        signal: ctrl.current.signal,
      });
      if (!response.ok)
        throw Error(
          response.status === 401
            ? "Sign in to Flowcy"
            : response.status === 429
              ? "Allowance exhausted"
              : "Flowcy could not complete the request",
        );
      const content: string = (await response.json()).choices[0].message
        .content;
      const json = content.trim().replace(/^```(?:json)?\s*|\s*```$/gi, "");
      const catalog = readStyles();
      if (json.startsWith("{")) {
        const style = uniqueStyle(parseStyle(json), catalog.styles);
        const next = { ...catalog, styles: [...catalog.styles, style] };
        writeStyles(next);
        onCatalog(next);
        append([
          ...history,
          prompt,
          t("Saved to Drawing Styles") + " · " + style.name,
        ]);
        type("");
        sessionStorage.removeItem(key);
        await refresh();
        return;
      }
      const steps = labels(content);
      if (signature(editor) !== before)
        throw Error("Drawing changed. Try again.");
      const y =
        editor
          .getSceneElements()
          .reduce((n, e) => Math.max(n, e.y + e.height), 0) + 80;
      const elements = flowchart(steps, y, activeStyle(catalog));
      editor.updateScene({
        elements: [...editor.getSceneElementsIncludingDeleted(), ...elements],
        captureUpdate: CaptureUpdateAction.IMMEDIATELY,
      });
      editor.scrollToContent(elements, { fitToContent: true });
      append([
        ...history,
        prompt,
        t("Created ") + steps.length + t(" editable steps."),
      ]);
      type("");
      sessionStorage.removeItem(key);
      await refresh();
    } catch (e) {
      set(e instanceof Error ? e.message : "Request interrupted");
    } finally {
      busy(false);
    }
  }
  return (
    <aside className="agent stack">
      <header>
        <h2>{t("Agent")}</h2>
        <button onClick={close}>
          <X />
        </button>
      </header>
      <b>Flowcy</b>
      {models.length > 0 && (
        <select value={model} onChange={(e) => select(e.target.value)}>
          {models.map((m) => (
            <option key={m}>{m}</option>
          ))}
        </select>
      )}
      {meters.map((m) => (
        <div key={m.key}>
          <small>
            {m.key.replace("agent_cost_", "")} · {usd(m.used)} /{" "}
            {m.limit === null ? t("Unlimited") : usd(m.limit)}
          </small>
          {m.limit !== null && <progress max={m.limit} value={m.used} />}
          <small>{m.resetsAt}</small>
        </div>
      ))}
      {status && <p>{t(status)}</p>}
      {status === "Sign in to Flowcy" ? (
        <button
          className="primary"
          onClick={() => {
            sessionStorage.agent = project.id;
            login();
          }}
        >
          {t("Sign In")}
        </button>
      ) : (
        status && <button onClick={refresh}>{t("Retry")}</button>
      )}
      {history.map((msg, i) => (
        <p key={i}>{msg}</p>
      ))}
      <div className="push" />
      <small>{t("Only your request is sent to Flowcy.")}</small>
      <textarea
        value={draft}
        placeholder={t("Describe a flowchart or style…")}
        onChange={(e) => {
          type(e.target.value);
          if (!location.pathname.startsWith("/r/"))
            sessionStorage.setItem(key, e.target.value);
        }}
      />
      {running ? (
        <button onClick={() => ctrl.current?.abort()}>{t("Cancel")}</button>
      ) : (
        <button
          className="primary"
          onClick={send}
          disabled={
            !draft.trim() ||
            !model ||
            meters.some((m) => m.limit !== null && m.used >= m.limit)
          }
        >
          <Send />
          {t("Draw diagram")}
        </button>
      )}
    </aside>
  );
}
