import { chromium } from "playwright";
import { expect } from "@playwright/test";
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
const port = process.env.FLOWCY_TEST_PORT || "3147";
const root = "http://localhost:" + port;
// Exercise the real session decoder with a fresh test key and SQLite database.
const secret = randomBytes(32).toString("hex");
function session(user) {
  const iv = randomBytes(12);
  const key = createHash("sha256").update(secret).digest();
  const cipher = createCipheriv("aes-256-gcm", key, iv);
  cipher.setAAD(Buffer.from("flowcydraw"));
  const data = JSON.stringify({
    User: user,
    Name: { Jake: "Jake Lee", Mia: "Mia Chen", Rae: "Rae Kim" }[user],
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
  ["node_modules/next/dist/bin/next", "start", "-p", port, "-H", "127.0.0.1"],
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
  await first.setViewportSize({ width: 390, height: 568 });
  await click(first, "Navigation");
  const signIn = first.getByRole("button", { name: "Sign In", exact: true });
  await signIn.waitFor();
  const pinned = await signIn.boundingBox();
  assert.ok(pinned.y > 480 && pinned.y + pinned.height <= 568);
  const menu = first.getByRole("navigation");
  const scrolled = await menu.evaluate((el) => {
    el.scrollTop = el.scrollHeight;
    return el.scrollTop;
  });
  assert.ok(scrolled > 0);
  assert.deepEqual(await signIn.boundingBox(), pinned);
  await click(first, "Sign In");
  await first.getByRole("button", { name: "Continue with Flowcy" }).waitFor();
  await click(first, "Close");
  await click(first, "Projects");
  await first.setViewportSize({ width: 1440, height: 946 });
  await click(first, "Join Room");
  const field = first.getByLabel("Invitation link", { exact: true });
  const guestJoin = first.getByRole("button", { name: "Sign In to Join" });
  await field.fill("https://example.org/r/invalid");
  assert.ok(await guestJoin.isDisabled());
  assert.equal(await field.inputValue(), "https://example.org/r/invalid");
  await click(first, "Clear link");
  assert.equal(await field.inputValue(), "");
  await field.fill(root + "/r/next-room");
  await first.route("**/api/login?**", (r) => r.fulfill({ body: "OK" }));
  await guestJoin.click();
  await first.waitForURL(root + "/api/login?next=%2Fr%2Fnext-room");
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
  const title = (page) => page.locator(".editor > header .editorTitle");
  const renameDialog = owner.getByRole("dialog", { name: "Rename Drawing" });
  const nameField = renameDialog.getByRole("textbox", { name: "Drawing name" });
  async function rename(name) {
    await click(owner, "Rename Drawing");
    await nameField.fill("  " + name + "  ");
    await click(renameDialog, "Rename");
    await expect(renameDialog).toBeHidden();
    await expect(title(owner)).toHaveText(name);
  }
  await click(owner, "Rename Drawing");
  await expect(nameField).toHaveValue("Release roadmap");
  await shot(owner, "rename");
  await nameField.fill("   ");
  await expect(renameDialog.getByRole("button", { name: "Rename" })).toBeDisabled();
  await click(renameDialog, "Cancel");
  await expect(title(owner)).toHaveText("Release roadmap");
  async function draw(p, x = 0.25, y = 0.25) {
    const rect = await p.locator(".canvas").boundingBox();
    await p
      .locator("label")
      .filter({ has: p.locator("[data-testid=toolbar-rectangle]") })
      .first()
      .click();
    await p.mouse.move(rect.x + rect.width * x, rect.y + rect.height * y);
    await p.mouse.down();
    await p.mouse.move(
      rect.x + rect.width * (x + 0.13),
      rect.y + rect.height * (y + 0.1),
      { steps: 8 },
    );
    await p.mouse.up();
  }
  await draw(owner);
  await rename("Launch plan");
  await expect(title(owner)).toHaveText("Launch plan");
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
  await expect(title(owner)).toHaveText("Launch plan");
  const getDoc = async (p, filename) => {
    const event = p.waitForEvent("download");
    await click(p, "Download drawing");
    const file = await event;
    if (filename) assert.equal(file.suggestedFilename(), filename);
    return JSON.parse(readFileSync(await file.path(), "utf8"));
  };
  if (process.env.FLOWCY_NATIVE_INTEROP === "1") {
    const { nativeOwner } = await import("./native-owner.mjs");
    await nativeOwner({ root, session, profile, draw, getDoc, shot });
  }
  const doc = await getDoc(owner, "Launch plan.excalidraw");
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
  await click(owner, "Close agent");
  const assistant = await profile("Tester");
  const sent = [],
    replies = [];
  const call = (name, args) => ({
    id: "call_" + name,
    type: "function",
    function: { name, arguments: JSON.stringify(args) },
  });
  const styleCalls = ({ name, version, ...fields }) => [
    call("create_style", fields),
    call("save_style_preset", { name }),
  ];
  const diagram = (...labels) => call("create_elements", { labels });
  const preset = JSON.parse(
    readFileSync("../shared/fixtures/styles/Lagoon.flowcystyle", "utf8"),
  );
  await assistant.route("**/api/agent/*", async (route) => {
    const endpoint = route.request().url().split("/").pop();
    if (endpoint === "chat") {
      sent.push(route.request().postDataJSON());
      const calls = await replies.shift();
      return route.fulfill({
        json: {
          choices: [
            {
              finish_reason: typeof calls === "string" ? "stop" : "tool_calls",
              message:
                typeof calls === "string"
                  ? { role: "assistant", content: calls }
                  : { role: "assistant", content: null, tool_calls: calls },
            },
          ],
        },
      });
    }
    const json =
      endpoint === "models"
        ? { models: [{ modelId: "Test fixture" }] }
        : {
            unit: "micro_usd",
            meters: ["5h", "7d", "30d"].map((key, n) => ({
              key,
              used: 1000000,
              limit: (n + 2) * 1000000,
              resetsAt: null,
            })),
          };
    await route.fulfill({ json });
  });
  await assistant.goto(root);
  await assistant.locator(".library").waitFor();
  await click(assistant, "Start Drawing");
  await assistant.locator(".excalidraw canvas").first().waitFor();
  await click(assistant, "Agent");
  await expect(assistant.locator(".agent progress")).toHaveCount(0);
  await click(assistant, "Usage");
  const usage = assistant.getByRole("dialog", { name: "Flowcy usage" });
  await expect(usage.locator("progress")).toHaveCount(3);
  await click(usage, "Close");
  assert.equal(sent.length, 0);
  const draft = assistant.locator(".agent textarea");
  const [create, save] = styleCalls({ ...preset, name: "Ocean" });
  replies.push([create], [save]);
  await draft.fill("Save an Ocean style preset");
  await click(assistant, "Send");
  await assistant.getByText("Saved to Drawing Styles · Ocean").waitFor();
  assert.equal(sent.length, 2);
  const [initial, followUp] = sent;
  assert.equal(initial.model, "Test fixture");
  assert.equal(initial.stream, false);
  assert.equal(initial.tool_choice, "auto");
  assert.deepEqual(initial.tools.map((tool) => tool.function.name).sort(), [
    "add_shape",
    "add_text",
    "connect_elements",
    "create_elements",
    "create_style",
    "export_drawing",
    "insert_image",
    "rename_selected",
    "save_style_preset",
    "update_graph",
    "update_selection",
  ]);
  assert.equal(initial.messages[0].role, "system");
  assert.deepEqual(initial.messages.slice(1), [
    { role: "user", content: "Save an Ocean style preset" },
  ]);
  assert.deepEqual(followUp.messages.slice(0, 2), initial.messages);
  assert.equal(followUp.messages[2].role, "assistant");
  assert.deepEqual(followUp.messages[2].tool_calls, [create]);
  assert.equal(followUp.messages[3].role, "tool");
  assert.equal(followUp.messages[3].tool_call_id, create.id);
  assert.ok(followUp.messages[3].content);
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
  replies.push([diagram("Open", "Share")]);
  await draft.fill("Open and share");
  await click(assistant, "Send");
  await assistant.getByText("Created 2 editable steps.").waitFor();
  assert.deepEqual(sent.at(-1).messages.at(-1), {
    role: "user",
    content: "Open and share",
  });
  assert.equal(sent.at(-1).messages.at(-2).tool_call_id, save.id);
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
  await click(assistant, "Close agent");
  await click(assistant, "Agent");
  replies.push("You could add a review before sharing.");
  await draft.fill("What would you add?");
  await draft.press("Enter");
  await assistant.getByText("You could add a review before sharing.").waitFor();
  assert.deepEqual((await getDoc(assistant)).elements, generated.elements);
  replies.push([
    call("update_graph", {
      target: "last_diagram",
      edits: [{ index: 2, label: "Review", backgroundColor: "#e5dbff" }],
    }),
  ]);
  await draft.fill("Rename the second step to Review and make it lavender");
  await click(assistant, "Send");
  await assistant.getByText("Updated diagram").waitFor();
  assert.equal(
    sent.at(-1).messages.at(-2).content,
    "You could add a review before sharing.",
  );
  const edited = await getDoc(assistant);
  const renamed = edited.elements.find((e) => e.text === "Review");
  assert.equal(renamed.containerId, boxes[1]);
  assert.equal(
    renamed.id,
    generated.elements.find((e) => e.text === "Share").id,
  );
  assert.equal(
    edited.elements.find((e) => e.id === boxes[1]).backgroundColor,
    "#e5dbff",
  );
  assert.deepEqual(
    edited.elements.find((e) => e.id === connector.id),
    connector,
  );
  for (const format of ["png", "svg", "pdf", "excalidraw"]) {
    replies.push([call("export_drawing", { format })]);
    const downloading = assistant.waitForEvent("download");
    await draft.fill("Export as " + format);
    await click(assistant, "Send");
    const file = await downloading;
    assert.ok(file.suggestedFilename().endsWith("." + format));
    const data = readFileSync(await file.path());
    if (format === "pdf") assert.equal(data.toString("ascii", 0, 5), "%PDF-");
    if (format === "png")
      assert.equal(data.toString("hex", 0, 8), "89504e470d0a1a0a");
    if (format === "svg") assert.match(data.toString(), /<svg.*Review/s);
    if (format === "excalidraw")
      assert.deepEqual(JSON.parse(data).elements, edited.elements);
  }
  // Existing shapes are found by label locally and joined with a bound arrow.
  replies.push([
    call("connect_elements", {
      target: "labels",
      connections: [{ from: "Review", to: "Open" }],
    }),
  ]);
  await draft.fill("Connect Review back to Open");
  await click(assistant, "Send");
  await assistant.getByText("Added arrows · 1").waitFor();
  const linked = await getDoc(assistant);
  const loop = linked.elements.find(
    (e) => e.type === "arrow" && e.id !== connector.id,
  );
  assert.equal(loop.startBinding.elementId, boxes[1]);
  assert.equal(loop.endBinding.elementId, boxes[0]);
  for (const box of boxes)
    assert.ok(
      linked.elements
        .find((e) => e.id === box)
        .boundElements.some((b) => b.id === loop.id),
    );
  await assistant.setViewportSize({ width: 390, height: 844 });
  await expect(assistant.locator(".toolResult").last()).toBeInViewport();
  await assistant.setViewportSize({ width: 1440, height: 946 });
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
  replies.push(styleCalls(honey));
  await draft.fill("Create a custom hexagon style with Georgia");
  await click(assistant, "Send");
  await assistant.getByText("Saved to Drawing Styles · Honeycomb").waitFor();
  await click(assistant, "Drawing Styles");
  await assistant.locator(".stylePreview canvas").nth(7).waitFor();
  await assistant
    .locator(".styleCards article")
    .filter({ hasText: "Honeycomb" })
    .getByRole("button", { name: "Honeycomb" })
    .click();
  await click(assistant, "Close");
  replies.push([diagram("Plan", "Build")]);
  await draft.fill("Design a new project");
  await click(assistant, "Send");
  await assistant.getByText("Created 2 editable steps.").nth(1).waitFor();
  replies.push([call("rename_selected", { labels: ["Plan", "Deliver"] })]);
  await draft.fill("Rename Build to Deliver");
  await click(assistant, "Send");
  await assistant.getByText("Plan → Deliver").waitFor();
  const custom = await getDoc(assistant);
  assert.ok(custom.elements.some((e) => e.text === "Deliver"));
  assert.equal(custom.elements.filter((e) => e.type === "line").length, 2);
  assert.equal(
    custom.elements.find((e) => e.text === "Plan").customData.flowcyFont,
    "Georgia",
  );
  await shot(assistant, "custom-style");

  // A batch must fail as a whole, even when its first call is valid.
  const catalog = () =>
    assistant.evaluate(() => localStorage.getItem("drawingStyles.v1"));
  const previousStyles = await catalog();
  replies.push([diagram("Bad", "Batch"), call("delete_all", {})], "Please request one edit at a time.");
  await draft.fill("Invalid batch");
  await click(assistant, "Send");
  await assistant.getByText("Please request one edit at a time.").waitFor();
  await expect(assistant.locator(".agentTurn.latest .toolResult.error")).toHaveCount(2);
  assert.equal(await catalog(), previousStyles);
  assert.deepEqual((await getDoc(assistant)).elements, custom.elements);

  // A manual edit while inference is pending invalidates the tool result.
  const delayed = Promise.withResolvers();
  replies.push(delayed.promise, "Please retry on the current drawing.");
  const started = assistant.waitForRequest("**/api/agent/chat");
  await draft.fill("Draw another flowchart");
  await click(assistant, "Send");
  await started;
  await draw(assistant);
  delayed.resolve([diagram("Late", "Result")]);
  await assistant.getByText("Please retry on the current drawing.").waitFor();
  await expect(assistant.locator(".agentTurn.latest .toolResult.error")).toContainText("Drawing changed. Try again.");
  const handDrawn = await getDoc(assistant);
  assert.equal(handDrawn.elements.filter((e) => e.type === "line").length, 3);

  // Plain text, circle, selection restyling, chat image insertion, and markdown replies.
  replies.push([
    call("add_text", {
      text: "Project plan",
      color: "#1971c2",
      fontSize: 36,
      fontFamily: 2,
    }),
  ]);
  await draft.fill("Add plain text Project plan");
  await click(assistant, "Send");
  await assistant.getByText("Added text · Project plan").waitFor();
  const withPlain = await getDoc(assistant);
  const plain = withPlain.elements.find(
    (e) => e.type === "text" && e.text === "Project plan",
  );
  assert.ok(plain && !plain.containerId);
  assert.equal(plain.strokeColor, "#1971c2");
  assert.equal(plain.fontSize, 36);
  assert.equal(plain.fontFamily, 2);

  replies.push([
    call("add_shape", {
      shape: "circle",
      label: "Start",
      strokeColor: "#1971c2",
      backgroundColor: "#a5d8ff",
      strokeWidth: 3,
      strokeStyle: "dashed",
      width: 160,
    }),
  ]);
  await draft.fill("Draw a blue circle labeled Start");
  await click(assistant, "Send");
  await assistant.getByText("Added circle · Start").waitFor();
  const withCircle = await getDoc(assistant);
  const circle = withCircle.elements.find((e) => e.type === "ellipse");
  assert.ok(circle);
  assert.equal(circle.width, 160);
  assert.equal(circle.height, 160);
  assert.equal(circle.strokeWidth, 3);
  assert.equal(circle.strokeStyle, "dashed");

  replies.push([
    call("update_selection", {
      strokeColor: "#e03131",
      backgroundColor: "#ffc9c9",
      textColor: "#1e1e1e",
      strokeWidth: 4,
      strokeStyle: "dotted",
      fontSize: 28,
      fontFamily: 3,
      width: 220,
      height: 220,
    }),
  ]);
  await draft.fill("Make it red, dotted, monospace and 220px");
  await click(assistant, "Send");
  await assistant.getByText("Updated selection").waitFor();
  const restyled = await getDoc(assistant);
  const updatedCircle = restyled.elements.find((e) => e.id === circle.id);
  const updatedLabel = restyled.elements.find(
    (e) => e.type === "text" && e.containerId === circle.id,
  );
  assert.equal(updatedCircle.strokeColor, "#e03131");
  assert.equal(updatedCircle.backgroundColor, "#ffc9c9");
  assert.equal(updatedCircle.strokeWidth, 4);
  assert.equal(updatedCircle.strokeStyle, "dotted");
  assert.equal(updatedCircle.width, 220);
  assert.equal(updatedCircle.height, 220);
  assert.equal(updatedLabel.strokeColor, "#1e1e1e");
  assert.equal(updatedLabel.fontSize, 28);
  assert.equal(updatedLabel.fontFamily, 3);

  const tinyPng = Buffer.from(
    "iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAADklEQVR4nGP4z8DAwMDAxAAABQ0BAVv5/t0AAAAASUVORK5CYII=",
    "base64",
  );
  await assistant.locator('.agentComposer input[type="file"]').setInputFiles({
    name: "badge.png",
    mimeType: "image/png",
    buffer: tinyPng,
  });
  await assistant.locator(".composerAttachment").waitFor();
  replies.push([call("insert_image", { index: 1, width: 180 })]);
  await click(assistant, "Send");
  await assistant.getByText("Inserted image · badge.png").waitFor();
  const withImg = await getDoc(assistant);
  const insertedImg = withImg.elements.find((e) => e.type === "image");
  assert.ok(insertedImg);
  assert.equal(insertedImg.width, 180);
  assert.equal(insertedImg.height, 180);

  replies.push(
    "### Done\n\nUpdated **circle** with `update_selection`:\n- Changed color & line\n- Inserted *badge.png*",
  );
  await draft.fill("Summarize what you did");
  await click(assistant, "Send");
  const md = assistant.locator(".agentMarkdown").last();
  await md.locator("h3").waitFor();
  await expect(md.locator("strong")).toHaveText("circle");
  await expect(md.locator("code")).toHaveText("update_selection");
  await expect(md.locator("li")).toHaveCount(2);
  await expect(md.locator("em")).toHaveText("badge.png");
  // Reproduce "connect all" with only an arrow selected, no labeled nodes.
  await assistant.goto(root);
  await assistant.locator(".library").waitFor();
  await click(assistant, "Start Drawing");
  await assistant.locator(".excalidraw canvas").first().waitFor();
  await click(assistant, "Agent");
  await assistant.waitForTimeout(450);
  for (const x of [0.22, 0.49, 0.76]) await draw(assistant, x, 0.45);
  const area = await assistant.locator(".canvas").boundingBox();
  await assistant.keyboard.press("ControlOrMeta+Quote");
  await assistant.locator("[data-testid=toolbar-arrow]").locator("..").click();
  await assistant.mouse.move(area.x + area.width * 0.355, area.y + area.height * 0.5);
  await assistant.mouse.down();
  await assistant.mouse.move(area.x + area.width * 0.485, area.y + area.height * 0.5, { steps: 10 });
  await assistant.mouse.up();
  const before = await getDoc(assistant);
  const nodes = before.elements.filter((e) => e.type === "rectangle");
  assert.equal(nodes.length, 3);
  assert.equal(before.elements.filter((e) => e.type === "arrow").length, 1);
  replies.push([call("connect_elements", { target: "all" })]);
  await draft.fill("connect all");
  await click(assistant, "Send");
  await assistant.getByText(/Added arrows · /).waitFor();
  assert.match(sent.at(-1).messages[0].content, /Selected elements: 1 arrow/);
  assert.match(sent.at(-1).messages[0].content, /target all regardless of selection/);
  const connected = await getDoc(assistant);
  for (let i = 1; i < nodes.length; i++) {
    const matching = connected.elements.filter((e) =>
      e.type === "arrow" && e.startBinding?.elementId === nodes[i-1].id &&
      e.endBinding?.elementId === nodes[i].id);
    assert.equal(matching.length, 1);
    for (const node of nodes.slice(i-1, i+1)) {
      assert.ok(connected.elements.find((e) => e.id === node.id).boundElements
        .some((b) => b.id === matching[0].id));
    }
  }
  await assistant.keyboard.press("Escape");
  await shot(assistant, "agent-connect-all");
  replies.push([call("connect_elements", { target: "all" })]);
  await draft.fill("connect all nodes together");
  await click(assistant, "Send");
  await assistant.getByText("Already connected").waitFor();
  assert.deepEqual((await getDoc(assistant)).elements, connected.elements);
  // The line tool can also create persistent grid-independent bindings.
  await assistant.locator("[data-testid=toolbar-line]").locator("..").click();
  await assistant.mouse.move(area.x + area.width * 0.355, area.y + area.height * 0.47);
  await assistant.mouse.down();
  await assistant.mouse.move(area.x + area.width * 0.485, area.y + area.height * 0.47, { steps: 10 });
  await assistant.mouse.up();
  const bound = await getDoc(assistant);
  const boundLine = bound.elements.at(-1);
  assert.equal(boundLine.endArrowhead, null);
  assert.equal(boundLine.startBinding.elementId, nodes[0].id);
  assert.equal(boundLine.endBinding.elementId, nodes[1].id);
  // Neither endpoint should be pulled across the gap to the rectangle.
  assert.ok(boundLine.x > nodes[0].x + nodes[0].width + 1);
  assert.ok(boundLine.x + boundLine.points[1][0] < nodes[1].x - 1);
  assert.ok(boundLine.startBinding.gap > 1 && boundLine.endBinding.gap > 1);
  const x = area.x + area.width * 0.62, y = area.y + area.height * 0.5;
  await assistant.mouse.move(x, y);
  await assistant.mouse.down();
  await assistant.mouse.move(x+10,y+125,{steps:12});
  await assistant.mouse.up();
  const moved = await getDoc(assistant);
  for (const link of bound.elements.filter((e) => e.type === "arrow")) {
    assert.notDeepEqual(moved.elements.find((e) => e.id === link.id).points, link.points);
  }

  // Duplicate labels on existing nodes should support one-to-many connections.
  await assistant.goto(root);
  await assistant.locator(".library").waitFor();
  const node = (id, text, x, y, color) => {
    const rect = generated.elements.find((e) => e.type === "rectangle");
    const label = generated.elements.find((e) => e.type === "text");
    return [
      { ...rect, index: null, id, x, y, width: 180, height: 90, backgroundColor: color,
        boundElements: [{ type: "text", id: id + "-text" }] },
      { ...label, index: null, id: id + "-text", containerId: id, x: x+55, y: y+30,
        width: 70, height: 30, text, originalText: text },
    ];
  };
  await assistant.locator('input[accept=".excalidraw"]').setInputFiles({
    name: "Connections.excalidraw", mimeType:"application/json",
    buffer: Buffer.from(JSON.stringify({ ...generated, appState:{}, elements:[
      ...node("source", "world", 100, 280, "#a5d8ff"),
      ...node("first", "hello", 550, 120, "#ccf5ea"),
      ...node("second", "hello", 550, 280, "#ccf5ea"),
      ...node("third", "hello", 550, 440, "#ccf5ea"),
    ]})),
  });
  await assistant.locator(".excalidraw canvas").first().waitFor();
  await click(assistant, "Agent");
  replies.push([call("connect_elements", { target: "labels",
    connections: [{from:"world",to:"hello",allTo:true}] })]);
  await draft.fill("connect world to hello. All of the hello");
  await click(assistant, "Send");
  await assistant.getByText("Added arrows · 3").waitFor();
  await shot(assistant, "agent-connect-matches");
  const fan = await getDoc(assistant);
  const edges = fan.elements.filter((e) => e.type === "arrow");
  assert.equal(edges.length,3);
  assert.ok(edges.every((e) => e.startBinding.elementId === "source"));
  assert.deepEqual(edges.map((e) => e.endBinding.elementId).sort(),["first","second","third"]);
  await assistant.context().close();
  console.log(
    "Fixture model produced two labeled editable boxes and a bound connector",
  );
  // Sequence polling can hide a broken event stream. Check delivery of the
  // other editor's encrypted cursor through the actual Next.js connection.
  const network = await owner.context().newCDPSession(owner);
  await network.send("Network.enable");
  const received = new Set();
  network.on("Network.eventSourceMessageReceived", ({ data }) => {
    if (data.startsWith("p:")) received.add(data.slice(2));
  });
  const originalCanvas = await owner.locator(".canvas").elementHandle();
  await click(owner, "Share");
  await owner.waitForURL("**/r/room-*");
  assert.ok(await originalCanvas.evaluate((canvas) => canvas.isConnected));
  const link = owner.getByLabel("Invitation link", { exact: true });
  const url = await link.inputValue();
  await shot(owner, "share");
  await click(owner, "Close");
  const second = await profile("Jake");
  await second.goto(root);
  await second.getByRole("button", { name: "Jake" }).waitFor();
  await click(second, "Join Room");
  await second.getByLabel("Invitation link", { exact: true }).fill(url);
  await shot(second, "join");
  await second
    .getByRole("dialog")
    .getByRole("button", { name: "Join Room" })
    .click();
  await second.waitForURL(owner.url());
  await second.getByText(/Waiting for the owner/).waitFor();
  await shot(second, "waiting");
  await owner.getByText("Jake Lee", { exact: true }).waitFor();
  await shot(owner, "approval");
  await owner.setViewportSize({ width: 390, height: 842 });
  await shot(owner, "approval-mobile");
  await owner.setViewportSize({ width: 1440, height: 946 });
  const publicKey = await second.locator(".deviceKey code").innerText();
  owner.once("dialog", (d) => {
    assert.ok(d.message().includes(publicKey));
    return d.accept();
  });
  await click(owner, "Approve editor");
  await second.locator(".excalidraw canvas").first().waitFor();
  await click(owner, "Members");
  await owner.getByRole("button", { name: "Create invitation" }).waitFor();
  assert.equal(await link.count(), 0);
  await click(owner, "Create invitation");
  const viewer = await profile("Rae");
  const viewerURL = await link.inputValue();
  await click(owner, "Close");
  await viewer.goto(viewerURL);
  await viewer.getByText(/Waiting for the owner/).waitFor();
  owner.once("dialog", (d) => d.accept());
  await click(owner, "Approve viewer");
  for (const guest of [second, viewer]) {
    await expect(title(guest)).toHaveText("Launch plan");
    await expect(guest.getByRole("button", { name: "Rename Drawing" })).toHaveCount(0);
  }
  const renameRequest = owner.waitForRequest("**/api/rename");
  await rename("Team roadmap");
  assert.doesNotMatch((await renameRequest).postData(), /Team roadmap|Launch plan/);
  for (const guest of [second, viewer]) {
    await expect(title(guest)).toHaveText("Team roadmap");
    await getDoc(guest, "Team roadmap.excalidraw");
  }
  await viewer.context().close();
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
  await expect(owner.locator(".roomPointer span").filter({ hasText: "Jake Lee" })).toBeVisible();
  await expect(owner.locator(".editor > header [role=img]")).toHaveCount(0);
  await expect(owner.getByRole("button", { name: "Members", exact: true })).toBeVisible();
  await shot(owner, "room");
  assert.equal(
    (await getDoc(owner, "Team roadmap.excalidraw")).elements.length,
    doc.elements.length + 1,
  );
  console.log("Encrypted invite, approval and multi-profile edit verified");
  // The existing project should reopen the live drawing, without a fork.
  const sharedURL = owner.url();
  await click(owner, "Projects");
  await owner.locator(".card").filter({ hasText: "Team roadmap" }).first().click();
  await owner.waitForURL(sharedURL);
  await owner.locator(".excalidraw canvas").first().waitFor();
  await expect(title(owner)).toHaveText("Team roadmap");
  assert.equal((await getDoc(owner)).elements.length, doc.elements.length + 1);
  // Reload without the network, edit, and leave the room before reconnecting.
  // The other editor adds an independent change while this device is offline.
  const ids = async (page) =>
    (await getDoc(page)).elements.filter((e) => !e.isDeleted).map((e) => e.id).sort();
  const initialIDs = await ids(second);
  await second.waitForFunction(async () => !!(await caches.match("/")));
  await second.context().setOffline(true);
  await second.reload();
  await second.locator(".excalidraw canvas").first().waitFor();
  await second.getByText("Offline · Saved on this device").waitFor();
  await expect(title(second)).toHaveText("Team roadmap");
  await draw(second, 0.64, 0.7);
  const offlineIDs = await ids(second);
  assert.equal(offlineIDs.length, initialIDs.length + 1);
  await shot(second, "offline");
  await click(second, "Projects");
  await second.locator(".library").waitFor();
  await second.reload();
  await click(second, "Shared");
  await click(second, "Team roadmap · editor");
  await second.locator(".excalidraw canvas").first().waitFor();
  assert.deepEqual(await ids(second), offlineIDs);
  await click(second, "Projects");
  await second.locator(".library").waitFor();
  await click(second, "Projects");
  await draw(owner, 0.25, 0.72);
  const expected = [...new Set([...offlineIDs, ...(await ids(owner))])].sort();
  assert.equal(expected.length, initialIDs.length + 2);
  await second.context().setOffline(false);
  await expect.poll(() => ids(owner), { timeout: 10000 }).toEqual(expected);
  await click(second, "Shared");
  await click(second, "Team roadmap · editor");
  await second.locator(".excalidraw canvas").first().waitFor();
  assert.deepEqual(await ids(second), expected);
  await shot(owner, "synced");
  console.log("Offline reload, queued edits from Projects and merged changes verified");
  await click(owner, "Members");
  owner.once("dialog", (d) => d.accept());
  await click(owner.locator(".member").filter({ hasText: "Jake" }), "Remove");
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
