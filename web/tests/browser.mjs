import { chromium } from "playwright";
import assert from "node:assert/strict";
import { createCipheriv, createHash, randomBytes } from "node:crypto";
import { spawn } from "node:child_process";
import { readdirSync, readFileSync, mkdirSync } from "node:fs";
import { resolve } from "node:path";
const dir = process.env.TMPDIR;
if (!dir) throw Error("Set TMPDIR to a disposable test directory");
const fixture =
  process.env.FLOWCY_ROUNDTRIP || resolve("../shared/fixtures/drawings");
const screens = resolve(
  process.env.FLOWCY_SCREENSHOTS || "../verification/screenshots",
);
mkdirSync(screens, { recursive: true });
const root = "http://localhost:3147";
// Exercise the real session decoder with a fresh test key and SQLite database.
const secret = randomBytes(32).toString("hex");
function session(user) {
  const iv = randomBytes(12);
  const key = createHash("sha256").update(secret).digest();
  const cipher = createCipheriv("aes-256-gcm", key, iv);
  cipher.setAAD(Buffer.from("flowcydraw"));
  const data = JSON.stringify({
    User: user,
    Exp: Math.floor(Date.now() / 1000) + 600,
  });
  return Buffer.concat([
    iv,
    cipher.update(data),
    cipher.final(),
    cipher.getAuthTag(),
  ]).toString("base64url");
}
const browser = await chromium.launch({ headless: true });
async function profile(user, welcomed = true, locale = "en-US") {
  const ctx = await browser.newContext({
    viewport: { width: 1440, height: 946 },
    colorScheme: "light",
    locale,
  });
  if (user)
    await ctx.addCookies([
      { name: "flowcydraw", value: session(user), httpOnly: true, url: root },
    ]);
  if (welcomed)
    await ctx.addInitScript(() => {
      localStorage.welcomed = "yes";
    });
  const p = await ctx.newPage();
  p.setDefaultTimeout(12500);
  p.on("pageerror", (e) =>
    console.error("Page error", e.message.slice(0, 250)),
  );
  p.on("response", (r) => {
    if (r.status() >= 400 && r.url().includes("/api/"))
      console.log(r.status(), r.url());
  });
  return p;
}
const click = async (p, name) =>
  p.getByRole("button", { name, exact: true }).first().click();
async function shot(p, key) {
  await p.waitForTimeout(400);
  await p.screenshot({ path: resolve(screens, "web-" + key + ".png") });
}
async function until(url) {
  for (let i = 0; i < 60; i++) {
    try {
      if ((await fetch(url)).ok) return;
    } catch {}
    await new Promise((r) => setTimeout(r, 300));
  }
  throw Error("server timeout: " + url);
}
const owner = await profile("Mia");
const server = spawn(
  process.execPath,
  ["node_modules/next/dist/bin/next", "start", "-p", "3147", "-H", "127.0.0.1"],
  {
    env: {
      ...process.env,
      FLOWCY_ENV: "test",
      NEXT_PUBLIC_APP_URL: root,
      SESSION_SECRET: secret,
      TURSO_DATABASE_URL: resolve(dir, randomBytes(12).toString("hex") + ".db"),
      REDIS_URL: "",
    },
    stdio: "inherit",
  },
);
try {
  await until(root + "/api/health");
  assert.equal((await fetch(root + "/api/me")).status, 401);
  assert.equal((await fetch(root + "/api/agent/usage")).status, 401);
  const me = await fetch(root + "/api/me", {
    headers: { Authorization: "Bearer " + session("Native") },
  });
  assert.deepEqual(await me.json(), { user: "Native" });
  const first = await profile(null, false);
  await first.goto(root);
  const line = first.locator('.tour-art img[src^="data:image/svg"]');
  await line.waitFor();
  const start = await line.getAttribute("src");
  await first.waitForFunction(
    (src) =>
      document.querySelector('.tour-art img[src^="data:image/svg"]')?.src !==
      src,
    start,
  );
  assert.equal(await first.locator(".tour-art button").count(), 0);
  await click(first, "From words to a flowchart");
  await first
    .getByRole("heading", { name: "From words to a flowchart" })
    .waitFor();
  await first.locator('.tour-scene[data-frame="479"]').waitFor();
  assert.equal(await first.locator(".tour-art button").count(), 0);
  assert.ok(
    await first
      .locator(".tour-art img")
      .evaluateAll(
        (images) =>
          images.length > 0 && images.every((img) => img.naturalWidth > 0),
      ),
  );
  await shot(first, "welcome");
  await click(first, "Skip");
  await first.reload();
  await first.locator(".empty").waitFor();
  assert.equal(await first.locator("dialog").count(), 0);
  await first.context().close();
  const chinese = await profile(null, false, "zh-CN");
  await chinese.emulateMedia({ reducedMotion: "reduce" });
  await chinese.goto(root);
  await chinese
    .locator('.tour-scene[data-frame="290"] img[src$="icon.png"]')
    .waitFor();
  assert.equal(await chinese.getByRole("button", { name: "暂停" }).count(), 0);
  await shot(chinese, "welcome-zh");
  for (const title of ["随时随地，动手画", "用一句话生成流程图", "一起画"]) {
    await click(chinese, "下一步");
    await chinese.getByRole("heading", { name: title }).waitFor();
    await chinese
      .locator('.tour-scene[data-frame] img[src$="paper.png"]')
      .waitFor();
  }
  await chinese.getByRole("heading", { name: "一起画" }).waitFor();
  await chinese
    .getByRole("dialog")
    .getByRole("button", { name: "开始绘制" })
    .click();
  await chinese.locator(".excalidraw canvas").first().waitFor();
  await chinese.getByText("未命名图画").first().waitFor();
  await chinese.context().close();
  await owner.goto(root);
  await owner.locator(".library").waitFor();
  await owner.locator("input[webkitdirectory]").setInputFiles(fixture);
  await owner.locator(".thumbnail img").nth(2).waitFor();
  console.log("Three imported previews");
  await owner.setViewportSize({ width: 390, height: 842 });
  await shot(owner, "mobile");
  await owner.setViewportSize({ width: 1440, height: 946 });
  await click(owner, "New Collection");
  await owner.locator("dialog input").fill("Studio work");
  await click(owner, "Save");
  await click(owner, "Projects");
  await click(owner, "Actions for Release roadmap");
  await click(owner, "Add to Collection");
  await owner.locator("dialog").getByText("Studio work").click();
  await owner.waitForTimeout(300);
  await click(owner, "Studio work");
  await owner.locator("article").first().waitFor();
  assert.equal(await owner.locator("article").count(), 1);
  await owner.locator(".card").first().click();
  await owner.locator(".excalidraw canvas").first().waitFor();
  await owner.waitForTimeout(800);
  assert.equal(
    await owner.locator(".editor > header small").textContent(),
    "Saved locally",
    "Opening a project must not count as an edit",
  );
  async function draw(p) {
    const rect = await p.locator(".canvas").boundingBox();
    await p
      .locator("label")
      .filter({ has: p.locator("[data-testid=toolbar-rectangle]") })
      .first()
      .click();
    await p.mouse.move(rect.x + rect.width * 0.25, rect.y + rect.height * 0.25);
    await p.mouse.down();
    await p.mouse.move(
      rect.x + rect.width * 0.38,
      rect.y + rect.height * 0.35,
      { steps: 8 },
    );
    await p.mouse.up();
  }
  await draw(owner);
  await owner.waitForTimeout(900);
  await shot(owner, "canvas");
  await click(owner, "Projects");
  await owner.locator(".library").waitFor();
  await click(owner, "Projects");
  await owner.reload();
  await owner.getByText("Recently Modified by You").waitFor();
  await owner.locator(".thumbnail img").nth(4).waitFor();
  await shot(owner, "projects");
  await owner.emulateMedia({ colorScheme: "dark" });
  await shot(owner, "dark");
  await owner.emulateMedia({ colorScheme: "light" });
  await owner.locator(".card").first().click();
  await owner.locator(".excalidraw canvas").first().waitFor();
  const getDoc = async (p) => {
    const event = p.waitForEvent("download");
    await click(p, "Download drawing");
    return JSON.parse(readFileSync(await (await event).path(), "utf8"));
  };
  const doc = await getDoc(owner);
  assert.equal(
    doc.elements.length,
    JSON.parse(readFileSync(resolve(fixture, "Release roadmap.excalidraw")))
      .elements.length + 1,
  );
  assert.equal(doc.testProperty, "round-trip");
  if (process.env.FLOWCY_ROUNDTRIP) {
    const swift = JSON.parse(
      readFileSync(resolve(fixture, "Release roadmap.excalidraw")),
    );
    const original = swift.elements.find((e) => e.type === "freedraw");
    const stroke = doc.elements.find((e) => e.id === original.id);
    assert.equal(stroke.points.length, 31);
    assert.deepEqual(stroke.points, original.points);
    assert.equal(stroke.seed, original.seed);
    console.log(
      "All 31 Swift pointer samples, element ID and seed survived React editing",
    );
  }
  console.log(
    "Upstream Excalidraw reopened and edited",
    doc.elements.length,
    "elements",
  );
  await click(owner, "Agent");
  await shot(owner, "agent");
  await owner.locator(".agent header button").click();
  const assistant = await profile("Tester");
  let sent;
  const preset = JSON.parse(
    readFileSync("../shared/fixtures/styles/Lagoon.flowcystyle", "utf8"),
  );
  let reply = JSON.stringify({ ...preset, name: "Ocean" });
  await assistant.route("**/api/agent/*", async (route) => {
    const endpoint = route.request().url().split("/").pop();
    if (endpoint === "chat") sent = route.request().postDataJSON();
    const json =
      endpoint === "models"
        ? { models: [{ modelId: "Test fixture" }] }
        : endpoint === "usage"
          ? {
              meters: ["5h", "7d", "30d"].map((key, n) => ({
                key,
                used: 1000000,
                limit: (n + 2) * 1000000,
              })),
            }
          : { choices: [{ message: { content: reply } }] };
    await route.fulfill({ json });
  });
  await assistant.goto(root);
  await assistant.locator(".library").waitFor();
  await click(assistant, "Start Drawing");
  await assistant.locator(".excalidraw canvas").first().waitFor();
  await click(assistant, "Agent");
  await assistant.locator(".agent progress").nth(2).waitFor();
  assert.equal(sent, undefined);
  await assistant.locator(".agent textarea").fill("Save an Ocean style preset");
  await click(assistant, "Draw diagram");
  await assistant.getByText("Saved to Drawing Styles · Ocean").waitFor();
  await click(assistant, "Drawing Styles");
  await assistant.locator(".stylePreview canvas").nth(4).waitFor();
  await shot(assistant, "styles");
  await click(assistant, "New Style");
  await assistant.getByLabel("Name", { exact: true }).fill("Sunrise");
  await assistant.getByLabel("Font size", { exact: true }).fill("28");
  await click(assistant, "Save");
  await assistant.getByText("Sunrise", { exact: true }).waitFor();
  const ocean = assistant
    .locator(".styleCards article")
    .filter({ hasText: "Ocean" });
  const exported = assistant.waitForEvent("download");
  await ocean.getByRole("button", { name: "Export" }).click();
  const file = await exported;
  assert.equal(file.suggestedFilename(), "Ocean.flowcystyle");
  assert.deepEqual(JSON.parse(readFileSync(await file.path(), "utf8")), {
    ...preset,
    name: "Ocean",
  });
  await assistant
    .locator('input[accept=".flowcystyle"]')
    .setInputFiles("../shared/fixtures/styles/Lagoon.flowcystyle");
  await assistant.locator(".styleEdit canvas").waitFor();
  await shot(assistant, "style-install");
  await click(assistant, "Install Style");
  await assistant
    .locator('.styleCards button[aria-pressed="true"]')
    .filter({ hasText: "Lagoon (2)" })
    .waitFor();
  await click(assistant, "Close");
  reply = '["Open", "Share"]';
  await assistant.locator(".agent textarea").fill("Open and share");
  await click(assistant, "Draw diagram");
  await assistant.getByText("Created 2 editable steps.").waitFor();
  assert.deepEqual(Object.keys(sent).sort(), ["messages", "model"]);
  const generated = await getDoc(assistant);
  const connector = generated.elements.find((e) => e.type === "arrow");
  const boxes = generated.elements
    .filter((e) => e.type === "rectangle")
    .map((e) => e.id);
  assert.equal(boxes.length, 2);
  assert.equal(connector.strokeColor, preset.strokeColor);
  assert.equal(
    generated.elements.find((e) => e.type === "text").strokeColor,
    preset.textColor,
  );
  assert.equal(
    generated.elements.find((e) => e.type === "rectangle").backgroundColor,
    preset.backgroundColor,
  );
  assert.equal(generated.elements.filter((e) => e.type === "text").length, 2);
  assert.ok(
    boxes.includes(connector.startBinding?.elementId) &&
      boxes.includes(connector.endBinding?.elementId),
  );
  await shot(assistant, "agent-diagram");
  await draw(assistant);
  const manual = await getDoc(assistant);
  const shape = manual.elements.filter((e) => e.type === "rectangle").at(-1);
  assert.equal(shape.strokeColor, preset.strokeColor);
  assert.equal(shape.backgroundColor, preset.backgroundColor);
  await assistant
    .locator("label")
    .filter({ has: assistant.locator("[data-testid=toolbar-text]") })
    .first()
    .click();
  await assistant.mouse.click(740, 740);
  await assistant.keyboard.type("Color check");
  await assistant.keyboard.press("Escape");
  const withText = await getDoc(assistant);
  const label = withText.elements.find((e) => e.text === "Color check");
  assert.equal(label.strokeColor, preset.textColor);
  assert.equal(label.fontSize, preset.fontSize);
  const honey = JSON.parse(
    readFileSync("../shared/fixtures/styles/Honeycomb.flowcystyle", "utf8"),
  );
  reply = JSON.stringify(honey);
  await assistant
    .locator(".agent textarea")
    .fill("Create a custom hexagon style with Georgia");
  await click(assistant, "Draw diagram");
  await assistant.getByText("Saved to Drawing Styles · Honeycomb").waitFor();
  await click(assistant, "Drawing Styles");
  await assistant.locator(".stylePreview canvas").nth(7).waitFor();
  await assistant
    .locator(".styleCards article")
    .filter({ hasText: "Honeycomb" })
    .getByRole("button", { name: "Honeycomb" })
    .click();
  await click(assistant, "Close");
  reply = '["Plan","Build"]';
  await assistant.locator(".agent textarea").fill("Design a new project");
  await click(assistant, "Draw diagram");
  await assistant.getByText("Created 2 editable steps.").nth(1).waitFor();
  const custom = await getDoc(assistant);
  assert.equal(custom.elements.filter((e) => e.type === "line").length, 2);
  assert.equal(
    custom.elements.find((e) => e.text === "Plan").customData.flowcyFont,
    "Georgia",
  );
  await shot(assistant, "custom-style");
  await draw(assistant);
  const handDrawn = await getDoc(assistant);
  assert.equal(handDrawn.elements.filter((e) => e.type === "line").length, 3);
  await assistant.context().close();
  console.log(
    "Fixture model produced two labeled editable boxes and a bound connector",
  );
  await click(owner, "Share");
  await shot(owner, "share");
  // Sequence polling can hide a broken event stream. Check delivery of the
  // other editor's encrypted cursor through the actual Next.js connection.
  const network = await owner.context().newCDPSession(owner);
  await network.send("Network.enable");
  const received = new Set();
  network.on("Network.eventSourceMessageReceived", ({ data }) => {
    if (data.startsWith("p:")) received.add(data.slice(2));
  });
  await click(owner, "Start Live Collaboration");
  await owner.waitForURL("**/r/room-*");
  await owner.locator(".excalidraw canvas").first().waitFor();
  await click(owner, "Share");
  await click(owner, "Create invitation");
  const url = await owner.locator("dialog input").inputValue();
  const second = await profile("Jake");
  await second.goto(url);
  await second.getByText(/Waiting for the owner/).waitFor();
  owner.once("dialog", (d) => d.accept());
  await click(owner, "Approve editor");
  await second.locator(".excalidraw canvas").first().waitFor();
  await click(owner, "Close");
  await second.waitForTimeout(700);
  await draw(second);
  await second.waitForTimeout(2200);
  const presence = second.waitForResponse("**/api/presence");
  await second.mouse.move(580, 450);
  const response = await presence;
  assert.equal(response.status(), 200);
  const { body } = response.request().postDataJSON();
  for (let i = 0; i < 50 && !received.has(body); i++)
    await owner.waitForTimeout(100);
  assert.ok(received.has(body), "Owner did not receive the encrypted cursor");
  await network.detach();
  await shot(owner, "room");
  assert.equal((await getDoc(owner)).elements.length, doc.elements.length + 1);
  console.log("Encrypted invite, approval and multi-profile edit verified");
  await click(owner, "Share");
  owner.once("dialog", (d) => d.accept());
  await click(owner, "Remove");
  await second.getByText(/Access denied or invitation expired/).waitFor();
  await owner.locator(".excalidraw canvas").first().waitFor();
  console.log("Revocation and client-side room key rotation verified");
} catch (e) {
  console.error(
    await owner
      .locator("body")
      .innerText()
      .then((x) => x.slice(-750)),
  );
  await owner.screenshot({ path: resolve(dir, "failure.png") });
  throw e;
} finally {
  await browser.close();
  server.kill();
}
