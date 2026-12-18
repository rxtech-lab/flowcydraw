import { openDB, type DBSchema } from "idb";
import { id, type Scene } from "../projects";
import { pair, pub, seal, unseal, unwrap } from "./crypto";

export type Batch = {
  room: string;
  device: string;
  client: string;
  clientSeq: number;
  epoch: number;
  body: string;
};
// The old envelope lets a still-approved editor replay edits after a key
// rotation. Queue entries created before offline copies lack this field.
type QueuedBatch = Batch & { envelope?: string };

type Device = { device: string; keys: CryptoKeyPair };
export type Identity = Device & { user: string; pub: string; name?: string };
type OfflineCopy = {
  room: string;
  device: string;
  epoch: number;
  seq: number;
  owner: string;
  envelope: string;
  body: string;
};
interface Vault extends DBSchema {
  keys: { key: string; value: Device };
  queue: { key: string; value: QueuedBatch };
  copies: { key: [string, string]; value: OfflineCopy };
}
let connection: ReturnType<typeof openDB<Vault>> | undefined;
export const vault = () =>
  (connection ??= openDB<Vault>("flowcydraw-devices", 2, {
    upgrade(d, from) {
      if (!from) {
        d.createObjectStore("keys");
        d.createObjectStore("queue");
      }
      d.createObjectStore("copies", { keyPath: ["device", "room"] });
    },
    blocking() {
      void connection?.then((db) => db.close());
      connection = undefined;
    },
  }));

// Offline access is limited to the last signed-in account on this browser.
export function rememberAccount(user?: string) {
  if (user) localStorage.setItem("flowcydraw.account", user);
  else localStorage.removeItem("flowcydraw.account");
}
export async function identity(user?: string): Promise<Identity> {
  const account = user || localStorage.getItem("flowcydraw.account");
  if (!account) throw Error("Sign in to Flowcy");
  const db = await vault();
  let row = await db.get("keys", account);
  if (!row && user) {
    // Concurrent tabs must agree on a single device before redeeming a link.
    const candidate = { device: id(), keys: await pair() };
    const tx = db.transaction("keys", "readwrite");
    row = await tx.store.get(user);
    if (!row) {
      row = candidate;
      await tx.store.put(row, user);
    }
    await tx.done;
  }
  if (!row) throw Error("Sign in to Flowcy");
  return { ...row, user: account, pub: await pub(row.keys) };
}

export async function saveCopy(
  meta: Omit<OfflineCopy, "body">,
  key: CryptoKey,
  content: { title: string; role: string; scene: Scene },
  batch?: Batch,
) {
  const body = await seal(key, scope(meta), content);
  // A crash or quota failure must not leave an offline edit displayed without
  // a matching queued operation (or vice versa).
  const tx = (await vault()).transaction(["copies", "queue"], "readwrite");
  const copies = tx.objectStore("copies");
  const previous = await copies.get([meta.device, meta.room]);
  if (batch)
    await tx.objectStore("queue").put(
      { ...batch, envelope: meta.envelope },
      [batch.room, batch.device, batch.client, String(batch.clientSeq).padStart(12, "0")].join("/"),
    );
  if (
    !previous ||
    previous.epoch < meta.epoch ||
    (previous.epoch === meta.epoch && previous.seq <= meta.seq)
  )
    await copies.put({ ...meta, body });
  await tx.done;
}
export async function prepareBatch(
  queued: QueuedBatch,
  me: Identity,
  owner: string,
  epoch: number,
  key: CryptoKey,
): Promise<Batch | undefined> {
  const { envelope, ...batch } = queued;
  if (batch.device !== me.device || batch.epoch > epoch) return;
  if (batch.epoch === epoch) return batch;
  if (!envelope) return;
  const prefix = batch.room + "/" + batch.epoch + "/";
  const previous = await unwrap(me.keys, envelope, prefix + "key/" + me.device, owner);
  const op = "op/" + me.device + "/" + batch.client + "/" + batch.clientSeq;
  const scene = await unseal<Scene>(previous, prefix + op, batch.body);
  // Preserve the operation id. The server might already have accepted the
  // old ciphertext if the connection dropped before the response arrived.
  const body = await seal(key, batch.room + "/" + epoch + "/" + op, scene);
  return { ...batch, epoch, body };
}
function scope({ room, epoch, device, seq }: Omit<OfflineCopy, "body">) {
  return room + "/" + epoch + "/cache/" + device + "/" + seq;
}
export async function readCopy(me: Identity, room: string) {
  const copy = await (await vault()).get("copies", [me.device, room]);
  if (!copy) return;
  const key = await unwrap(
    me.keys,
    copy.envelope,
    room + "/" + copy.epoch + "/key/" + me.device,
    copy.owner,
  );
  const content = await unseal<{ title: string; role: string; scene: Scene }>(
    key,
    scope(copy),
    copy.body,
  );
  return { ...copy, ...content, key };
}
export async function localScene(room: string) {
  return (await readCopy(await identity(), room))?.scene;
}
