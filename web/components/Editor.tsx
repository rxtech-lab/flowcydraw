import { language, t } from "../lib/i18n";
import { useEffect, useState, useRef, type FormEvent } from "react";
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
  Download,
  Palette,
  Pencil,
} from "lucide-react";
import {
  type Project,
  type Scene,
  metadata,
  renameProject,
  id,
  preserve,
  download,
  fingerprint,
} from "../lib/projects";
import {
  type LiveRoom,
  startRoom,
  interrupted,
  login,
} from "../lib/collaboration/client";
import { watchLineBindings } from "../lib/connector";
import { Agent } from "./Agent";
import {
  activeStyle,
  readStyles,
  writeStyles,
  type Catalog,
} from "../lib/styles";
import { portableElement, restoreStyle, shaped } from "../lib/styleElements";
import { Styles, itemStyle } from "./Styles";
import { Dialog } from "./Studio";
import { RoomPointers } from "./RoomPointers";
import { SharingControls } from "./Rooms";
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
  room: initialRoom,
}: {
  project: Project;
  scene: Scene;
  leave: () => void;
  room?: LiveRoom;
}) {
  const [room, connect] = useState(initialRoom),
    [sharing, setSharing] = useState(false),
    [shareError, setShareError] = useState(""),
    [, render] = useState(0),
    [editor, attach] = useState<API>(),
    [share, toggle] = useState(false),
    [agent, panel] = useState<boolean | undefined>(
      sessionStorage.agent === project.id || undefined,
    ),
    [status, set] = useState(""),
    [dark, theme] = useState(matchMedia("(prefers-color-scheme:dark)").matches);
  const [name, setName] = useState(project.name),
    [renaming, setRenaming] = useState(false),
    [draftName, setDraftName] = useState(""),
    [savingRename, setSavingRename] = useState(false),
    [renameError, setRenameError] = useState("");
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
  const locked = sharing || !!project.protected || (!!room && !room.writable);
  const title = room ? room.title : name;
  const canRename = !project.protected && (!room || room.state.role === "owner");
  useEffect(() => {
    if (!room || !room.title) return;
    record.current = { ...record.current, name: room.title };
    void renameProject({ room: room.room }, room.title).catch(() => {});
  }, [room, room?.title]);
  useEffect(() => {
    if (!editor || locked) return;
    return watchLineBindings(editor);
  }, [editor, locked]);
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
          failed.current = false;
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
  async function shareDrawing() {
    if (room) {
      toggle(!share);
      return;
    }
    if (!editor || sharing) return;
    setSharing(true);
    setShareError("");
    try {
      await flush();
      if (failed.current) return;
      const p = record.current;
      const live = await startRoom(p.name, snapshot());
      record.current = await metadata(
        { ...p, room: live.room, rev: id() },
        "Shared",
        undefined,
        p.rev,
      );
      history.replaceState(null, "", "/r/room-" + live.room);
      connect(live);
      toggle(true);
    } catch (e) {
      setShareError(
        interrupted(e)
          ? "Connection interrupted"
          : e instanceof Error
            ? e.message
            : String(e),
      );
    } finally {
      setSharing(false);
    }
  }
  async function submitRename(e: FormEvent) {
    e.preventDefault();
    const next = draftName.trim();
    if (!next || savingRename) return;
    if (next === title) {
      setRenaming(false);
      return;
    }
    setSavingRename(true);
    setRenameError("");
    try {
      if (room) {
        await room.rename(next);
        record.current = { ...record.current, name: next };
        setName(next);
        await renameProject({ room: room.room }, next).catch(() => {});
      } else {
        await flush();
        const p = record.current;
        await renameProject(p, next);
        record.current = { ...p, name: next };
        setName(next);
      }
      setRenaming(false);
    } catch (err) {
      setRenameError(
        interrupted(err)
          ? "Connection interrupted"
          : err instanceof Error
            ? err.message
            : String(err),
      );
    } finally {
      setSavingRename(false);
    }
  }
  async function saveFile() {
    await flush();
    const p = record.current;
    if (!p.handle || p.protected) {
      download(room ? room.title : p.name, snapshot());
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
      download(room ? room.title : p.name, snapshot());
      set(
        e instanceof Error ? e.message : "Could not save. Downloaded a copy.",
      );
    }
  }
  useEffect(() => {
    if (!room) return;
    room.notify = () => render((n) => n + 1);
    room.watch();
    return () => {
      room.notify = () => {};
      room.close();
    };
  }, [room]);
  useEffect(() => {
    if (!editor) return;
    if (room) {
      room.editor = editor;
      room.beforeRemote = async () => {
        await flush();
        if (failed.current) throw Error("Saving failed");
      };
    }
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
      if (room) {
        room.editor = undefined;
        room.beforeRemote = undefined;
      }
      mq.removeEventListener("change", change);
      window.removeEventListener("keydown", key, true);
      document.removeEventListener("visibilitychange", blur);
      clearTimeout(timer.current);
    };
  }, [editor, locked, room]);
  if (room?.error)
    return (
      <main className="empty join">
        <p role="alert">{t(room.error)}</p>
        {room.error === "Sign in to Flowcy" && (
          <button className="primary" onClick={login}>
            {t("Sign In")}
          </button>
        )}
        <button onClick={leave}>
          <ArrowLeft size={17} />
          {t("Projects")}
        </button>
      </main>
    );
  return (
    <div className="editor">
      <header>
        <button
          disabled={sharing}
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
        <b className="editorTitle">{title}</b>
        {canRename && (
          <button
            className="editorRename"
            aria-label={t("Rename Drawing")}
            title={t("Rename Drawing")}
            disabled={sharing || (!!room && (!room.writable || room.offline))}
            onClick={() => {
              setDraftName(title);
              setRenameError("");
              setRenaming(true);
            }}
          >
            <Pencil size={15} />
          </button>
        )}
        <small>
          {t(
            room
              ? room.status
              : sharing
                ? "Connecting…"
                : locked
                  ? "View only"
                  : status || "Saved locally",
          )}
          {room && locked && " · " + t("View only")}
        </small>
        <button
          aria-label={t("Download drawing")}
          title={t("Download drawing")}
          onClick={() => download(title, snapshot())}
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
          <button
            aria-label={t("Agent")}
            aria-expanded={!!agent}
            onClick={() => panel(!agent)}
          >
            <Sparkles />
            <span>{t("Agent")}</span>
          </button>
        )}
        {!project.protected && (
          <button
            className="primary"
            disabled={!editor || sharing}
            aria-label={t(room ? "Members" : "Share")}
            aria-expanded={share}
            onClick={shareDrawing}
          >
            <Share2 />
            <span>{t(room ? "Members" : "Share")}</span>
          </button>
        )}
      </header>
      {sharing && (
        <div role="status" className="liveNotice">
          {t("Connecting…")}
        </div>
      )}
      {shareError && (
        <div role="alert" className="liveNotice">
          {t(shareError)}
          {shareError === "Sign in to Flowcy" && (
            <button className="primary" onClick={login}>
              {t("Sign In")}
            </button>
          )}
          <button onClick={() => setShareError("")}>{t("Close")}</button>
        </div>
      )}
      {room && (
        <SharingControls
          room={room}
          open={share}
          close={() => toggle(false)}
          autoInvite={!initialRoom}
        />
      )}
      {failed.current && (
        <div role="alert" className="saveError">
          {t(status)}{" "}
          <button onClick={() => download(title, snapshot())}>
            {t("Download backup")}
          </button>
        </div>
      )}
      <div
        className="workbench"
        onPointerDown={() => {
          if (share) toggle(false);
        }}
      >
        <div className="canvas">
          <Excalidraw
            langCode={language}
            name={title}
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
          {room && editor && <RoomPointers room={room} editor={editor} />}
        </div>
        {agent !== undefined && editor && !locked && (
          <Agent
            key={project.id}
            open={agent}
            signature={signature}
            snapshot={snapshot}
            editor={editor}
            onCatalog={setCatalog}
            project={{ ...project, name: title }}
            close={() => {
              sessionStorage.removeItem("agent");
              panel(false);
            }}
          />
        )}
      </div>
      {renaming && (
        <Dialog
          name="Rename Drawing"
          close={() => {
            if (!savingRename) setRenaming(false);
          }}
        >
          <form className="stack" onSubmit={submitRename}>
            <label htmlFor="drawingName">{t("Drawing name")}</label>
            <input
              id="drawingName"
              autoFocus
              required
              value={draftName}
              disabled={savingRename}
              placeholder={t("Drawing name")}
              onChange={(e) => setDraftName(e.target.value)}
              onFocus={(e) => e.target.select()}
            />
            {renameError && <p role="alert">{t(renameError)}</p>}
            <footer>
              <button
                type="button"
                disabled={savingRename}
                onClick={() => setRenaming(false)}
              >
                {t("Cancel")}
              </button>
              <button
                className="primary"
                disabled={savingRename || !draftName.trim()}
              >
                {t("Rename")}
              </button>
            </footer>
          </form>
        </Dialog>
      )}
      {styles && (
        <Styles
          catalog={catalog}
          save={saveStyles}
          close={() => showStyles(false)}
        />
      )}
    </div>
  );
}
