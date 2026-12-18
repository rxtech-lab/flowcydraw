import { test } from "node:test";
import assert from "node:assert/strict";
import {
  chatKey,
  forgetChat,
  readChat,
  rememberModel,
  rememberedModel,
  writeChat,
} from "../lib/agent";
import { actionFor, chat, steps, type Step, type Turn } from "../lib/agent/chat";
import { parseInline, parseMarkdown, safeHref } from "../lib/agent/markdown";

const store = new Map<string, string>();
Object.defineProperty(globalThis, "localStorage", {
  configurable: true,
  value: {
    getItem: (k: string) => store.get(k) ?? null,
    setItem: (k: string, v: string) => void store.set(k, v),
    removeItem: (k: string) => void store.delete(k),
  },
});

test("last picked model is restored while it is offered", () => {
  assert.equal(rememberedModel(["a", "b"]), "a");
  rememberModel("b");
  assert.equal(rememberedModel(["a", "b"]), "b");
  assert.equal(rememberedModel(["a", "c"]), "a");
});

test("chat is kept per document and removed when empty", () => {
  const turn: Turn = { prompt: "Hi", answer: "Hello", messages: [] };
  writeChat("one", { turns: [turn], latest: ["x"], made: ["x", "y"] });
  assert.deepEqual(readChat("one"), {
    turns: [turn],
    latest: ["x"],
    made: ["x", "y"],
  });
  assert.equal(readChat("two"), undefined);
  writeChat("one", {
    turns: Array.from({ length: 50 }, () => turn),
    latest: [],
    made: [],
  });
  assert.equal(readChat<Turn>("one")?.turns.length, 40);
  writeChat("one", { turns: [], latest: [], made: [] });
  assert.equal(store.has(chatKey("one")), false);
  writeChat("two", { turns: [turn], latest: [], made: [] });
  forgetChat("two");
  assert.equal(readChat("two"), undefined);
  store.set(chatKey("bad"), "{");
  assert.equal(readChat("bad"), undefined);
});

test("turn steps pair each tool call with its result", () => {
  const call = (id: string, name: string) => ({
    id,
    type: "function" as const,
    function: { name, arguments: "{}" },
  });
  const turn: Turn = {
    prompt: "Save Ocean",
    answer: "",
    messages: [
      { role: "user", content: "Save Ocean" },
      { role: "assistant", content: null, tool_calls: [call("1", "create_style")] },
      { role: "tool", tool_call_id: "1", content: "Style prepared." },
      { role: "assistant", content: null, tool_calls: [call("2", "save_style_preset")] },
      { role: "tool", tool_call_id: "2", content: "Saved · Ocean" },
    ],
  };
  assert.deepEqual(steps(turn), [
    { name: "create_style", result: "Style prepared." },
    { name: "save_style_preset", result: "Saved · Ocean" },
  ]);
  assert.deepEqual(steps({ prompt: "Hi", answer: "Hello", messages: [] }), []);
});

test("tool call errors stay in step history and let the agent ask a question", async () => {
  const requests: any[] = [];
  const replies = [
    {
      choices: [
        {
          finish_reason: "tool_calls",
          message: {
            role: "assistant",
            content: null,
            tool_calls: [
              {
                id: "call_1",
                type: "function",
                function: {
                  name: "connect_elements",
                  arguments: JSON.stringify({
                    target: "labels",
                    connections: [{ from: "Start", to: "End" }],
                  }),
                },
              },
            ],
          },
        },
      ],
    },
    {
      choices: [
        {
          finish_reason: "stop",
          message: {
            role: "assistant",
            content:
              "Several shapes share that label. Could you select the ones you want me to connect?",
          },
        },
      ],
    },
  ];
  const originalFetch = globalThis.fetch;
  globalThis.fetch = (async (_url: unknown, init?: RequestInit) => {
    requests.push(JSON.parse(String(init?.body)));
    const payload = replies.shift();
    return new Response(JSON.stringify(payload), { status: 200 });
  }) as typeof fetch;

  try {
    const liveSteps: Step[] = [];
    const turn = await chat(
      "test-model",
      "Connect Start to End",
      [],
      0,
      0,
      new AbortController().signal,
      async () => {
        throw Error(
          "Several shapes share that label. Select the ones to connect and try again.",
        );
      },
      (step) => liveSteps.push(step),
    );
    assert.equal(
      turn.answer,
      "Several shapes share that label. Could you select the ones you want me to connect?",
    );
    assert.deepEqual(steps(turn), [
      {
        name: "connect_elements",
        result:
          "Several shapes share that label. Select the ones to connect and try again.",
        error: true,
      },
    ]);
    assert.deepEqual(liveSteps, steps(turn));
    assert.equal(requests.length, 2);
    const toolMsg = requests[1].messages.at(-1);
    assert.deepEqual(toolMsg, {
      role: "tool",
      tool_call_id: "call_1",
      content:
        "Error: Several shapes share that label. Select the ones to connect and try again.",
    });
    assert.equal("error" in toolMsg, false);
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test("repeated tool errors pause tool calls so the agent asks a question", async () => {
  const requests: any[] = [];
  const replies = [
    {
      choices: [
        {
          finish_reason: "tool_calls",
          message: {
            role: "assistant",
            content: null,
            tool_calls: [
              {
                id: "call_a",
                type: "function",
                function: { name: "export_drawing", arguments: '{"format":"gif"}' },
              },
            ],
          },
        },
      ],
    },
    {
      choices: [
        {
          finish_reason: "tool_calls",
          message: {
            role: "assistant",
            content: null,
            tool_calls: [
              {
                id: "call_b",
                type: "function",
                function: { name: "export_drawing", arguments: '{"format":"png"}' },
              },
            ],
          },
        },
      ],
    },
    {
      choices: [
        {
          finish_reason: "stop",
          message: {
            role: "assistant",
            content: "Your canvas is empty. What would you like to draw first?",
          },
        },
      ],
    },
  ];
  const originalFetch = globalThis.fetch;
  globalThis.fetch = (async (_url: unknown, init?: RequestInit) => {
    requests.push(JSON.parse(String(init?.body)));
    return new Response(JSON.stringify(replies.shift()), { status: 200 });
  }) as typeof fetch;

  try {
    const turn = await chat(
      "test-model",
      "Export it",
      [],
      0,
      0,
      new AbortController().signal,
      async () => {
        throw Error("Add something to the drawing before exporting it.");
      },
    );
    assert.equal(requests.length, 3);
    assert.equal(requests[2].tool_choice, "none");
    assert.equal(
      turn.answer,
      "Your canvas is empty. What would you like to draw first?",
    );
    assert.deepEqual(steps(turn), [
      {
        name: "export_drawing",
        result: "Invalid drawing action. Try rephrasing your request.",
        error: true,
      },
      {
        name: "export_drawing",
        result: "Add something to the drawing before exporting it.",
        error: true,
      },
    ]);
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test("web agent validates add_text, add_shape, update_selection and insert_image", () => {
  const makeCall = (name: string, args: unknown) => ({
    id: "c1",
    type: "function" as const,
    function: { name, arguments: JSON.stringify(args) },
  });

  assert.deepEqual(
    actionFor(
      makeCall("add_text", {
        text: "  Project plan ",
        color: "#1971c2",
        fontSize: 36,
        fontFamily: 2,
      }),
    ),
    {
      name: "add_text",
      spec: {
        text: "Project plan",
        color: "#1971c2",
        fontSize: 36,
        fontFamily: 2,
      },
    },
  );

  assert.deepEqual(
    actionFor(
      makeCall("add_shape", {
        shape: "circle",
        label: "Start",
        strokeColor: "#1971c2",
        backgroundColor: "#a5d8ff",
        strokeWidth: 3,
        strokeStyle: "dashed",
        width: 160,
      }),
    ),
    {
      name: "add_shape",
      spec: {
        shape: "circle",
        label: "Start",
        strokeColor: "#1971c2",
        backgroundColor: "#a5d8ff",
        strokeWidth: 3,
        strokeStyle: "dashed",
        width: 160,
        height: undefined,
      },
    },
  );

  assert.deepEqual(
    actionFor(
      makeCall("update_selection", {
        strokeColor: "#e03131",
        backgroundColor: "transparent",
        textColor: "#1e1e1e",
        strokeWidth: 4,
        strokeStyle: "dotted",
        fontSize: 28,
        fontFamily: 3,
        scale: 1.5,
        width: 240,
        height: 180,
      }),
    ),
    {
      name: "update_selection",
      changes: {
        strokeColor: "#e03131",
        backgroundColor: "transparent",
        textColor: "#1e1e1e",
        strokeWidth: 4,
        strokeStyle: "dotted",
        fontSize: 28,
        fontFamily: 3,
        scale: 1.5,
        width: 240,
        height: 180,
      },
    },
  );

  assert.deepEqual(actionFor(makeCall("insert_image", { index: 2, width: 320 })), {
    name: "insert_image",
    index: 2,
    width: 320,
  });

  for (const bad of [
    makeCall("connect_elements", {target:"labels", connections:[]}),
    makeCall("connect_elements", {target:"labels", connections:[{from:"a",to:"b",allTo:"true"}]}),
    makeCall("connect_elements", {target:"selection", connections:[{from:"a",to:"b"}]}),
    makeCall("connect_elements", {target:"all", connections:[{from:"a",to:"b"}]}),
    makeCall("add_text", { text: "   " }),
    makeCall("add_shape", { shape: "line", label: "Nope" }),
    makeCall("update_selection", {}),
    makeCall("insert_image", { index: 5 }),
  ]) {
    assert.throws(() => actionFor(bad));
  }
});

test("markdown parser handles blocks, inline styles, snake_case and safe links", () => {
  const blocks = parseMarkdown(
    [
      "## Summary",
      "",
      "Updated **circle** with `update_selection` and *dashed* line.",
      "",
      "- Changed color to ~~red~~ **blue**",
      "- Docs: [Flowcy](https://flowcy.dev) and [bad](javascript:alert(1))",
      "",
      "```json",
      '{"shape":"circle"}',
      "```",
      "",
      "> Ready to edit",
    ].join("\n"),
  );
  assert.equal(blocks[0].type, "heading");
  assert.equal(blocks[1].type, "paragraph");
  assert.equal(blocks[2].type, "list");
  assert.equal(blocks[3].type, "code");
  assert.equal(blocks[4].type, "blockquote");

  // snake_case identifiers stay intact instead of triggering _italic_
  assert.deepEqual(parseInline("use add_text and update_selection now"), [
    { type: "text", text: "use add_text and update_selection now" },
  ]);

  assert.equal(safeHref("https://flowcy.dev"), "https://flowcy.dev/");
  assert.equal(safeHref("mailto:hi@flowcy.dev"), "mailto:hi@flowcy.dev");
  assert.equal(safeHref("javascript:alert(1)"), null);
  assert.equal(safeHref("data:text/html,<script>"), null);
});
