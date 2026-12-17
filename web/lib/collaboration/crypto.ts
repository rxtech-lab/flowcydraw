const enc = new TextEncoder(),
  dec = new TextDecoder();
export function b64(bytes: ArrayBuffer | Uint8Array) {
  const data = new Uint8Array(bytes);
  let s = "";
  for (let i = 0; i < data.length; i += 8192)
    s += String.fromCharCode(...data.subarray(i, i + 8192));
  return btoa(s);
}
export const bytes = (str: string) =>
  Uint8Array.from(atob(str), (c) => c.charCodeAt(0));
export async function seal(key: CryptoKey, scope: string, data: unknown) {
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const cipher = await crypto.subtle.encrypt(
    { name: "AES-GCM", iv, additionalData: enc.encode(scope) },
    key,
    enc.encode(JSON.stringify(data)),
  );
  const box = new Uint8Array(12 + cipher.byteLength);
  box.set(iv);
  box.set(new Uint8Array(cipher), 12);
  return b64(box);
}
export async function unseal<T>(
  key: CryptoKey,
  scope: string,
  body: string,
): Promise<T> {
  const box = bytes(body);
  const clear = await crypto.subtle.decrypt(
    {
      name: "AES-GCM",
      iv: box.slice(0, 12),
      additionalData: enc.encode(scope),
    },
    key,
    box.slice(12),
  );
  return JSON.parse(dec.decode(clear));
}
export const pair = () =>
  crypto.subtle.generateKey("X25519", false, [
    "deriveBits",
  ]) as Promise<CryptoKeyPair>;
export const pub = async (k: CryptoKeyPair) =>
  b64(await crypto.subtle.exportKey("raw", k.publicKey));
export const roomKey = () =>
  crypto.subtle.generateKey({ name: "AES-GCM", length: 256 }, true, [
    "encrypt",
    "decrypt",
  ]);
async function wrapKey(device: CryptoKeyPair, peer: string, context: string) {
  const pk = await crypto.subtle.importKey(
    "raw",
    bytes(peer),
    "X25519",
    false,
    [],
  );
  const secret = await crypto.subtle.deriveBits(
    { name: "X25519", public: pk },
    device.privateKey,
    256,
  );
  const material = await crypto.subtle.importKey("raw", secret, "HKDF", false, [
    "deriveKey",
  ]);
  return crypto.subtle.deriveKey(
    {
      name: "HKDF",
      salt: enc.encode("FlowcyDraw v1"),
      info: enc.encode(context),
      hash: "SHA-256",
    },
    material,
    { name: "AES-GCM", length: 256 },
    false,
    ["encrypt", "decrypt"],
  );
}
export async function wrap(
  k: CryptoKey,
  identity: CryptoKeyPair,
  target: string,
  scope: string,
) {
  const key = await wrapKey(identity, target, scope);
  const encrypted = await seal(
    key,
    scope,
    b64(await crypto.subtle.exportKey("raw", k)),
  );
  return b64(enc.encode(JSON.stringify([await pub(identity), encrypted])));
}
export async function unwrap(
  id: CryptoKeyPair,
  body: string,
  scope: string,
  owner: string,
) {
  const [sender, box] = JSON.parse(dec.decode(bytes(body)));
  if (sender !== owner) throw Error("Unknown room owner key");
  const raw = await unseal<string>(
    await wrapKey(id, sender, scope),
    scope,
    box,
  );
  return crypto.subtle.importKey("raw", bytes(raw), "AES-GCM", true, [
    "encrypt",
    "decrypt",
  ]);
}
