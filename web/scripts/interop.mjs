import library from "../lib/collaboration/crypto.ts";
const { wrap, seal, roomKey, pair, pub } = library;
import { writeFileSync } from "node:fs";
// Public test identities generated for this fixture. Never import them into a real room.
const owner = await pair();
const client = await crypto.subtle.generateKey("X25519", true, ["deriveBits"]);
const device = await pub(client);
const room = await roomKey();
const envelope = await wrap(room, owner, device, "fixture/1/key/apple");
const cipher = await seal(room, "fixture/1/title", "FlowcyDraw ☀️");
const secret = await crypto.subtle.exportKey("jwk", client.privateKey);
writeFileSync(
  "../shared/protocol/fixtures/browser-to-swift.json",
  JSON.stringify(
    {
      owner: await pub(owner),
      privateKey: Buffer.from(secret.d, "base64url").toString("base64"),
      envelope,
      cipher,
    },
    null,
    2,
  ) + "\n",
);
