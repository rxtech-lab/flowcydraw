import { useEffect, useRef, useState } from "react";
import {
  convertToExcalidrawElements,
  exportToCanvas,
} from "@excalidraw/excalidraw";
import type { AppState } from "@excalidraw/excalidraw/types";
import { Check, Download, Pencil, Trash2, Palette } from "lucide-react";
import { localFont, shaped } from "../lib/styleElements";
import { Dialog } from "./Studio";
import { t } from "../lib/i18n";
import { id } from "../lib/projects";
import {
  outlines,
  type Style,
  type Catalog,
  lagoon,
  validStyle,
  parseStyle,
  uniqueStyle,
  styleLimit,
  activeStyle,
} from "../lib/styles";

export function itemStyle(s?: Style, text = false) {
  return {
    currentItemStrokeColor: s
      ? text
        ? s.textColor
        : s.strokeColor
      : "#1e1e1e",
    currentItemBackgroundColor: s?.backgroundColor ?? "transparent",
    currentItemFillStyle: s?.fillStyle ?? "solid",
    currentItemStrokeWidth: s?.strokeWidth ?? 2,
    currentItemStrokeStyle: s?.strokeStyle ?? "solid",
    currentItemRoughness: s?.roughness ?? 1,
    currentItemFontFamily: localFont(s?.fontName, s?.fontFamily ?? 5),
    currentItemFontSize: s?.fontSize ?? 20,
    currentItemRoundness: s?.rounded === false ? "sharp" : "round",
  } satisfies Partial<AppState>;
}

export function flowchart(steps: string[], y: number, s?: Style) {
  const line = s && {
    strokeColor: s.strokeColor,
    strokeStyle: s.strokeStyle,
    strokeWidth: s.strokeWidth,
    roughness: s.roughness,
  };
  const boxes = steps.map((text, i) => ({
    ...line,
    id: id(),
    type: "rectangle" as const,
    x: 100 + 234 * i,
    y,
    width: 168,
    height: 80,
    backgroundColor:
      s?.backgroundColor ?? ["#d0ebff", "#e5dbff", "#c3fae8"][i % 3],
    ...(s && {
      fillStyle: s.fillStyle,
      roundness: s.rounded ? { type: 3 as const } : null,
    }),
    label: {
      text,
      ...(s && {
        strokeColor: s.textColor,
        fontFamily: localFont(s.fontName, s.fontFamily),
        fontSize: s.fontSize,
      }),
    },
  }));
  return convertToExcalidrawElements(
    [
      ...boxes,
      ...boxes.slice(1).map((box, i) => ({
        ...line,
        type: "arrow" as const,
        x: boxes[i].x + 170,
        y: y + 40,
        points: [
          [0, 0],
          [60, 0],
        ] as [number, number][],
        start: { id: boxes[i].id },
        end: { id: box.id },
      })),
    ],
    { regenerateIds: false },
  ).flatMap((e) => shaped(e, s?.outline));
}
function Preview({ style }: { style?: Style }) {
  const ref = useRef<HTMLDivElement>(null);
  useEffect(() => {
    let live = true;
    const elements = flowchart(
      [t("Draft"), t("Review"), t("Ship")],
      0,
      style,
    ).map((e, i) => ({ ...e, seed: 100000 + 7919 * i }));
    void exportToCanvas({
      elements,
      files: null,
      appState: { exportBackground: true, viewBackgroundColor: "#ffffff" },
      exportPadding: 15,
    }).then((canvas: HTMLCanvasElement) => {
      if (live) ref.current?.replaceChildren(canvas);
    });
    return () => {
      live = false;
    };
  }, [style]);
  return (
    <div
      className="stylePreview"
      ref={ref}
      aria-label={t("Flowchart preview")}
    />
  );
}

function shapeName(s: Style) {
  if (!s.outline) return "Rectangle";
  return (
    Object.entries(outlines).find(
      ([, xy]) => String(xy) === String(s.outline),
    )?.[0] ?? "Custom shape"
  );
}
const fonts = { 1: "Virgil", 2: "Helvetica", 3: "Monospace", 5: "Excalifont" };
export function Styles({
  catalog,
  save,
  close,
}: {
  catalog: Catalog;
  save: (c: Catalog) => void;
  close: () => void;
}) {
  const { styles, active } = catalog;
  const file = useRef<HTMLInputElement>(null);
  const [edit, setEdit] = useState<{
      style: Style;
      original?: Style;
      install?: boolean;
    }>(),
    [error, setError] = useState(""),
    [notice, setNotice] = useState(""),
    [activate, setActivate] = useState(true);
  const s = edit?.style;
  function patch(p: Partial<Style>) {
    if (edit) setEdit({ ...edit, style: { ...edit.style, ...p } });
  }
  function back() {
    setError("");
    setNotice("");
    if (edit) setEdit(undefined);
    else close();
  }
  useEffect(() => {
    if (notice) {
      const timer = setTimeout(() => setNotice(""), 2000);
      return () => clearTimeout(timer);
    }
  }, [notice]);
  function commit(c: Catalog, message: string) {
    try {
      save(c);
      setError("");
      setEdit(undefined);
      setNotice(t(message));
    } catch {
      setError(t("Could not save style."));
    }
  }
  function submit(style: Style) {
    if (!validStyle(style)) return;
    const old = edit?.original;
    if (
      uniqueStyle(
        style,
        styles.filter((x) => x !== old),
      ).name !== style.name
    ) {
      setError(t("A style with this name already exists."));
      return;
    }
    commit(
      {
        styles: old
          ? styles.map((x) => (x === old ? style : x))
          : [...styles, style],
        active: (old ? old.name === active : activate) ? style.name : active,
      },
      edit?.install ? "Style installed" : "Style saved",
    );
  }
  function download(style: Style) {
    const a = document.createElement("a");
    a.href = URL.createObjectURL(
      new Blob([JSON.stringify(style)], { type: "application/octet-stream" }),
    );
    a.download = style.name + ".flowcystyle";
    a.click();
    setTimeout(() => URL.revokeObjectURL(a.href), 5000);
    setNotice(t("Style exported"));
  }
  function card(style?: Style) {
    const selected = active === style?.name;
    return (
      <article key={style?.name ?? ""} className={selected ? "chosen" : ""}>
        <button
          aria-pressed={selected}
          onClick={() =>
            commit({ styles, active: style?.name }, "Default style updated")
          }
        >
          <Preview style={style} />
          <b>
            {selected && <Check />}
            {style?.name ?? t("Classic")}
          </b>
        </button>
        {style && (
          <div>
            <button
              aria-label={t("Edit Style")}
              onClick={() => {
                setNotice("");
                setEdit({ style, original: style });
              }}
            >
              <Pencil />
            </button>
            <button aria-label={t("Export")} onClick={() => download(style)}>
              <Download />
            </button>
            <button
              aria-label={t("Delete")}
              onClick={() => {
                if (confirm(t("Delete this style?") + " " + style.name))
                  commit(
                    {
                      styles: styles.filter((x) => x !== style),
                      active: selected ? undefined : active,
                    },
                    "Style deleted",
                  );
              }}
            >
              <Trash2 />
            </button>
          </div>
        )}
      </article>
    );
  }
  return (
    <Dialog
      name={
        edit?.install
          ? "Install Style"
          : edit?.original
            ? "Edit Style"
            : edit
              ? "New Style"
              : "Drawing Styles"
      }
      close={back}
    >
      {s ? (
        <form
          className="styleEdit"
          onSubmit={(e) => {
            e.preventDefault();
            submit(s);
          }}
        >
          {edit?.install && (
            <div className="installName">
              <Palette />
              <h3>{s.name}</h3>
            </div>
          )}
          <Preview style={s} />
          {edit?.install ? (
            <div className="installSummary">
              <span>
                {t(shapeName(s))} · {s.fontName ?? fonts[s.fontFamily]} ·{" "}
                {s.fontSize} pt
              </span>
              {[s.strokeColor, s.backgroundColor, s.textColor].map(
                (color, i) => (
                  <i key={i} title={color} style={{ backgroundColor: color }} />
                ),
              )}
            </div>
          ) : (
            <>
              <label>
                {t("Name")}
                <input
                  required
                  value={s.name}
                  onChange={(e) => patch({ name: e.target.value })}
                />
              </label>
              <fieldset>
                <legend>{t("Shapes")}</legend>
                <label>
                  {t("Node shape")}
                  <select
                    value={shapeName(s)}
                    onChange={(e) =>
                      patch({
                        outline:
                          outlines[e.target.value as keyof typeof outlines],
                      })
                    }
                  >
                    <option value="Rectangle">{t("Rectangle")}</option>
                    {Object.keys(outlines).map((name) => (
                      <option key={name} value={name}>
                        {t(name)}
                      </option>
                    ))}
                    {shapeName(s) === "Custom shape" && (
                      <option value="Custom shape">{t("Custom shape")}</option>
                    )}
                  </select>
                </label>
                <label>
                  {t("Stroke")}
                  <input
                    type="color"
                    value={s.strokeColor}
                    onChange={(e) => patch({ strokeColor: e.target.value })}
                  />
                </label>
                <label>
                  {t("Transparent fill")}
                  <input
                    type="checkbox"
                    checked={s.backgroundColor === "transparent"}
                    onChange={(e) =>
                      patch({
                        backgroundColor: e.target.checked
                          ? "transparent"
                          : lagoon.backgroundColor,
                      })
                    }
                  />
                </label>
                {s.backgroundColor !== "transparent" && (
                  <>
                    <label>
                      {t("Fill")}
                      <input
                        type="color"
                        value={s.backgroundColor}
                        onChange={(e) =>
                          patch({ backgroundColor: e.target.value })
                        }
                      />
                    </label>
                    <label>
                      {t("Fill pattern")}
                      <select
                        value={s.fillStyle}
                        onChange={(e) =>
                          patch({
                            fillStyle: e.target.value as Style["fillStyle"],
                          })
                        }
                      >
                        {["solid", "hachure", "cross-hatch"].map((v) => (
                          <option key={v} value={v}>
                            {t(v)}
                          </option>
                        ))}
                      </select>
                    </label>
                  </>
                )}
                <label>
                  {t("Stroke width")}
                  <input
                    type="number"
                    min={1}
                    max={6}
                    value={s.strokeWidth}
                    onChange={(e) => patch({ strokeWidth: +e.target.value })}
                  />
                </label>
                <label>
                  {t("Stroke pattern")}
                  <select
                    value={s.strokeStyle}
                    onChange={(e) =>
                      patch({
                        strokeStyle: e.target.value as Style["strokeStyle"],
                      })
                    }
                  >
                    {["solid", "dashed", "dotted"].map((v) => (
                      <option key={v} value={v}>
                        {t(v)}
                      </option>
                    ))}
                  </select>
                </label>
                <label>
                  {t("Roughness")}
                  <input
                    type="number"
                    min={0}
                    max={2}
                    value={s.roughness}
                    onChange={(e) => patch({ roughness: +e.target.value })}
                  />
                </label>
                {!s.outline && (
                  <label>
                    {t("Rounded corners")}
                    <input
                      type="checkbox"
                      checked={s.rounded}
                      onChange={(e) => patch({ rounded: e.target.checked })}
                    />
                  </label>
                )}
              </fieldset>
              <fieldset>
                <legend>{t("Text")}</legend>
                <label>
                  {t("Text color")}
                  <input
                    type="color"
                    value={s.textColor}
                    onChange={(e) => patch({ textColor: e.target.value })}
                  />
                </label>
                <label>
                  {t("Installed font")}
                  <input
                    placeholder="Georgia"
                    value={s.fontName ?? ""}
                    onChange={(e) =>
                      patch({ fontName: e.target.value || undefined })
                    }
                  />
                </label>
                <label>
                  {t(s.fontName ? "Fallback font" : "Font")}
                  <select
                    value={s.fontFamily}
                    onChange={(e) =>
                      patch({
                        fontFamily: +e.target.value as Style["fontFamily"],
                      })
                    }
                  >
                    {Object.entries(fonts).map(([v, f]) => (
                      <option key={v} value={v}>
                        {f}
                      </option>
                    ))}
                  </select>
                </label>
                <label>
                  {t("Font size")}
                  <input
                    type="number"
                    min={12}
                    max={36}
                    value={s.fontSize}
                    onChange={(e) => patch({ fontSize: +e.target.value })}
                  />
                </label>
              </fieldset>
            </>
          )}
          {!edit?.original && (
            <label>
              {t("Use as default")}
              <input
                type="checkbox"
                checked={activate}
                onChange={(e) => setActivate(e.target.checked)}
              />
            </label>
          )}
          <footer>
            <button type="button" onClick={back}>
              {t("Cancel")}
            </button>
            <button className="primary" disabled={!validStyle(s)}>
              {t(edit?.install ? "Install Style" : "Save")}
            </button>
          </footer>
        </form>
      ) : (
        <>
          <p>
            {t(
              "Choose a default for new shapes, text and agent diagrams. Existing elements keep their style.",
            )}
          </p>
          <div className="styleTools">
            <button
              className="primary"
              onClick={() => {
                setActivate(true);
                setNotice("");
                setEdit({
                  style: uniqueStyle(
                    {
                      ...(activeStyle(catalog) ?? lagoon),
                      name: t("New Style"),
                    },
                    styles,
                  ),
                });
              }}
            >
              {t("New Style")}
            </button>
            <button onClick={() => file.current?.click()}>{t("Import")}</button>
            <input
              hidden
              style={{ display: "none" }}
              ref={file}
              type="file"
              accept=".flowcystyle"
              onChange={async (e) => {
                const f = e.target.files?.[0];
                e.target.value = "";
                if (!f) return;
                try {
                  if (f.size > styleLimit) throw Error();
                  const style = uniqueStyle(parseStyle(await f.text()), styles);
                  setError("");
                  setNotice("");
                  setActivate(true);
                  setEdit({ style, install: true });
                } catch {
                  setError(t("Invalid or unsupported FlowcyDraw style."));
                }
              }}
            />
          </div>
          <div className="styleCards">
            {card()}
            {styles.map(card)}
          </div>
        </>
      )}
      {(notice || error) && (
        <div className="styleToast" role="status">
          {error || notice}
        </div>
      )}
    </Dialog>
  );
}
