import {
  identity,
  vault,
  rememberAccount,
  readCopy,
  saveCopy,
  prepareBatch,
  type Identity,
  type Batch,
} from "./storage";
import { portableElement, restoreStyle } from "../styleElements";
import {
  reconcileElements,
  restoreElements,
  CaptureUpdateAction,
} from "@excalidraw/excalidraw";
import type {
  ExcalidrawImperativeAPI,
  Collaborator,
  SocketId,
} from "@excalidraw/excalidraw/types";
import type { RemoteExcalidrawElement } from "@excalidraw/excalidraw/data/reconcile";
import { type Scene, id } from "../projects";
import { seal, unseal, roomKey, wrap, unwrap } from "./crypto";

export class HttpFailure extends Error {
  constructor(public status: number) {
    super(
      status === 401
        ? "Sign in to Flowcy"
        : status === 403
          ? "Access denied or invitation expired"
          : "Connection interrupted",
    );
  }
}
export async function api<T>(path: string, payload?: object): Promise<T> {
  const response = await fetch("/api/" + path, {
    cache: "no-store",
    ...(payload
      ? {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify(payload),
        }
      : {}),
  });
  if (!response.ok) throw new HttpFailure(response.status);
  return response.json();
}
export const loginTo = (path: string) => {
  location.href = "/api/login?next=" + encodeURIComponent(path);
};
export const login = () => loginTo(location.pathname + location.search);
export type Member = {
  pub: string;
  role: string;
  device: string;
  user_id: string;
  name?: string;
};
export type State = {
  title: string;
  seq: number;
  epoch: number;
  envelope: string;
  role: string;
  members: Member[];
  invitationActive?: boolean;
  paused: number;
};
type Op = { body: string; client_id: string; client_seq: number; seq: number };
type History = { seq: number; start: number; snapshot: string; ops: Op[] };
export const interrupted = (e: unknown) =>
  e instanceof TypeError || (e instanceof HttpFailure && e.status >= 500);
export async function device() {
  try {
    const { user } = await api<{ user: string }>("me");
    rememberAccount(user);
    const me = await identity(user);
    const { name } = await api<{ name?: string }>("register", {
      device: me.device,
      pub: me.pub,
    });
    return { ...me, name };
  } catch (e) {
    if (e instanceof HttpFailure && e.status === 401) rememberAccount();
    if (interrupted(e)) return identity();
    throw e;
  }
}
let syncingPending = false;
// Replay this device's edits after a browser restart or network outage.
export async function syncPending() {
  if (syncingPending || !navigator.onLine) return;
  syncingPending = true;
  try {
    // The active editor manages its own outbox and in-progress gestures.
    const active = (room: string) => location.pathname === "/r/room-" + room;
    const keys = (await (await vault()).getAllKeys("queue")).filter(
      (key) => !active(key.split("/")[0]),
    );
    if (!keys.length) return;
    const me = await device();
    const rooms = new Set<string>();
    for (const key of keys) {
      const [room, owner] = key.split("/");
      if (owner === me.device) rooms.add(room);
    }
    for (const id of rooms) {
      if (active(id)) continue;
      const live = new LiveRoom(id, me);
      try {
        await live.connect();
      } catch (e) {
        // A revoked or unreadable room must not block the other drawings.
        if (e instanceof HttpFailure && e.status === 401) break;
      } finally {
        live.close();
      }
    }
  } finally {
    syncingPending = false;
  }
}
export async function startRoom(title: string, scene: Scene) {
  const owner = await device(),
    room = id(),
    key = await roomKey(),
    envelope = await wrap(
      key,
      owner.keys,
      owner.pub,
      room + "/1/key/" + owner.device,
    ),
    encryptedTitle = await seal(key, room + "/1/title", title);
  await api("create", {
    room,
    device: owner.device,
    title: encryptedTitle,
    body: await seal(key, room + "/1/snapshot/0", scene),
    envelope,
  });
  const live = new LiveRoom(room, owner);
  live.state = {
    title: encryptedTitle,
    role: "owner",
    seq: 0,
    paused: 0,
    epoch: 1,
    envelope,
    members: [
      {
        device: owner.device,
        pub: owner.pub,
        user_id: owner.user,
        name: owner.name,
        role: "owner",
      },
    ],
  };
  live.seq = 0;
  live.key = key;
  live.title = title;
  live.scene = scene;
  await live.cache();
  return live;
}
export class LiveRoom {
  invitation?: string;
  seq = -1;
  key!: CryptoKey;
  state!: State;
  scene!: Scene;
  title = "";
  private cachedTitle = "";
  events?: EventSource;
  sendingPresence = false;
  editor?: ExcalidrawImperativeAPI;
  beforeRemote?: () => Promise<void>;
  client = id();
  counter = 0;
  last = 0;
  disposed = false;
  busy = false;
  checking = false;
  offline = false;
  syncing = false;
  active = false;
  status = "Connecting";
  error = "";
  pointerChanged = () => {};
  cursors = new Map<SocketId, Collaborator>();
  timers = new Map<SocketId, number>();
  notify = () => {};
  refresh?: number;
  constructor(
    public room: string,
    public me: Identity,
  ) {}
  get prefix() {
    return this.room + "/" + this.state.epoch + "/";
  }
  get writable() {
    return (
      !this.disposed &&
      !this.state.paused &&
      ["editor", "owner"].includes(this.state.role)
    );
  }
  call<T>(route: string, extra: object = {}) {
    return api<T>(route, {
      room: this.room,
      device: this.me.device,
      epoch: this.state?.epoch,
      ...extra,
    });
  }
  async cache(batch?: Batch) {
    const { epoch, envelope, members, role } = this.state;
    const title = this.title;
    await saveCopy(
      {
        room: this.room,
        device: this.me.device,
        seq: this.seq,
        epoch,
        envelope,
        owner: members.find((m) => m.role === "owner")!.pub,
      },
      this.key,
      { title, role, scene: this.scene },
      batch,
    );
    this.cachedTitle = title;
  }
  private async cacheTitle() {
    // A title change does not advance the scene sequence. Avoid caching a
    // partial page while catchUp is still assembling the drawing.
    if (
      !this.disposed &&
      !this.syncing &&
      this.seq >= this.state.seq &&
      this.cachedTitle !== this.title
    )
      await this.cache();
  }
  async rename(name: string) {
    if (!this.writable || this.state.role !== "owner")
      throw new HttpFailure(403);
    if (this.offline) throw Error("Connection interrupted");
    name = name.trim();
    if (!name || name === this.title) return;
    const { epoch, title: previousTitle } = this.state;
    const title = await seal(this.key, this.prefix + "title", name);
    try {
      await this.call("rename", { epoch, previousTitle, title });
    } catch (e) {
      if (!(e instanceof HttpFailure && e.status === 409)) throw e;
      await this.check();
      throw Error("Drawing changed. Try again.");
    }
    // A state notification can arrive before the response to our own write.
    if (this.state.title !== previousTitle || this.disposed) return;
    this.state.title = title;
    this.title = name;
    this.notify();
    // The server committed the name. The next poll retries a failed cache write.
    await this.cacheTitle().catch(() => {});
  }
  async connect() {
    try {
      this.state = await this.call<State>("state");
      if (this.state.role === "pending") {
        await this.forget();
        return false;
      }
      this.key = await unwrap(
        this.me.keys,
        this.state.envelope,
        this.prefix + "key/" + this.me.device,
        this.state.members.find((m) => m.role === "owner")!.pub,
      );
      this.title = await unseal(
        this.key,
        this.prefix + "title",
        this.state.title,
      );
      await this.flush();
      await this.catchUp();
    } catch (e) {
      if (e instanceof HttpFailure && e.status === 403) await this.forget();
      if (!interrupted(e)) throw e;
      const copy = await readCopy(this.me, this.room);
      if (!copy) throw e;
      this.state = {
        epoch: copy.epoch,
        envelope: copy.envelope,
        seq: copy.seq,
        role: copy.role,
        title: "",
        paused: 0,
        members: [{ role: "owner", pub: copy.owner, user_id: "", device: "" }],
      };
      this.scene = copy.scene;
      this.key = copy.key;
      this.title = copy.title;
      this.seq = copy.seq;
      this.offline = true;
    }
    return !this.disposed;
  }
  private onOnline = () => void this.check();
  private onOffline = () => {
    this.offline = true;
    this.status = "Offline · Saved on this device";
    this.notify();
  };
  watch() {
    // React may clean up and remount this effect on the same session.
    if (this.error) return;
    this.disposed = false;
    if (!this.offline) {
      this.status = "Live";
      this.connectEvents();
    } else this.onOffline();
    window.addEventListener("online", this.onOnline);
    window.addEventListener("offline", this.onOffline);
    this.refresh = window.setInterval(() => void this.check(), 1300);
    this.notify();
  }
  async check() {
    if (this.disposed || this.checking) return;
    this.checking = true;
    try {
      const invitation = this.invitation;
      const previousTitle = this.state.title;
      const state = await this.call<State>("state", { id: invitation });
      if (this.disposed) return;
      if (invitation === this.invitation && state.invitationActive === false)
        this.invitation = undefined;
      if (state.epoch !== this.state.epoch) {
        await this.beforeRemote?.();
        if (this.disposed || this.active) return;
        location.reload();
        return;
      }
      const title =
        state.title === previousTitle
          ? this.title
          : await unseal<string>(this.key, this.prefix + "title", state.title);
      // Do not roll back a rename that finished while this poll was in flight.
      if (this.disposed || this.state.title !== previousTitle) return;
      this.title = title;
      this.state = state;
      this.offline = false;
      this.notify();
      if (!this.events || this.events.readyState === EventSource.CLOSED)
        this.connectEvents();
      await this.flush();
      if (state.seq > this.seq) await this.catchUp();
      await this.cacheTitle();
      this.status = "Live";
      this.notify();
    } catch (e) {
      this.handle(e);
    } finally {
      this.checking = false;
    }
  }
  handle(e: unknown) {
    if (this.disposed) return;
    if (e instanceof HttpFailure && [401, 403].includes(e.status)) {
      this.close();
      this.error = e.message;
      this.cursors.clear();
      if (e.status === 403) void this.forget();
      else if (localStorage.getItem("flowcydraw.account") === this.me.user)
        rememberAccount();
    } else if (interrupted(e)) this.onOffline();
    else this.status = "Reconnecting…";
    this.notify();
  }
  async forget() {
    const db = await vault();
    await db.delete("copies", [this.me.device, this.room]);
    for (const key of await db.getAllKeys("queue"))
      if (key.startsWith(this.room + "/" + this.me.device + "/"))
        await db.delete("queue", key);
  }
  connectEvents() {
    const url = new URL("/api/events", location.href);
    url.searchParams.set("room", this.room);
    url.searchParams.set("device", this.me.device);
    const events = (this.events = new EventSource(url));
    events.onopen = () => {
      this.status = "Live";
      this.notify();
    };
    events.onerror = () => {
      this.status = this.offline
        ? "Offline · Saved on this device"
        : "Reconnecting…";
      this.notify();
    };
    events.onmessage = async ({ data }) => {
      if (this.disposed) return;
      if (data === "members") return this.check();
      if (!data.startsWith("p:")) {
        if (Number(data) > this.seq)
          this.catchUp().catch((e) => this.handle(e));
        return;
      }
      try {
        const { device, info } = await unseal<{
          device: SocketId;
          info: Collaborator;
        }>(this.key, this.prefix + "presence", data.slice(2));
        if (
          device === this.me.device ||
          this.disposed ||
          !info.pointer ||
          !Number.isFinite(info.pointer.x) ||
          !Number.isFinite(info.pointer.y)
        )
          return;
        this.cursors.set(device, info);
        this.pointerChanged();
        clearTimeout(this.timers.get(device));
        this.timers.set(
          device,
          window.setTimeout(() => {
            this.timers.delete(device);
            this.cursors.delete(device);
            this.pointerChanged();
          }, 6000),
        );
      } catch {}
    };
  }
  async pointer(info: Collaborator) {
    if (
      this.sendingPresence ||
      this.events?.readyState !== EventSource.OPEN ||
      Date.now() - this.last < 45
    )
      return;
    this.last = Date.now();
    const name =
      this.state.members.find((m) => m.device === this.me.device)?.name || "";
    this.sendingPresence = true;
    try {
      const body = await seal(this.key, this.prefix + "presence", {
        device: this.me.device,
        info: {
          ...info,
          username: name,
        },
      });
      if (!this.disposed) await this.call("presence", { body });
    } catch {
      // Cursor updates are ephemeral. The room check handles access errors.
    } finally {
      this.sendingPresence = false;
    }
  }
  async catchUp() {
    if (this.syncing || this.active || this.disposed) return;
    this.syncing = true;
    try {
      for (;;) {
        const data = await this.call<History>("history", { seq: this.seq });
        if (this.active || this.disposed) return;
        if (data.snapshot) {
          this.scene = await unseal(
            this.key,
            this.prefix + "snapshot/" + data.start,
            data.snapshot,
          );
          this.seq = data.start;
        }
        for (const op of data.ops) {
          if (op.seq !== this.seq + 1) throw Error("Gap in history");
          const remote = await unseal<Scene>(
            this.key,
            this.prefix + "op/" + op.client_id + "/" + op.client_seq,
            op.body,
          );
          if (this.active || this.disposed) return;
          // Save an edit still waiting on the debounce timer before marking
          // the reconciled drawing as received from another participant.
          await this.beforeRemote?.();
          if (this.active || this.disposed) return;
          const editor = this.editor;
          const elements = reconcileElements(
            editor?.getSceneElementsIncludingDeleted() ??
              restoreElements(this.scene.elements.flatMap(restoreStyle), null),
            restoreElements(
              remote.elements.flatMap(restoreStyle),
              null,
            ) as unknown as RemoteExcalidrawElement[],
            editor?.getAppState() ??
              ({} as ReturnType<ExcalidrawImperativeAPI["getAppState"]>),
          );
          this.scene = {
            ...this.scene,
            elements: elements.map(portableElement),
            files: { ...this.scene.files, ...remote.files },
          };
          this.seq = op.seq;
          if (editor) {
            editor.addFiles(Object.values(remote.files));
            editor.updateScene({
              elements,
              captureUpdate: CaptureUpdateAction.NEVER,
            });
          }
        }
        // Never replace a complete offline copy with a partial history page.
        if (data.seq <= this.seq) {
          await this.cache();
          return;
        }
        if (!data.ops.length) throw Error("Gap in history");
      }
    } finally {
      this.syncing = false;
    }
  }
  async send(scene: Scene) {
    if (!this.writable || this.disposed) return;
    const n = ++this.counter;
    const batch: Batch = {
      device: this.me.device,
      room: this.room,
      client: this.client,
      clientSeq: n,
      epoch: this.state.epoch,
      body: await seal(
        this.key,
        this.prefix + "op/" + this.me.device + "/" + this.client + "/" + n,
        scene,
      ),
    };
    if (batch.body.length > 4800000)
      throw Error("Room batch too large. Save a local copy.");
    this.scene = scene;
    await this.cache(batch);
    try {
      await this.flush();
    } catch (e) {
      // A rejected append may also mean the owner is rotating the key.
      // Recheck membership before discarding any local work.
      if (e instanceof HttpFailure && e.status === 403) void this.check();
      else this.handle(e);
    }
  }
  async flush() {
    if (this.busy || !this.writable || this.disposed) return;
    this.busy = true;
    try {
      const d = await vault();
      const owner = this.state.members.find((m) => m.role === "owner")!.pub;
      for (const key of await d.getAllKeys("queue")) {
        if (!key.startsWith(this.room + "/" + this.me.device + "/")) continue;
        const queued = await d.get("queue", key);
        if (!queued || queued.room !== this.room) continue;
        const batch = await prepareBatch(
          queued,
          this.me,
          owner,
          this.state.epoch,
          this.key,
        );
        if (!batch || !this.writable) continue;
        const receipt = await this.call<{ seq: number }>("append", batch);
        this.state.seq = Math.max(this.state.seq, receipt.seq);
        await d.delete("queue", key);
      }
    } finally {
      this.busy = false;
    }
  }
  async decline(m: Member) {
    await this.call("decline", { target: m.device });
    await this.check();
  }
  async approve(m: Member, role: string) {
    await this.call("approve", {
      target: m.device,
      role,
      envelope: await wrap(
        this.key,
        this.me.keys,
        m.pub,
        this.prefix + "key/" + m.device,
      ),
    });
    await this.check();
  }
  async rotate(target?: string) {
    await this.beforeRemote?.();
    if (target) await this.call("remove", { target });
    const state = await this.call<State>("state");
    if (state.epoch !== this.state.epoch)
      throw Error("Drawing changed. Try again.");
    // The room may have been renamed in another tab just before it paused.
    this.title = await unseal(this.key, this.prefix + "title", state.title);
    this.state = state;
    await this.catchUp();
    const epoch = this.state.epoch + 1,
      key = await roomKey(),
      prefix = this.room + "/" + epoch + "/",
      envelopes: Record<string, string> = {};
    for (const m of this.state.members.filter((m) => m.role !== "pending"))
      envelopes[m.device] = await wrap(
        key,
        this.me.keys,
        m.pub,
        prefix + "key/" + m.device,
      );
    await this.call("rotate", {
      epoch,
      seq: this.seq,
      body: await seal(key, prefix + "snapshot/" + this.seq, this.scene),
      title: await seal(key, prefix + "title", this.title),
      envelopes,
    });
    location.reload();
  }
  close() {
    this.disposed = true;
    this.events?.close();
    window.removeEventListener("online", this.onOnline);
    window.removeEventListener("offline", this.onOffline);
    clearInterval(this.refresh);
    this.timers.forEach((t) => clearTimeout(t));
    this.timers.clear();
    this.cursors.clear();
  }
}
