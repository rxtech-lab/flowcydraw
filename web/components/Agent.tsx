import "./agent.css";
import { useEffect, useRef, useState } from "react";
import { CaptureUpdateAction } from "@excalidraw/excalidraw";
import type { ExcalidrawImperativeAPI as API } from "@excalidraw/excalidraw/types";
import {
  ArrowUp,
  ArrowUpRight,
  ChartNoAxesColumn,
  Check,
  ChevronDown,
  Circle,
  CircleAlert,
  Download,
  ImagePlus,
  LoaderCircle,
  Network,
  Palette,
  Sparkles,
  Square,
  SquarePen,
  X,
} from "lucide-react";
import { t, language } from "../lib/i18n";
import { api, HttpFailure, login } from "../lib/collaboration/client";
import {
  type Meter,
  fraction,
  percent,
  readChat,
  rememberModel,
  rememberedModel,
  writeChat,
} from "../lib/agent";
import {
  chat,
  MAX_IMAGES,
  steps,
  type Step,
  type Turn,
} from "../lib/agent/chat";
import {
  addImageElement,
  addShapeElement,
  addTextElement,
  connectShapes,
  editGraph,
  editableLabels,
  exportImage,
  selectedKinds,
  updateSelectedElements,
  type AttachedImage,
} from "../lib/agent/graph";
import {
  download,
  id as makeId,
  type Project,
  type Scene,
} from "../lib/projects";
import {
  activeStyle,
  readStyles,
  uniqueStyle,
  writeStyles,
  type Catalog,
} from "../lib/styles";
import { flowchart } from "./Styles";
import { Dialog } from "./Studio";
import { Markdown } from "./Markdown";

function Usage({ close }: { close: () => void }) {
  const [meters, setMeters] = useState<Meter[]>(),
    [failed, setFailed] = useState(false);
  async function load() {
    setFailed(false);
    try {
      setMeters((await api<{ meters: Meter[] }>("agent/usage")).meters);
    } catch {
      setFailed(true);
    }
  }
  useEffect(() => {
    void load();
  }, []);
  const names: Record<string, string> = {
    "5h": "5 hours",
    "7d": "7 days",
    "30d": "30 days",
  };
  return (
    <Dialog name="Flowcy usage" close={close}>
      <div className="usageMeters">
        {failed ? (
          <div role="alert">
            {t("Usage temporarily unavailable")}
            <button onClick={load}>{t("Retry")}</button>
          </div>
        ) : !meters ? (
          <span role="status">{t("Loading…")}</span>
        ) : !meters.length ? (
          <span>{t("No usage data yet.")}</span>
        ) : (
          meters.map((m) => {
            const key = m.key.replace(/^agent_cost_/, "");
            const date = m.resetsAt ? new Date(m.resetsAt) : null;
            const share = fraction(m);
            return (
              <section key={m.key}>
                <div>
                  <strong>{t(names[key] ?? key)}</strong>
                  <span>
                    {share === null
                      ? t("Unlimited")
                      : t("{n} used").replace("{n}", percent(share, language))}
                  </span>
                </div>
                {share !== null && (
                  <progress
                    aria-label={t(names[key] ?? key)}
                    max={1}
                    value={share}
                  />
                )}
                {date && !isNaN(date.getTime()) && (
                  <small>
                    {t("Resets")}{" "}
                    {date.toLocaleString(language, {
                      month: "short",
                      day: "numeric",
                      hour: "numeric",
                      minute: "2-digit",
                    })}
                  </small>
                )}
              </section>
            );
          })
        )}
      </div>
    </Dialog>
  );
}

const SUPPORTED_IMAGE_TYPES = new Set<AttachedImage["mimeType"]>([
  "image/png",
  "image/jpeg",
  "image/webp",
  "image/gif",
]);
const MAX_IMAGE_BYTES = 4 * 1024 * 1024;
const MAX_RAW_IMAGE_BYTES = 20 * 1024 * 1024;

function loadImageElement(src: string): Promise<HTMLImageElement> {
  return new Promise((resolve, reject) => {
    const img = new Image();
    img.onload = () => resolve(img);
    img.onerror = () => reject(new Error("Invalid image"));
    img.src = src;
  });
}

function readAsDataURL(blob: Blob): Promise<string> {
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () =>
      typeof reader.result === "string"
        ? resolve(reader.result)
        : reject(new Error("Could not read image"));
    reader.onerror = () => reject(new Error("Could not read image"));
    reader.readAsDataURL(blob);
  });
}

async function readImageFile(file: File): Promise<AttachedImage | null> {
  if (!file.type.startsWith("image/") || file.size > MAX_RAW_IMAGE_BYTES) {
    return null;
  }
  const objectUrl = URL.createObjectURL(file);
  try {
    const img = await loadImageElement(objectUrl);
    const naturalW = img.naturalWidth || img.width;
    const naturalH = img.naturalHeight || img.height;
    if (!naturalW || !naturalH) return null;

    if (
      SUPPORTED_IMAGE_TYPES.has(file.type as AttachedImage["mimeType"]) &&
      file.size <= MAX_IMAGE_BYTES &&
      Math.max(naturalW, naturalH) <= 4096
    ) {
      const dataURL = await readAsDataURL(file);
      return {
        id: makeId(),
        name: file.name || "Image",
        mimeType: file.type as AttachedImage["mimeType"],
        dataURL,
        width: naturalW,
        height: naturalH,
      };
    }

    const scale = Math.min(1, 2048 / Math.max(naturalW, naturalH));
    const width = Math.max(1, Math.round(naturalW * scale));
    const height = Math.max(1, Math.round(naturalH * scale));
    const canvas = document.createElement("canvas");
    canvas.width = width;
    canvas.height = height;
    const ctx = canvas.getContext("2d");
    if (!ctx) return null;
    ctx.drawImage(img, 0, 0, width, height);
    for (const [mimeType, quality] of [
      ["image/png", undefined],
      ["image/jpeg", 0.85],
    ] as const) {
      const dataURL = canvas.toDataURL(mimeType, quality);
      if (dataURL.length * 0.75 <= MAX_IMAGE_BYTES) {
        return {
          id: makeId(),
          name: file.name || "Image",
          mimeType,
          dataURL,
          width,
          height,
        };
      }
    }
    return null;
  } catch {
    return null;
  } finally {
    URL.revokeObjectURL(objectUrl);
  }
}

const suggestions = [
  [Network, "Map a product launch"],
  [Circle, "Draw a blue circle labeled Start"],
  [Palette, "Create a pastel style"],
  [Download, "Export this drawing as PNG"],
] as const;
function Welcome({ choose }: { choose: (prompt: string) => void }) {
  return (
    <div className="agentWelcome">
      <div className="agentMark">
        <Sparkles size={25} />
      </div>
      <h3>{t("What can I help you draw?")}</h3>
      <p>
        {t(
          "Start a diagram, add text or shapes, restyle selection, or insert an image.",
        )}
      </p>
      {suggestions.map(([Icon, text]) => (
        <button key={text} onClick={() => choose(t(text))}>
          <Icon />
          {t(text)}
          <ArrowUpRight />
        </button>
      ))}
    </div>
  );
}

function ToolStep({ step }: { step: Step }) {
  return (
    <div className={"toolResult" + (step.error ? " error" : "")}>
      {step.error ? <CircleAlert size={15} /> : <Check size={15} />}
      <span>
        <code>{step.name}</code>
        {t(step.result)}
      </span>
    </div>
  );
}

export function Agent({
  editor,
  project,
  open,
  snapshot,
  signature,
  onCatalog,
  close,
}: {
  editor: API;
  project: Project;
  open: boolean;
  snapshot: () => Scene;
  signature: (editor: API) => string;
  onCatalog: (c: Catalog) => void;
  close: () => void;
}) {
  const key = "draft/" + project.id;
  // Each document reopens with its own chat.
  const [saved] = useState(() => readChat<Turn>(project.id));
  const [draft, type] = useState(sessionStorage.getItem(key) ?? ""),
    [models, setModels] = useState<string[]>([]),
    [model, select] = useState(""),
    [usage, showUsage] = useState(false),
    [error, setError] = useState(""),
    [pending, setPending] = useState(""),
    [pendingImages, setPendingImages] = useState<AttachedImage[]>([]),
    [pendingSteps, setPendingSteps] = useState<Step[]>([]),
    [attachments, setAttachments] = useState<AttachedImage[]>([]),
    [dragging, setDragging] = useState(false),
    [history, setHistory] = useState<Turn[]>(saved?.turns ?? []);
  // Keep in-session thumbnails for sent turns without bloating localStorage.
  const turnImages = useRef<Map<number, AttachedImage[]>>(new Map());
  const fileInput = useRef<HTMLInputElement>(null);
  const controller = useRef<AbortController | null>(null);
  const latest = useRef(new Set<string>(saved?.latest));
  useEffect(() => {
    writeChat(project.id, {
      turns: history,
      latest: [...latest.current],
    });
  }, [project.id, history]);
  const input = useRef<HTMLTextAreaElement>(null);
  const log = useRef<HTMLDivElement>(null);
  async function refresh() {
    setError("");
    try {
      const data = await api<{ models: { modelId: string }[] }>("agent/models");
      const ids = data.models.map((m) => m.modelId).filter(Boolean);
      if (!ids.length) throw Error();
      setModels(ids);
      select(rememberedModel(ids));
    } catch (e) {
      setError(
        e instanceof HttpFailure && e.status === 401
          ? "Sign in to Flowcy"
          : "Models temporarily unavailable",
      );
    }
  }
  useEffect(() => {
    void refresh();
  }, []);
  useEffect(() => () => controller.current?.abort(), [open]);
  // Pin the newest user message to the top of the log so the reply has room
  // to stream in below it, as in other chat apps.
  const pinnedOpen = useRef(false);
  useEffect(() => {
    // Leave the reader where they are when a reply finishes.
    if (!pending && pinnedOpen.current === open) return;
    pinnedOpen.current = open;
    const box = log.current;
    const messages = box?.querySelectorAll(".userMessage");
    const last = messages?.[messages.length - 1];
    if (!box || !last) return;
    const top =
      box.scrollTop +
      last.getBoundingClientRect().top -
      box.getBoundingClientRect().top -
      parseFloat(getComputedStyle(box).paddingTop);
    box.scrollTo({
      top,
      behavior:
        pending && !matchMedia("(prefers-reduced-motion: reduce)").matches
          ? "smooth"
          : "auto",
    });
  }, [open, pending]);
  function draftChange(text: string) {
    type(text);
    if (!text) sessionStorage.removeItem(key);
    else if (!location.pathname.startsWith("/r/"))
      sessionStorage.setItem(key, text);
  }
  async function attachFiles(files: FileList | File[]) {
    const list = Array.from(files);
    if (!list.length) return;
    const loaded: AttachedImage[] = [];
    for (const file of list) {
      const img = await readImageFile(file);
      if (img) loaded.push(img);
    }
    if (loaded.length < list.length) {
      setError(
        "Only images can be attached. Choose a PNG, JPEG, GIF or WebP image.",
      );
    }
    if (loaded.length) {
      setAttachments((prev) => [...prev, ...loaded].slice(0, MAX_IMAGES));
    }
  }
  const canSend =
    !!model &&
    (!!draft.trim() || attachments.length > 0) &&
    !pending &&
    error !== "Sign in to Flowcy";
  async function send() {
    if (!canSend || controller.current) return;
    const before = signature(editor);
    const selected = () =>
      Object.keys(editor.getAppState().selectedElementIds).sort();
    const ids = selected();
    const selection = editableLabels(editor, new Set(ids));
    const kinds = selectedKinds(editor, new Set(ids));
    const last = editableLabels(editor, latest.current);
    const attached = attachments;
    const names = attached.map((img, i) => img.name || `Image ${i + 1}`);
    const rawDraft = draft;
    const prompt =
      draft.trim() ||
      (attached.length ? t("Insert this image into the drawing.") : "");
    const ctrl = new AbortController();
    controller.current = ctrl;
    setError("");
    setPending(prompt);
    setPendingImages(attached);
    setPendingSteps([]);
    type("");
    setAttachments([]);
    try {
      const selectAdded = (added: readonly { id: string }[]) => {
        const map: Record<string, true> = {};
        for (const e of added) map[e.id] = true;
        return map;
      };
      const turn = await chat(
        model,
        prompt,
        history,
        selection.length,
        last.length,
        ctrl.signal,
        async (action) => {
          if (action.name === "save_style_preset") {
            const catalog = readStyles();
            const style = uniqueStyle(action.style, catalog.styles);
            const next = { ...catalog, styles: [...catalog.styles, style] };
            writeStyles(next);
            onCatalog(next);
            return t("Saved to Drawing Styles") + " · " + style.name;
          }
          if (signature(editor) !== before)
            throw Error("Drawing changed. Try again.");
          if (action.name === "export_drawing") {
            if (action.format === "excalidraw")
              download(project.name, snapshot());
            else
              await exportImage(
                editor,
                project.name,
                action.format,
                ctrl.signal,
              );
            return t("Exported drawing") + " · " + action.format.toUpperCase();
          }
          if (action.name === "add_text") {
            const { added, elements } = addTextElement(
              editor,
              action.spec,
              activeStyle(readStyles()),
            );
            editor.updateScene({
              elements,
              appState: { selectedElementIds: selectAdded(added) },
              captureUpdate: CaptureUpdateAction.IMMEDIATELY,
            });
            editor.scrollToContent(added, { fitToContent: true });
            const clip =
              action.spec.text.length > 40
                ? action.spec.text.slice(0, 40) + "…"
                : action.spec.text;
            return t("Added text") + " · " + clip;
          }
          if (action.name === "add_shape") {
            const { added, elements } = addShapeElement(
              editor,
              action.spec,
              activeStyle(readStyles()),
            );
            editor.updateScene({
              elements,
              appState: { selectedElementIds: selectAdded(added) },
              captureUpdate: CaptureUpdateAction.IMMEDIATELY,
            });
            editor.scrollToContent(added, { fitToContent: true });
            const shapeNames = {
              rectangle: "Added rectangle",
              ellipse: "Added ellipse",
              circle: "Added circle",
              diamond: "Added diamond",
              line: "Added line",
              arrow: "Added arrow",
            } as const;
            const summary = t(shapeNames[action.spec.shape]);
            return action.spec.label
              ? summary + " · " + action.spec.label
              : summary;
          }
          if (action.name === "update_selection") {
            if (JSON.stringify(ids) !== JSON.stringify(selected()))
              throw Error("Selection changed. Try again.");
            const { elements } = updateSelectedElements(
              editor,
              new Set(ids),
              action.changes,
            );
            editor.updateScene({
              elements,
              captureUpdate: CaptureUpdateAction.IMMEDIATELY,
            });
            return t("Updated selection");
          }
          if (action.name === "insert_image") {
            const image = attached[action.index - 1];
            if (!image)
              throw Error(
                "Attach an image to your message, then ask to insert it.",
              );
            const { added, elements } = addImageElement(
              editor,
              image,
              action.width,
            );
            editor.updateScene({
              elements,
              appState: { selectedElementIds: selectAdded(added) },
              captureUpdate: CaptureUpdateAction.IMMEDIATELY,
            });
            editor.scrollToContent(added, { fitToContent: true });
            return t("Inserted image") + " · " + image.name;
          }
          if (action.name === "connect_elements") {
            if (JSON.stringify(ids) !== JSON.stringify(selected()))
              throw Error("Selection changed. Try again.");
            const style = activeStyle(readStyles());
            const { count, elements } = connectShapes(
              editor,
              action.target,
              action.connections,
              new Set(ids),
              style && {
                strokeColor: style.strokeColor,
                strokeStyle: style.strokeStyle,
                strokeWidth: style.strokeWidth,
                roughness: style.roughness,
              },
            );
            if (!count) return t("Already connected");
            editor.updateScene({
              elements,
              captureUpdate: CaptureUpdateAction.IMMEDIATELY,
            });
            return t("Added arrows") + " · " + count;
          }
          if (action.name === "rename_selected") {
            if (JSON.stringify(ids) !== JSON.stringify(selected()))
              throw Error("Selection changed. Try again.");
            if (selection.length !== action.labels.length)
              throw Error("Select one unlocked label for each replacement.");
            const edits = action.labels.map((label, i) => ({
              index: i + 1,
              label,
            }));
            editor.updateScene({
              elements: editGraph(editor, selection, edits),
              captureUpdate: CaptureUpdateAction.IMMEDIATELY,
            });
            return action.labels.join(" → ");
          }
          if (action.name === "update_graph") {
            if (
              action.target === "selection" &&
              JSON.stringify(ids) !== JSON.stringify(selected())
            )
              throw Error("Selection changed. Try again.");
            const elements = editGraph(
              editor,
              action.target === "selection" ? selection : last,
              action.edits,
            );
            editor.updateScene({
              elements,
              captureUpdate: CaptureUpdateAction.IMMEDIATELY,
            });
            return t("Updated diagram");
          }
          const y =
            editor
              .getSceneElements()
              .reduce((n, e) => Math.max(n, e.y + e.height), 0) + 80;
          const elements = flowchart(
            action.labels,
            y,
            activeStyle(readStyles()),
          );
          editor.updateScene({
            elements: [
              ...editor.getSceneElementsIncludingDeleted(),
              ...elements,
            ],
            appState: { selectedElementIds: selectAdded(elements) },
            captureUpdate: CaptureUpdateAction.IMMEDIATELY,
          });
          latest.current = new Set(elements.map((e) => e.id));
          editor.scrollToContent(elements, { fitToContent: true });
          return t("Created ") + action.labels.length + t(" editable steps.");
        },
        (step) => setPendingSteps((s) => [...s, step]),
        { elements: kinds, images: names },
      );
      const nextTurn: Turn = names.length
        ? { ...turn, attachments: names }
        : turn;
      setHistory((h) => {
        if (attached.length) turnImages.current.set(h.length, attached);
        return [...h, nextTurn];
      });
      draftChange("");
    } catch (e) {
      type(rawDraft);
      setAttachments(attached);
      if (!ctrl.signal.aborted)
        setError(
          e instanceof SyntaxError
            ? "Invalid drawing action. Try rephrasing your request."
            : e instanceof TypeError
              ? "Connection interrupted"
              : e instanceof Error
                ? e.message
                : "Request interrupted",
        );
    } finally {
      controller.current = null;
      setPending("");
      setPendingImages([]);
      setPendingSteps([]);
      requestAnimationFrame(() => input.current?.focus());
    }
  }
  if (!open) return null;
  const signedOut = error === "Sign in to Flowcy";
  return (
    <aside className="agent" aria-label={t("Agent")}>
      <header>
        <h2>
          <Sparkles size={19} />
          {t("Agent")}
        </h2>
        {!signedOut && (
          <button className="usageButton" onClick={() => showUsage(true)}>
            <ChartNoAxesColumn />
            {t("Usage")}
          </button>
        )}
        {!!history.length && (
          <button
            disabled={!!pending}
            aria-label={t("New chat")}
            title={t("New chat")}
            onClick={() => {
              setHistory([]);
              turnImages.current.clear();
              setAttachments([]);
              latest.current.clear();
              if (!signedOut) setError("");
              draftChange("");
              input.current?.focus();
            }}
          >
            <SquarePen />
          </button>
        )}
        <button aria-label={t("Close agent")} onClick={close}>
          <X />
        </button>
      </header>
      <div
        className="agentLog"
        ref={log}
        role="log"
        aria-label={t("Conversation")}
      >
        <div className="agentTranscript">
          {!history.length && !pending && !signedOut && (
            <Welcome
              choose={(text) => {
                draftChange(text);
                input.current?.focus();
              }}
            />
          )}
          {history.map((turn, i) => {
            const imgs = turnImages.current.get(i);
            return (
              <div
                className={
                  "agentTurn" +
                  (!pending && i === history.length - 1 ? " latest" : "")
                }
                key={i}
              >
                <div className="userMessage">
                  {imgs?.length ? (
                    <div className="userAttachments">
                      {imgs.map((img) => (
                        <img
                          key={img.id}
                          src={img.dataURL}
                          alt={img.name}
                          title={img.name}
                        />
                      ))}
                    </div>
                  ) : turn.attachments?.length ? (
                    <div className="userAttachmentNames">
                      {turn.attachments.map((name, k) => (
                        <span key={k}>{name}</span>
                      ))}
                    </div>
                  ) : null}
                  <p>{turn.prompt}</p>
                </div>
                <div className="agentReply">
                  <strong>
                    <Sparkles size={15} /> Flowcy
                  </strong>
                  {steps(turn).map((step, j) => (
                    <ToolStep step={step} key={j} />
                  ))}
                  {turn.answer && <Markdown text={turn.answer} />}
                </div>
              </div>
            );
          })}
          {pending && (
            <div className="agentTurn latest">
              <div className="userMessage">
                {!!pendingImages.length && (
                  <div className="userAttachments">
                    {pendingImages.map((img) => (
                      <img
                        key={img.id}
                        src={img.dataURL}
                        alt={img.name}
                        title={img.name}
                      />
                    ))}
                  </div>
                )}
                <p>{pending}</p>
              </div>
              <div className="agentReply">
                <strong>
                  <Sparkles size={15} /> Flowcy
                </strong>
                {pendingSteps.map((step, j) => (
                  <ToolStep step={step} key={j} />
                ))}
                <div className="agentThinking">
                  <LoaderCircle size={16} />
                  {t("Thinking…")}
                </div>
              </div>
            </div>
          )}
          {signedOut && (
            <div className="agentWelcome">
              <div className="agentMark">
                <Sparkles />
              </div>
              <h3>{t(error)}</h3>
              <button
                className="primary"
                onClick={() => {
                  sessionStorage.agent = project.id;
                  login();
                }}
              >
                {t("Sign In")}
              </button>
            </div>
          )}
        </div>
      </div>
      <div className="agentBottom">
        {error && !signedOut && (
          <div className="agentError" role="alert">
            {t(error)}
            <button onClick={() => (model ? setError("") : refresh())}>
              {t(model ? "Dismiss" : "Retry")}
            </button>
          </div>
        )}
        <div
          className={"agentComposer" + (dragging ? " dragging" : "")}
          onDragOver={(e) => {
            if (e.dataTransfer.types.includes("Files")) {
              e.preventDefault();
              setDragging(true);
            }
          }}
          onDragLeave={() => setDragging(false)}
          onDrop={(e) => {
            e.preventDefault();
            setDragging(false);
            if (!pending && e.dataTransfer.files?.length) {
              void attachFiles(e.dataTransfer.files);
            }
          }}
        >
          {!!attachments.length && (
            <div className="composerAttachments">
              {attachments.map((img) => (
                <div className="composerAttachment" key={img.id}>
                  <img src={img.dataURL} alt={img.name} />
                  <span>{img.name}</span>
                  <button
                    type="button"
                    aria-label={t("Remove image")}
                    onClick={() =>
                      setAttachments((prev) =>
                        prev.filter((item) => item.id !== img.id),
                      )
                    }
                  >
                    <X size={12} />
                  </button>
                </div>
              ))}
            </div>
          )}
          <textarea
            ref={input}
            rows={2}
            maxLength={4000}
            value={draft}
            readOnly={!!pending}
            aria-label={t("Message Flowcy")}
            placeholder={t("Ask to draw, restyle or insert an image…")}
            onChange={(e) => draftChange(e.target.value)}
            onPaste={(e) => {
              const imageFiles = Array.from(e.clipboardData.items)
                .filter(
                  (item) =>
                    item.kind === "file" && item.type.startsWith("image/"),
                )
                .map((item) => item.getAsFile())
                .filter((f): f is File => !!f);
              if (imageFiles.length) {
                e.preventDefault();
                void attachFiles(imageFiles);
              }
            }}
            onKeyDown={(e) => {
              e.stopPropagation();
              if (
                e.key === "Enter" &&
                !e.shiftKey &&
                !e.nativeEvent.isComposing
              ) {
                e.preventDefault();
                void send();
              }
            }}
          />
          <div className="composerActions">
            <div className="composerTools">
              <input
                ref={fileInput}
                type="file"
                accept="image/png,image/jpeg,image/webp,image/gif,image/*"
                multiple
                hidden
                onChange={(e) => {
                  if (e.target.files?.length) void attachFiles(e.target.files);
                  e.target.value = "";
                }}
              />
              <button
                type="button"
                className="attachButton"
                disabled={!!pending || attachments.length >= MAX_IMAGES}
                aria-label={t("Attach image")}
                title={t("Attach image")}
                onClick={() => fileInput.current?.click()}
              >
                <ImagePlus size={16} />
              </button>
              <label title={model}>
                <select
                  aria-label={t("Model")}
                  value={model}
                  disabled={!model || !!pending}
                  onChange={(e) => {
                    select(e.target.value);
                    rememberModel(e.target.value);
                  }}
                >
                  {!model && <option value="">Flowcy</option>}
                  {models.map((id) => (
                    <option value={id} key={id}>
                      {id}
                    </option>
                  ))}
                </select>
                <ChevronDown size={14} />
              </label>
            </div>
            {pending ? (
              <button
                className="primary"
                aria-label={t("Stop")}
                onClick={() => controller.current?.abort()}
              >
                <Square fill="currentColor" />
              </button>
            ) : (
              <button
                className="primary"
                aria-label={t("Send")}
                title={t("Send")}
                disabled={!canSend}
                onClick={send}
              >
                <ArrowUp />
              </button>
            )}
          </div>
        </div>
        <small>{t("Flowcy receives chat context and label counts.")}</small>
      </div>
      {usage && <Usage close={() => showUsage(false)} />}
    </aside>
  );
}
