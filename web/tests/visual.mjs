// Render the original, unmodified fixtures with the official Excalidraw exporter.
import { chromium } from "@playwright/test";
import { build } from "esbuild";
import { mkdir, readFile, writeFile } from "node:fs/promises";
import { join } from "node:path";

const output = process.argv[2];
await mkdir(output, { recursive: true });

// Maximum errors [pixel, 8-point block] in RGB levels at 50%, 100%, 200%.
// Keep these independent of both renderers. See shared/parity/README.md.
// prettier-ignore
const fixtures = {
  "fixtures/drawings/Coffee ritual": {
    light: [[4.5, 2.6], [4.7, 2.7], [4.8, 2.7]],
    dark:  [[4.1, 2.4], [4.3, 2.5], [4.4, 2.5]],
  },
  "fixtures/drawings/Release roadmap": {
    light: [[6.3, 3.2], [7.1, 3.6], [7.2, 3.5]],
    dark:  [[6.1, 3.2], [7.0, 3.6], [7.1, 3.5]],
  },
  "fixtures/drawings/Studio sign in": {
    light: [[12.6, 5.2], [14.9, 5.8], [15.6, 5.6]],
    dark:  [[11.7, 5.0], [13.9, 5.6], [14.6, 5.3]],
  },
  "parity/Arrow label": {
    light: [[5.0, 3.1], [2.9, 1.4], [3.0, 1.4]],
    dark:  [[4.5, 2.9], [2.5, 1.2], [2.5, 1.2]],
  },
};

const bundle = await build({
  stdin: {
    contents:
      'export { exportToCanvas, getCommonBounds, restoreElements } from "@excalidraw/excalidraw"',
    resolveDir: process.cwd(),
  },
  bundle: true,
  write: false,
  format: "iife",
  globalName: "Excalidraw",
  define: { "process.env.NODE_ENV": '"production"' },
  minify: true,
});
const browser = await chromium.launch();
try {
  const page = await browser.newPage({ deviceScaleFactor: 1 });
  // No app server or CDN. Only resolve assets from the installed package.
  const origin = "https://visual.test";
  await page.route("**/*", (route) => {
    const url = new URL(route.request().url());
    if (url.origin !== origin) return route.abort();
    if (url.pathname === "/") {
      return route.fulfill({
        contentType: "text/html",
        body: '<script>window.EXCALIDRAW_ASSET_PATH = "/"</script>',
      });
    }
    if (/^\/fonts\/[\w -]+\/[\w-]+\.woff2$/.test(url.pathname)) {
      return route.fulfill({
        path: "node_modules/@excalidraw/excalidraw/dist/prod" + url.pathname,
      });
    }
    return route.abort();
  });
  await page.goto(origin);
  await page.addScriptTag({ content: bundle.outputFiles[0].text });
  const cases = [];
  for (const [fixture, limits] of Object.entries(fixtures)) {
    const scene = JSON.parse(
      await readFile("../shared/" + fixture + ".excalidraw", "utf8"),
    );
    for (const theme of ["light", "dark"]) {
      for (const [index, scale] of [0.5, 1, 2].entries()) {
        const name = fixture.split("/").pop() + "-" + theme + "-" + scale * 100;
        const dark = theme === "dark";
        const { png, x, y } = await page.evaluate(
          async ({ scene, scale, dark }) => {
            const padding = 16;
            const [left, top] = Excalidraw.getCommonBounds(
              Excalidraw.restoreElements(scene.elements, null),
            );
            const canvas = await Excalidraw.exportToCanvas({
              ...scene,
              appState: {
                ...scene.appState,
                exportBackground: true,
                exportWithDarkMode: dark,
                exportScale: scale,
              },
              exportPadding: padding,
              getDimensions: (width, height) => ({
                width: Math.ceil(width * scale),
                height: Math.ceil(height * scale),
                scale,
              }),
            });
            for (const element of scene.elements.filter(
              (e) => e.type === "text",
            )) {
              const family = element.fontFamily === 1 ? "Virgil" : "Excalifont";
              if (
                !(await document.fonts.load("20px " + family, element.text))
                  .length
              )
                throw new Error("Missing reference font " + family);
            }
            return {
              png: canvas.toDataURL().split(",")[1],
              x: padding - left,
              y: padding - top,
            };
          },
          { scene, scale, dark },
        );
        await writeFile(
          join(output, name + "-excalidraw.png"),
          Buffer.from(png, "base64"),
        );
        const [limit, blockLimit] = limits[theme][index];
        cases.push({
          name,
          fixture,
          scale,
          dark,
          x,
          y,
          limit,
          blockLimit,
          labels: scene.elements
            .filter((e) => e.type === "text" && !e.isDeleted && e.text)
            .map(({ id, x, y, width, height }) => ({
              id,
              x,
              y,
              width,
              height,
            })),
        });
      }
    }
  }
  await writeFile(join(output, "cases.json"), JSON.stringify(cases, null, 2));
} finally {
  await browser.close();
}
