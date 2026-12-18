import { language, t } from "../lib/i18n";
import Welcome from "./Welcome";
import { useEffect, useRef, useState, type ReactNode } from "react";
import {
  FolderPlus,
  ArrowUpRight,
  ChevronRight,
  UserCircle,
  Folder,
  Grid2X2,
  History,
  Plus,
  Menu,
  FolderOpen,
  X,
  Link2,
  LockKeyhole,
  Trash2,
  Users,
  Search,
  Ellipsis,
  Check,
  Files,
  Play,
} from "lucide-react";
import {
  type Project,
  type Label,
  type Item,
  type Scene,
  db,
  create,
  metadata,
  renameProject,
  id,
  discard,
  readFile,
  download,
  fingerprint,
  folderFiles,
} from "../lib/projects";
import { preview } from "../lib/thumbnails";
import Editor from "./Editor";
import { JoinRoom, RoomEntry, Rooms } from "./Rooms";
import { api, login, HttpFailure, syncPending, interrupted } from "../lib/collaboration/client";
import { rememberAccount, localScene } from "../lib/collaboration/storage";

type AccountProfile = { user: string; picture?: string };

function elapsed(time: number) {
  const d = (Date.now() - time) / 1000;
  return d < 60
    ? t("Just now")
    : d < 3600
      ? Math.floor(d / 60) + t("m ago")
      : d < 86400
        ? Math.floor(d / 3600) + t("h ago")
        : d < 604800
          ? Math.floor(d / 86400) + t("d ago")
          : new Date(time).toLocaleDateString();
}
export function Dialog({
  name,
  close,
  children,
}: {
  name: string;
  close: () => void;
  children: ReactNode;
}) {
  const ref = useRef<HTMLDialogElement>(null);
  useEffect(() => {
    const el = ref.current!;
    el.showModal();
    return () => el.close();
  }, []);
  return (
    <dialog
      ref={ref}
      className={name === "Welcome" ? "welcome" : undefined}
      onCancel={close}
      aria-label={t(name)}
    >
      {name !== "Welcome" && (
        <header>
          <h2>{t(name)}</h2>
          <button aria-label={t("Close")} onClick={close}>
            <X />
          </button>
        </header>
      )}
      {children}
    </dialog>
  );
}
function Thumbnail({ p }: { p: Project }) {
  const ref = useRef<HTMLDivElement>(null),
    [state, set] = useState("Loading");
  useEffect(() => {
    const ctrl = new AbortController();
    let url = "";
    const observer = new IntersectionObserver(
      (entries) => {
        if (entries.some((e) => e.isIntersecting)) {
          observer.disconnect();
          preview(p, ctrl.signal)
            .then((blob) => {
              if (!ctrl.signal.aborted)
                set(blob ? (url = URL.createObjectURL(blob)) : "Blank drawing");
            })
            .catch(() => set("Preview unavailable"));
        }
      },
      { rootMargin: "120px" },
    );
    observer.observe(ref.current!);
    return () => {
      ctrl.abort();
      observer.disconnect();
      if (url) URL.revokeObjectURL(url);
    };
  }, [p.id, p.rev]);
  return (
    <div ref={ref} className="thumbnail">
      {state.startsWith("blob:") ? (
        <img src={state} alt={p.name + t(" preview")} />
      ) : (
        <small>{t(state)}</small>
      )}
      {p.protected && (
        <small className="badge">{t("Protected · Partial")}</small>
      )}
    </div>
  );
}
export default function Studio() {
  const [projects, setProjects] = useState<Project[]>([]),
    [labels, setLabels] = useState<Label[]>([]),
    [events, setEvents] = useState<Item[]>([]);
  const [view, select] = useState("Projects"),
    [q, search] = useState(""),
    [busy, status] = useState(""),
    [error, fail] = useState("");
  const [modal, show] = useState(""),
    [input, setInput] = useState(""),
    [target, choose] = useState<Project>(),
    [group, chooseGroup] = useState<Label>(),
    [multi, setMulti] = useState<string[]>([]);
  const [current, edit] = useState<{ project: Project; scene: Scene }>(),
    [drawer, toggle] = useState(false),
    [ready, loaded] = useState(false);
  const folder = useRef<HTMLInputElement>(null),
    file = useRef<HTMLInputElement>(null),
    find = useRef<HTMLInputElement>(null);
  const [profile, setProfile] = useState<AccountProfile | null>();
  const account = profile === null ? "" : profile?.user;
  const [invite, navigate] = useState(() =>
    location.pathname.startsWith("/r/") ? location.pathname.split("/")[2] : "",
  );
  const label = labels.find((l) => l.id === view);
  async function refresh() {
    const d = await db(),
      list = await d.getAll("projects");
    const keep = [];
    for (const item of list)
      if (item.trash && item.trash < Date.now() - 30 * 86400000)
        await discard(item);
      else keep.push(item);
    setProjects(keep.sort((a, b) => b.modified - a.modified));
    setLabels(await d.getAll("labels"));
    setEvents((await d.getAll("activity")).sort((a, b) => b.time - a.time));
  }
  async function run(action: () => Promise<unknown>, message = "Updating…") {
    status(message);
    fail("");
    try {
      await action();
      await refresh();
    } catch (err) {
      fail(err instanceof Error ? err.message : String(err));
    } finally {
      status("");
    }
  }
  useEffect(() => {
    document.documentElement.lang = language;
    if (process.env.NODE_ENV === "production" && navigator.serviceWorker) {
      void navigator.serviceWorker
        .register("/offline.js")
        .then(() => navigator.serviceWorker.ready)
        .then((worker) =>
          worker.active?.postMessage({
            assets: performance
              .getEntriesByType("resource")
              .map((resource) => resource.name),
          }),
        )
        .catch(() => {});
    }
  }, []);
  useEffect(() => {
    if (invite || current) return;
    let cancelled = false;
    const account = async () => {
      try {
        const profile = await api<AccountProfile>("me");
        if (cancelled) return;
        rememberAccount(profile.user);
        setProfile(profile);
      } catch (e) {
        if (cancelled) return;
        if (e instanceof HttpFailure && e.status === 401) rememberAccount();
        const user = interrupted(e) && localStorage.getItem("flowcydraw.account");
        setProfile(user ? { user } : null);
      }
    };
    void account();
    window.addEventListener("online", account);
    return () => {
      cancelled = true;
      window.removeEventListener("online", account);
    };
  }, [invite, current]);
  useEffect(() => {
    // Reconnect closed rooms even while another drawing is open. A periodic
    // retry also covers service outages that never fired an online event.
    const replay = () => void syncPending().catch(() => {});
    replay();
    window.addEventListener("online", replay);
    const retry = window.setInterval(replay, 30000);
    return () => {
      window.removeEventListener("online", replay);
      clearInterval(retry);
    };
  }, [invite, current]);
  useEffect(() => {
    if (invite) return;
    run(async () => {
      const openID = new URLSearchParams(location.search).get("drawing");
      const p = openID && (await (await db()).get("projects", openID));
      if (p) await open(p);
      else if (!localStorage.welcomed) show("Welcome");
      loaded(true);
    }, "Loading Projects…");
  }, [invite]);
  useEffect(() => {
    function keys(e: KeyboardEvent) {
      if (!(e.metaKey || e.ctrlKey) || current || invite || modal) return;
      const k = e.key.toLowerCase();
      if (k === "f" || (k === "o" && e.shiftKey)) {
        e.preventDefault();
        find.current?.focus();
      }
      if (k === "n") {
        e.preventDefault();
        start();
      }
    }
    addEventListener("keydown", keys);
    return () => removeEventListener("keydown", keys);
  });
  async function sceneFor(p: Project) {
    const scene = p.room
      ? await localScene(p.room)
      : await (await db()).get("scenes", p.id);
    if (!scene) throw Error("Drawing unavailable");
    return scene;
  }
  function openRoom(path: string) {
    show("");
    toggle(false);
    history.replaceState(null, "", path);
    navigate(path.slice(3));
  }
  async function open(p: Project) {
    if (p.room) {
      await metadata({ ...p, visited: Date.now() }, "Opened");
      openRoom("/r/room-" + p.room);
      return;
    }
    let scene = await (await db()).get("scenes", p.id);
    if (!scene) throw Error("Drawing unavailable");
    if (p.handle) {
      try {
        const f = await p.handle.getFile(),
          hash = await fingerprint(f);
        if (hash !== p.hash) {
          const changed = await readFile(f);
          if (
            !confirm(
              t(
                "This file changed outside FlowcyDraw. Open the current version and keep your previous drawing as a separate copy?",
              ),
            )
          )
            return;
          await create(p.name + t(" backup"), scene);
          p = await metadata(
            { ...p, hash, modified: f.lastModified, rev: id() },
            "Refreshed",
            changed,
            p.rev,
          );
          scene = changed;
        }
      } catch (e) {
        if (
          !confirm(
            t(
              "Can't open the selected file. Continue with an independent browser copy?",
            ),
          )
        )
          return;
        p = await create(p.name + t(" copy"), scene);
      }
    }
    p = await metadata({ ...p, visited: Date.now() }, "Opened");
    history.replaceState(null, "", "/?drawing=" + p.id);
    edit({ project: p, scene });
  }
  function start() {
    show("");
    run(
      async () => open(await create(t("Untitled scene"), undefined, label?.id)),
      "Creating drawing…",
    );
  }
  async function importFiles(
    files: File[],
    single = false,
    handle?: FileSystemFileHandle,
    destination = label?.id,
  ) {
    const failures: string[] = [];
    for (const [i, f] of files.entries()) {
      if (!f.name.toLowerCase().endsWith(".excalidraw")) continue;
      status(t("Reading ") + (i + 1) + t(" of ") + files.length);
      try {
        if (handle) {
          const old = await Promise.all(
            projects.map(async (p) =>
              p.handle && (await p.handle.isSameEntry(handle)) ? p : null,
            ),
          );
          const existing = old.find((p) => p);
          if (existing) {
            await open(existing);
            continue;
          }
        }
        const p = await create(
          f.name.slice(0, -11),
          await readFile(f),
          destination,
          f,
          handle,
        );
        if (single) await open(p);
      } catch (e) {
        failures.push(f.name);
      }
    }
    if (failures.length)
      fail(t("Could not read ") + failures.slice(0, 4).join(", "));
  }
  function pick() {
    const api = window as Window & {
      showOpenFilePicker?: () => Promise<FileSystemFileHandle[]>;
    };
    if (!api.showOpenFilePicker) {
      file.current?.click();
      return;
    }
    run(async () => {
      try {
        const [h] = await api.showOpenFilePicker!();
        await importFiles([await h.getFile()], true, h);
      } catch (e) {
        if ((e as DOMException).name !== "AbortError") throw e;
      }
    }, "Opening…");
  }
  function go(name: string) {
    select(name);
    search("");
    toggle(false);
    setMulti([]);
  }
  function dialog(name: string, p?: Project, l?: Label) {
    setInput(l?.name ?? p?.name ?? "");
    choose(p);
    chooseGroup(l);
    show(name);
  }
  async function assign(ids: string[], l: string, remove = false) {
    for (const p of projects.filter((p) => ids.includes(p.id)))
      await metadata(
        {
          ...p,
          labels: remove
            ? p.labels.filter((i) => i !== l)
            : Array.from(new Set([...p.labels, l])),
        },
        remove ? "Removed from collection" : "Added to collection",
      );
    setMulti([]);
  }
  function drop(e: React.DragEvent, dest?: string) {
    e.preventDefault();
    const ids = e.dataTransfer.getData("application/flowcydraw");
    if (ids && dest) run(() => assign(ids.split(","), dest));
    else if (!ids) {
      const files = Array.from(e.dataTransfer.files),
        all = folderFiles(e.dataTransfer.items);
      run(async () => {
        const paths = await all;
        await importFiles(paths.length ? paths : files, false, undefined, dest);
      });
    }
  }
  function section(title: string, data: Project[], row = false) {
    if (!data.length) return null;
    return (
      <section>
        <h2>{label && !q ? title : t(title)}</h2>
        <div className={row ? "cards row" : "cards"}>
          {data.map((p) => (
            <article
              key={p.id}
              className={multi.includes(p.id) ? "selected" : ""}
              draggable
              onDragStart={(e) =>
                e.dataTransfer.setData(
                  "application/flowcydraw",
                  (multi.includes(p.id) ? multi : [p.id]).join(","),
                )
              }
            >
              <button
                className="card"
                onClick={(e) => {
                  if (e.metaKey || e.shiftKey || e.ctrlKey || multi.length)
                    setMulti(
                      multi.includes(p.id)
                        ? multi.filter((i) => i !== p.id)
                        : [...multi, p.id],
                    );
                  else if (p.trash) dialog("Drawing actions", p);
                  else run(() => open(p), "Opening…");
                }}
              >
                <Thumbnail p={p} key={p.rev} />
                <b>{p.name}</b>
                <small title={p.source}>
                  {p.room
                    ? t("Shared")
                    : p.handle
                      ? t("Linked file")
                      : t("This browser")}{" "}
                  ·{" "}
                  {elapsed(title.includes("Visited") ? p.visited! : p.modified)}
                </small>
              </button>
              <button
                aria-label={t("Actions for ") + p.name}
                className="options"
                onClick={() => dialog("Drawing actions", p)}
              >
                <Ellipsis />
              </button>
            </article>
          ))}
        </div>
      </section>
    );
  }
  function nav(name: string, icon: ReactNode, key = name) {
    return (
      <button
        className={view === key ? "active" : ""}
        key={key}
        onClick={() => go(key)}
      >
        {icon}
        {key === name ? t(name) : name}
      </button>
    );
  }
  function welcome(draw = false) {
    localStorage.welcomed = "yes";
    show("");
    if (draw) start();
  }
  if (invite)
    return (
      <RoomEntry
        key={invite}
        invitation={invite}
        leave={() => {
          history.replaceState(null, "", "/");
          navigate("");
        }}
      />
    );
  if (current)
    return (
      <Editor
        {...current}
        leave={() => {
          edit(undefined);
          history.replaceState(null, "", "/");
          run(refresh, "");
        }}
      />
    );
  const all = projects.filter(
    (p) =>
      !!p.trash === (view === "Trash") &&
      (view !== "Private" || !p.room) &&
      (!label || p.labels.includes(view)) &&
      [
        p.name,
        p.search,
        ...labels.filter((l) => p.labels.includes(l.id)).map((l) => l.name),
      ]
        .join(" ")
        .toLowerCase()
        .includes(q.toLowerCase()),
  );
  const activity = (
    <aside className="activity">
      <h2>{t("Recent Activity")}</h2>
      {!events.length && (
        <small>{t("Your edits and visits will appear here.")}</small>
      )}
      {events.slice(0, 36).map((e, i) => {
        const p = projects.find((p) => p.id === e.project);
        if (!p) return null;
        const date = new Date(e.time).toDateString();
        return (
          <div key={e.id}>
            {(!i || date !== new Date(events[i - 1].time).toDateString()) && (
              <h4>
                {date === new Date().toDateString()
                  ? t("Today")
                  : new Date(e.time).toLocaleDateString(language)}
              </h4>
            )}
            <button disabled={!!p.trash} onClick={() => run(() => open(p))}>
              <span className="avatar">{language === "en" ? "Y" : "我"}</span>
              <div>
                {t("You " + e.action.toLowerCase())}
                <b>{p.name}</b>
                <small>
                  {new Date(e.time).toLocaleTimeString([], {
                    hour: "numeric",
                    minute: "2-digit",
                  })}
                </small>
              </div>
            </button>
          </div>
        );
      })}
    </aside>
  );
  return (
    <main
      className="library"
      onDragOver={(e) => e.preventDefault()}
      onDrop={(e) => drop(e, label?.id)}
    >
      <input
        hidden
        type="file"
        accept=".excalidraw"
        ref={file}
        onChange={(e) => {
          const files = Array.from(e.target.files ?? []);
          run(() => importFiles(files, true));
          e.target.value = "";
        }}
      />
      <input
        hidden
        type="file"
        multiple
        ref={folder}
        {...{ webkitdirectory: "" }}
        onChange={(e) => {
          const files = Array.from(e.target.files ?? []);
          run(() => importFiles(files));
          e.target.value = "";
        }}
      />
      {drawer && (
        <button
          className="scrim"
          onClick={() => toggle(false)}
          aria-label={t("Dismiss")}
        />
      )}
      <aside className={"side " + (drawer ? "shown" : "")}>
        <nav className="sideMenu">
          <div className="brand">
            <img src="/icon.png" alt="" />
            FlowcyDraw
          </div>
          <button className="primary" onClick={start}>
            <Plus /> {t("Start Drawing")}
          </button>
          <button onClick={pick}>
            <FolderOpen />
            {t("Open Drawing")}
          </button>
          <button onClick={() => folder.current?.click()}>
            <FolderPlus />
            {t("Add Folder")}
          </button>
          <button onClick={() => dialog("Join Room")}>
            <Link2 />
            {t("Join Room")}
          </button>
          <h4>{t("Library")}</h4>
          {nav("Projects", <Grid2X2 />)}
          {nav("All Projects", <Files />)}
          {nav("Private", <LockKeyhole />)}
          {nav("Shared", <Users />)}
          {nav("Recent Activity", <History />)}
          {nav("Trash", <Trash2 />)}
          <h4>
            {t("Collections")}{" "}
            <button
              aria-label={t("New Collection")}
              onClick={() => dialog("New Collection")}
            >
              <Plus />
            </button>
          </h4>
          {labels.map((l) => (
            <div
              className="group"
              key={l.id}
              onDragOver={(e) => e.preventDefault()}
              onDrop={(e) => {
                e.stopPropagation();
                drop(e, l.id);
              }}
            >
              {nav(l.name, <Folder />, l.id)}
              <button
                aria-label={t("Collection actions")}
                onClick={() => dialog("Manage Collection", undefined, l)}
              >
                <Ellipsis />
              </button>
            </div>
          ))}
          <div className="push" />
          <button onClick={() => show("Welcome")}>
            <Play />
            {t("Replay Welcome")}
          </button>
          <button onClick={() => show("Import a drawing")}>
            <ArrowUpRight />
            {t("Import as Copy")}
          </button>
        </nav>
        <div className="accountFooter">
          <h4>{t("Account")}</h4>
          <button
            className="sidebarAccount"
            disabled={account === undefined}
            onClick={() => dialog("Account")}
          >
            {profile ? (
              <span className="accountAvatar" aria-hidden="true">
                {Array.from(profile.user)[0]?.toUpperCase()}
                {profile.picture && (
                  <img
                    src={profile.picture}
                    alt=""
                    referrerPolicy="no-referrer"
                    onError={(event) => (event.currentTarget.hidden = true)}
                  />
                )}
              </span>
            ) : (
              <UserCircle />
            )}
            <span>
              {account === undefined
                ? t("Checking account…")
                : account || t("Sign In")}
            </span>
            <ChevronRight />
          </button>
        </div>
      </aside>
      <div className="content">
        <header>
          <button
            className="mobile"
            aria-label={t("Navigation")}
            onClick={() => toggle(true)}
          >
            <Menu />
          </button>
          <h1>{label?.name ?? t(view)}</h1>
          <label className="search">
            <Search />
            <input
              type="search"
              ref={find}
              value={q}
              onChange={(e) => search(e.target.value)}
              placeholder={t("Search")}
              aria-label={t("Search drawings")}
            />
          </label>
          <button className="primary" onClick={start}>
            <Plus />
            <span>{t("Start Drawing")}</span>
          </button>
        </header>
        <div className="columns">
          <div className="desk">
            {view === "Recent Activity" ? (
              activity
            ) : view === "Shared" ? (
              <Rooms open={openRoom} />
            ) : (
              <>
                {multi.length > 0 && (
                  <button
                    className="primary"
                    onClick={() => dialog("Add to Collection")}
                  >
                    {t("Add")} {multi.length} {t("to Collection")}
                  </button>
                )}
                {view === "Projects" &&
                  !q &&
                  section(
                    "Recently Modified by You",
                    all
                      .filter((p) => p.edited)
                      .sort((a, b) => b.edited! - a.edited!)
                      .slice(0, 8),
                    true,
                  )}
                {view === "Projects" &&
                  !q &&
                  section(
                    "Recently Visited by You",
                    all
                      .filter((p) => p.visited)
                      .sort((a, b) => b.visited! - a.visited!)
                      .slice(0, 8),
                    true,
                  )}
                {section(
                  q
                    ? "Search results"
                    : (label?.name ??
                        (view === "Projects" ? "All Projects" : view)),
                  all,
                )}
                {ready && !all.length && (
                  <div className="empty">
                    <img src="/icon.png" width="90" alt="" />
                    <h2>
                      {q
                        ? t("No matching drawings")
                        : view === "Trash"
                          ? t("Trash is empty")
                          : view === "Projects"
                            ? t("Your ideas start here")
                            : t("No drawings here yet")}
                    </h2>
                    {!q && view !== "Trash" && (
                      <>
                        <p>
                          {t(
                            "Drop a drawing or a folder of .excalidraw files here.",
                          )}
                        </p>
                        <div className="flex">
                          <button onClick={pick}>
                            <FolderOpen />
                            {t("Open Drawing")}
                          </button>
                          <button className="primary" onClick={start}>
                            <Plus />
                            {t("Start Drawing")}
                          </button>
                        </div>
                      </>
                    )}
                  </div>
                )}
              </>
            )}
          </div>
          {view !== "Recent Activity" && activity}
        </div>
      </div>
      {modal && (
        <Dialog
          name={modal}
          close={() => (modal === "Welcome" ? welcome() : show(""))}
        >
          {modal === "Account" ? (
            <div className="stack">
              {account ? (
                <>
                  <b>{account}</b>
                  <button
                    onClick={() => {
                      if (!confirm(t("Sign out of FlowcyDraw?"))) return;
                      show("");
                      run(async () => {
                        await api("logout", {});
                        rememberAccount();
                        setProfile(null);
                        sessionStorage.clear();
                        location.href = "/";
                      }, "Signing out…");
                    }}
                  >
                    {t("Sign Out")}
                  </button>
                </>
              ) : (
                <>
                  <p>
                    {t(
                      "Sign in for shared rooms and Flowcy Agent. Your personal drawings stay in this browser.",
                    )}
                  </p>
                  <button className="primary" onClick={login}>
                    {t("Continue with Flowcy")}
                  </button>
                </>
              )}
            </div>
          ) : modal === "Join Room" ? (
            <JoinRoom account={account} open={openRoom} />
          ) : modal === "Welcome" ? (
            <Welcome done={welcome} />
          ) : modal === "Import a drawing" ? (
            <>
              <p>
                {t(
                  "In excalidraw.com, choose Save to disk from the main menu. Choose the .excalidraw file here to make an independent browser copy.",
                )}
              </p>
              <button
                className="primary"
                onClick={() => {
                  show("");
                  file.current?.click();
                }}
              >
                {t("Choose Drawing")}
              </button>
            </>
          ) : modal === "Drawing actions" && target ? (
            <div className="stack">
              <b>{target.name}</b>
              <small>{target.source ?? t("Saved in this browser")}</small>
              {target.trash ? (
                <>
                  <button
                    onClick={() => {
                      show("");
                      run(() =>
                        metadata({ ...target, trash: undefined }, "Restored"),
                      );
                    }}
                  >
                    {t("Restore")}
                  </button>
                  <button
                    className="danger"
                    onClick={() => {
                      if (confirm(t("Permanently delete this browser copy?"))) {
                        show("");
                        run(() => discard(target));
                      }
                    }}
                  >
                    {t("Delete Now")}
                  </button>
                </>
              ) : (
                <>
                  <button
                    onClick={() => {
                      show("");
                      run(() => open(target));
                    }}
                  >
                    {t("Open")}
                  </button>
                  {!target.room && (
                    <button onClick={() => show("Rename Drawing")}>
                      {t("Rename")}
                    </button>
                  )}
                  <button
                    onClick={() => {
                      show("");
                      run(async () =>
                        create(
                          target.name + t(" copy"),
                          await sceneFor(target),
                        ),
                      );
                    }}
                  >
                    {t("Duplicate")}
                  </button>
                  <button onClick={() => show("Add to Collection")}>
                    {t("Add to Collection")}
                  </button>
                  <button
                    onClick={() => {
                      show("");
                      run(async () =>
                        download(target.name, await sceneFor(target)),
                      );
                    }}
                  >
                    {t("Download .excalidraw")}
                  </button>
                  <button
                    className="danger"
                    onClick={() => {
                      if (
                        confirm(
                          target.handle
                            ? t(
                                "Forget this link and cached copy? The file stays on disk.",
                              )
                            : t("Keep this drawing in Trash for 30 days?"),
                        )
                      ) {
                        show("");
                        run(() =>
                          target.handle
                            ? discard(target)
                            : metadata(
                                { ...target, trash: Date.now() },
                                "Moved to Trash",
                              ),
                        );
                      }
                    }}
                  >
                    {target.handle
                      ? t("Remove from Projects")
                      : t("Move to Trash")}
                  </button>
                </>
              )}
            </div>
          ) : modal === "Add to Collection" ? (
            <>
              {labels.map((l) => {
                const on = target?.labels.includes(l.id);
                return (
                  <button
                    key={l.id}
                    onClick={() => {
                      show("");
                      run(() => assign(target ? [target.id] : multi, l.id, on));
                    }}
                  >
                    {on ? <Check /> : <Folder />}
                    {l.name}
                  </button>
                );
              })}
              <button
                onClick={() => {
                  setInput("");
                  show("New Collection");
                }}
              >
                <Plus />
                {t("New Collection")}
              </button>
            </>
          ) : (
            <form
              onSubmit={(e) => {
                e.preventDefault();
                const name = input.trim();
                if (!name) return;
                show("");
                run(async () => {
                  if (modal === "Rename Drawing" && target) {
                    await renameProject(target, name);
                    return;
                  }
                  const l = { name, id: group?.id ?? id() };
                  await (await db()).put("labels", l);
                  if (target || multi.length)
                    await assign(target ? [target.id] : multi, l.id);
                  go(l.id);
                });
              }}
            >
              <input
                autoFocus
                required
                placeholder={t("Name")}
                value={input}
                onChange={(e) => setInput(e.target.value)}
              />
              <footer>
                {group && (
                  <button
                    type="button"
                    className="danger"
                    onClick={() => {
                      if (
                        confirm(
                          t("Delete collection and keep all its drawings?"),
                        )
                      ) {
                        show("");
                        run(async () => {
                          await assign(
                            projects
                              .filter((p) => p.labels.includes(group.id))
                              .map((p) => p.id),
                            group.id,
                            true,
                          );
                          await (await db()).delete("labels", group.id);
                          go("Projects");
                        });
                      }
                    }}
                  >
                    {t("Delete Collection")}
                  </button>
                )}
                <button className="primary">{t("Save")}</button>
              </footer>
            </form>
          )}
          {error && <p>{t(error)}</p>}
        </Dialog>
      )}
      {(busy || error) && !modal && (
        <button className="toast" onClick={() => fail("")}>
          {t(error || busy)}
        </button>
      )}
    </main>
  );
}
