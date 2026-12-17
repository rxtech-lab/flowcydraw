import { openDB } from "idb";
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
import { seal, unseal, roomKey, wrap, unwrap, pub, pair } from "./crypto";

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
export const login = () => {
  location.href =
    "/api/login?next=" +
    encodeURIComponent(location.pathname + location.search);
};
export type Member = {
  pub: string;
  role: string;
  device: string;
  user_id: string;
};
export type State = {
  title: string;
  seq: number;
  epoch: number;
  envelope: string;
  role: string;
  members: Member[];
  paused: number;
};
type Op = { body: string; client_id: string; client_seq: number; seq: number };
type History = { seq: number; start: number; snapshot: string; ops: Op[] };
type Batch = {
  room: string;
  device: string;
  client: string;
  clientSeq: number;
  epoch: number;
  body: string;
};
const vault = () =>
  openDB("flowcydraw-devices", 1, {
    upgrade(d) {
      d.createObjectStore("keys");
      d.createObjectStore("queue");
    },
  });
export async function device() {
  const { user } = await api<{ user: string }>("me"),
    d = await vault();
  let row: { device: string; keys: CryptoKeyPair } | undefined = await d.get(
    "keys",
    user,
  );
  if (!row) {
    row = { device: id(), keys: await pair() };
    await d.put("keys", row, user);
  }
  const pubkey = await pub(row.keys);
  await api("register", { device: row.device, pub: pubkey });
  return { ...row, user, pub: pubkey };
}
type Identity = Awaited<ReturnType<typeof device>>;
export async function startRoom(title: string, scene: Scene) {
  const owner = await device(),
    room = id(),
    key = await roomKey();
  await api("create", {
    room,
    device: owner.device,
    title: await seal(key, room + "/1/title", title),
    body: await seal(key, room + "/1/snapshot/0", scene),
    envelope: await wrap(
      key,
      owner.keys,
      owner.pub,
      room + "/1/key/" + owner.device,
    ),
  });
  return room;
}
export class LiveRoom {
  seq = -1;
  key!: CryptoKey;
  state!: State;
  scene!: Scene;
  title = "";
  events?: EventSource;
  sendingPresence = false;
  editor?: ExcalidrawImperativeAPI;
  client = id();
  counter = 0;
  last = 0;
  disposed = false;
  busy = false;
  syncing = false;
  active = false;
  status = "Connecting";
  error = "";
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
    return !this.state.paused && ["editor", "owner"].includes(this.state.role);
  }
  call<T>(route: string, extra: object = {}) {
    return api<T>(route, {
      room: this.room,
      device: this.me.device,
      epoch: this.state?.epoch,
      ...extra,
    });
  }
  async connect() {
    this.state = await this.call<State>("state");
    if (this.state.role === "pending") return false;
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
    await this.catchUp();
    if (this.disposed) return false;
    this.connectEvents();
    this.refresh = window.setInterval(() => void this.check(), 1300);
    return true;
  }
  async check() {
    if (this.disposed) return;
    try {
      const state = await this.call<State>("state");
      if (state.epoch !== this.state.epoch) {
        location.reload();
        return;
      }
      this.state = state;
      if (this.events?.readyState === EventSource.CLOSED) this.connectEvents();
      await this.flush();
      if (state.seq > this.seq) await this.catchUp();
      this.notify();
    } catch (e) {
      this.handle(e);
    }
  }
  handle(e: unknown) {
    if (e instanceof HttpFailure && [401, 403].includes(e.status)) {
      this.close();
      this.error = e.message;
      this.cursors.clear();
      void this.clearQueue();
    } else this.status = "Reconnecting…";
    this.notify();
  }
  async clearQueue() {
    const db = await vault();
    for (const key of await db.getAllKeys("queue"))
      if (String(key).startsWith(this.room + "/" + this.me.device + "/"))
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
      this.status = "Reconnecting…";
      this.notify();
    };
    events.onmessage = async ({ data }) => {
      if (this.disposed) return;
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
        if (device === this.me.device) return;
        this.cursors.set(device, info);
        this.editor?.updateScene({ collaborators: new Map(this.cursors) });
        clearTimeout(this.timers.get(device));
        this.timers.set(
          device,
          window.setTimeout(() => {
            this.cursors.delete(device);
            this.editor?.updateScene({ collaborators: new Map(this.cursors) });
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
    const name = this.me.user.slice(0, 20);
    const color = ["#2076cd", "#d04b40", "#128063"][name.charCodeAt(0) % 3];
    this.sendingPresence = true;
    try {
      const body = await seal(this.key, this.prefix + "presence", {
        device: this.me.device,
        info: {
          ...info,
          username: name,
          color: { background: color, stroke: color },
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
          const editor = this.editor;
          const elements = reconcileElements(
            editor?.getSceneElementsIncludingDeleted() ??
              restoreElements(this.scene.elements, null),
            restoreElements(
              remote.elements,
              null,
            ) as unknown as RemoteExcalidrawElement[],
            editor?.getAppState() ??
              ({} as ReturnType<ExcalidrawImperativeAPI["getAppState"]>),
          );
          this.scene = {
            ...this.scene,
            elements,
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
        if (data.seq <= this.seq || !data.ops.length) return;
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
    const d = await vault();
    await d.put(
      "queue",
      batch,
      this.room +
        "/" +
        this.me.device +
        "/" +
        this.client +
        "/" +
        String(n).padStart(12, "0"),
    );
    await this.flush();
  }
  async flush() {
    if (this.busy || !this.writable || this.disposed) return;
    this.busy = true;
    try {
      const d = await vault();
      for (const key of await d.getAllKeys("queue")) {
        const batch: Batch = await d.get("queue", key);
        if (
          batch?.device !== this.me.device ||
          batch.room !== this.room ||
          batch.epoch !== this.state.epoch
        )
          continue;
        await this.call("append", batch);
        await d.delete("queue", key);
      }
    } finally {
      this.busy = false;
    }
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
    if (target) await this.call("remove", { target });
    this.state = await this.call<State>("state");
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
    clearInterval(this.refresh);
    this.timers.forEach((t) => clearTimeout(t));
  }
}
