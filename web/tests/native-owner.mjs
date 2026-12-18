import { expect } from "@playwright/test";
import { spawn } from "node:child_process";
import { once } from "node:events";
import { existsSync, mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { resolve } from "node:path";

// On macOS, run the browser suite with FLOWCY_NATIVE_INTEROP=1 to exercise the
// Swift owner against the same Go API and database as the Chromium guest.
export async function nativeOwner({
  root,
  session,
  profile,
  draw,
  getDoc,
  shot,
}) {
  const dir = process.env.TMPDIR;
  const exchange = mkdtempSync(resolve(dir, "room-"));
  const owner = spawn(
    "swift",
    [
      "test",
      "--disable-automatic-resolution",
      "--scratch-path",
      resolve(dir, "interop-swift"),
      "--filter",
      "nativeOwnerWebGuest",
    ],
    {
      cwd: "../ios",
      stdio: "inherit",
      env: {
        ...process.env,
        FLOWCY_TEST_ORIGIN: root,
        FLOWCY_TEST_ROOM: exchange,
        FLOWCY_TEST_SESSION: session("Mac owner"),
      },
    },
  );
  const done = once(owner, "exit");
  const invite = resolve(exchange, "invite");
  const guest = await profile("Browser guest");
  try {
    await expect
      .poll(() => existsSync(invite) || owner.exitCode !== null, {
        timeout: 300000,
      })
      .toBe(true);
    expect(owner.exitCode).toBeNull();
    await guest.goto(root + readFileSync(invite, "utf8"));
    await guest.waitForURL("**/r/room-*");
    await guest.getByText(/Waiting for the owner/).waitFor();
    const publicKey = await guest.locator(".deviceKey code").innerText();
    writeFileSync(resolve(exchange, "guest"), publicKey);
    await guest.locator(".excalidraw canvas").first().waitFor();
    await expect(
      guest.getByText("Design review", { exact: true }),
    ).toBeVisible();
    expect((await getDoc(guest)).elements[0].text).toBe("From the Mac");
    await draw(guest);
    expect((await done)[0]).toBe(0);
    const elements = async () =>
      (await getDoc(guest)).elements.filter((e) => !e.isDeleted);
    await expect
      .poll(elements, { timeout: 10000 })
      .toContainEqual(expect.objectContaining({ text: "Back online" }));
    await guest.reload();
    await guest.locator(".excalidraw canvas").first().waitFor();
    await expect
      .poll(elements)
      .toEqual(
        expect.arrayContaining([
          expect.objectContaining({ text: "From the Mac" }),
          expect.objectContaining({ type: "rectangle" }),
          expect.objectContaining({ text: "Back online" }),
        ]),
      );
    await shot(guest, "native-owner");
    console.log(
      "Swift owner approved Chromium guest, exchanged edits and reconnected",
    );
  } finally {
    owner.kill();
    await guest.context().close();
  }
}
