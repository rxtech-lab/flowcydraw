import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { parse, protectedScene, preserve } from "../lib/projects";
import { fraction, labels, percent } from "../lib/agent";
import {
  wrap,
  unwrap,
  seal,
  unseal,
  pair,
  pub,
  roomKey,
} from "../lib/collaboration/crypto";
test("historical documents round-trip unknown fields", () => {
  const scene = parse(
    readFileSync(
      "../shared/fixtures/drawings/Release roadmap.excalidraw",
      "utf8",
    ),
  );
  const out = preserve(scene, { ...scene, appState: {} });
  assert.equal((out as any).testProperty, "round-trip");
  assert(protectedScene({ ...out, version: 54 }));
  assert.throws(() => parse('{"type":"excalidraw","elements":[null]}'));
});
test("agent limits and validated commands", () => {
  assert.equal(
    percent(fraction({ key: "5h", used: 250, limit: 1000 })!),
    "25%",
  );
  assert.equal(fraction({ key: "5h", used: 5, limit: 0 }), 1);
  assert.equal(fraction({ key: "5h", used: 5, limit: null }), null);
  assert.deepEqual(labels('["sign in","share"]'), ["sign in", "share"]);
  assert.throws(() => labels('["ok",{"tool":"delete"}]'));
});
test("X25519 envelopes bind the sender, recipient, room and epoch", async () => {
  const author = await pair(),
    reader = await pair(),
    removed = await pair(),
    key = await roomKey(),
    owner = await pub(author);
  const box = await wrap(key, author, await pub(reader), "room/1/key/device");
  const recovered = await unwrap(reader, box, "room/1/key/device", owner);
  const data = await seal(key, "room/1/op/client/1", { text: "private" });
  assert(!data.includes("private"));
  assert.deepEqual(await unseal(recovered, "room/1/op/client/1", data), {
    text: "private",
  });
  await assert.rejects(unseal(recovered, "room/2/op/client/1", data));
  await assert.rejects(unwrap(removed, box, "room/1/key/device", owner));
  await assert.rejects(
    unwrap(reader, box, "room/1/key/device", await pub(removed)),
  );
  await assert.rejects(
    unseal(
      key,
      "room/2/next",
      await seal(await roomKey(), "room/2/next", "secret"),
    ),
  );
});
