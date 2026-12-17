import assert from "node:assert/strict";
import { test } from "node:test";
import { readFileSync } from "node:fs";
import {
  lagoon,
  parseStyle,
  starters,
  uniqueStyle,
  validStyle,
} from "../lib/styles";

test("shared style document and safe import names", () => {
  const style = parseStyle(
    readFileSync("../shared/fixtures/styles/Lagoon.flowcystyle", "utf8"),
  );
  assert.deepEqual(style, lagoon);
  assert.equal(uniqueStyle(style, starters).name, "Lagoon (2)");
  for (const preset of starters) assert.ok(validStyle(preset));
  for (const invalid of [
    { name: "../folder" },
    { strokeWidth: 50 },
    { fontFamily: 42 },
    { rounded: "true" },
    { strokeColor: "url(bad)" },
    { fillStyle: "bad" },
    { version: 2 },
  ])
    assert.throws(() => parseStyle(JSON.stringify({ ...style, ...invalid })));
  assert.throws(() => parseStyle(" ".repeat(16384) + JSON.stringify(style)));
});
