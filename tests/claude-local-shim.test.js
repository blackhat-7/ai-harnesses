const assert = require("node:assert/strict");
const test = require("node:test");

const {
  cloudRequest,
  forwardHeaders,
  recoverCalls,
  rewriteRequest,
  textMessage,
  unwrapEvents,
  unwrapReply,
  webSearchQuery,
} = require("../scripts/claude-local-shim.mjs");

const reminder = (text) => ({ type: "text", text: `<system-reminder>\n${text}\n</system-reminder>` });

test("system messages become reminders in the user turn they follow", () => {
  const result = { type: "tool_result", tool_use_id: "t1", content: "ok" };
  const request = {
    system: [{ type: "text", text: "You are Claude Code." }],
    messages: [
      { role: "user", content: "hi" },
      { role: "system", content: "# Environment" },
      { role: "assistant", content: [{ type: "tool_use", id: "t1", name: "Bash", input: {} }] },
      { role: "user", content: [result] },
      { role: "system", content: [{ type: "text", text: "# Environment update" }, { type: "tool_addition" }] },
    ],
  };

  const rewritten = JSON.parse(rewriteRequest(JSON.stringify(request)));

  assert.deepEqual(rewritten.system, request.system);
  assert.deepEqual(rewritten.messages, [
    { role: "user", content: [{ type: "text", text: "hi" }, reminder("# Environment")] },
    request.messages[2],
    { role: "user", content: [result, reminder("# Environment update")] },
  ]);
});

test("a new system message only extends the prompt the server has cached", () => {
  const turn = [
    { role: "user", content: "hi" },
    { role: "system", content: "# Environment" },
    { role: "assistant", content: [{ type: "tool_use", id: "t1", name: "Bash", input: { command: "cd sub" } }] },
    { role: "user", content: [{ type: "tool_result", tool_use_id: "t1", content: "" }] },
  ];
  const next = [...turn, { role: "system", content: "# Environment update" }];
  const rewrite = (messages) => JSON.parse(rewriteRequest(JSON.stringify({ system: "base", messages })));

  const [before, after] = [rewrite(turn), rewrite(next)];

  assert.equal(after.system, before.system);
  assert.deepEqual(after.messages.slice(0, 2), before.messages.slice(0, 2));
  assert.deepEqual(after.messages[2].content.slice(0, -1), before.messages[2].content);
});

test("a system message with no user turn before it joins the next one, or stands alone at the end", () => {
  const rewrite = (messages) => JSON.parse(rewriteRequest(JSON.stringify({ messages }))).messages;

  assert.deepEqual(rewrite([{ role: "system", content: "context" }, { role: "user", content: "hi" }]), [
    { role: "user", content: [reminder("context"), { type: "text", text: "hi" }] },
  ]);
  assert.deepEqual(
    rewrite([{ role: "user", content: "hi" }, { role: "assistant", content: "hello" }, { role: "system", content: "note" }]),
    [{ role: "user", content: "hi" }, { role: "assistant", content: "hello" }, { role: "user", content: [reminder("note")] }],
  );
});

test("display names, including a [1m] selection, become server model ids", () => {
  const models = { "Qwen-Q4_K_M": "/models/Qwen-Q4_K_M.gguf" };
  const body = JSON.stringify({ model: "Qwen-Q4_K_M[1m]", messages: [{ role: "user", content: "hi" }] });

  const result = JSON.parse(rewriteRequest(body, models));

  assert.equal(result.model, "/models/Qwen-Q4_K_M.gguf");
});

test("schema properties named $ref are dropped, $ref references are kept", () => {
  const body = JSON.stringify({
    messages: [{ role: "user", content: "hi" }],
    tools: [
      { name: "first", input_schema: { type: "object", properties: { $ref: { type: "string" } } } },
      { name: "unaffected", input_schema: { type: "object", properties: { id: { type: "string" } } } },
      {
        name: "create_dashboard",
        input_schema: {
          $defs: { Ref: { type: "object", properties: { $ref: { type: "string" }, id: { type: "string" } }, required: ["$ref", "id"] } },
          type: "object",
          properties: { spec: { $ref: "#/$defs/Ref" } },
        },
      },
    ],
  });

  const tools = JSON.parse(rewriteRequest(body)).tools;
  const schema = tools[2].input_schema;

  // Every tool is visited, not just the first one with a "$ref" property.
  assert.deepEqual(Object.keys(tools[0].input_schema.properties), []);
  assert.deepEqual(Object.keys(tools[1].input_schema.properties), ["id"]);
  assert.deepEqual(Object.keys(schema.$defs.Ref.properties), ["id"]);
  assert.deepEqual(schema.$defs.Ref.required, ["id"]);
  assert.equal(schema.properties.spec.$ref, "#/$defs/Ref");
});

test("unknown models and plain requests are forwarded byte for byte", () => {
  const body = JSON.stringify({ model: "gpt-oss:20b", messages: [{ role: "user", content: "hi" }] });

  assert.equal(rewriteRequest(body, { "Qwen-Q4_K_M": "/models/Qwen-Q4_K_M.gguf" }), body);
});

// Auto mode's safety check as Claude Code 2.1.312 sends it: the main model's name, its own system prompt.
const safetyCheck = {
  model: "Flash-Next",
  system: [{ type: "text", text: "You are a security monitor for autonomous AI coding agents.\n\n## Context\n..." }],
  messages: [{ role: "user", content: [{ type: "text", text: "<transcript>\n" }] }],
  stop_sequences: ["</block>"],
};

test("with a helper model, Claude models, WebSearch and safety checks go to Anthropic", () => {
  const haiku = JSON.stringify({ model: "claude-haiku-5-5", messages: [{ role: "user", content: "title?" }] });
  const search = { model: "Flash-Next", tools: [{ type: "web_search_20250305", name: "web_search" }], messages: [] };
  const local = JSON.stringify({ model: "Flash-Next", tools: [{ name: "Bash" }], messages: [] });

  assert.equal(cloudRequest(haiku, "claude-haiku-5-5"), haiku);
  assert.deepEqual(JSON.parse(cloudRequest(JSON.stringify(search), "claude-haiku-5-5")), {
    ...search,
    model: "claude-haiku-5-5",
    output_config: { effort: "low" },
  });
  assert.deepEqual(JSON.parse(cloudRequest(JSON.stringify(safetyCheck), "claude-haiku-5-5")), {
    ...safetyCheck,
    model: "claude-haiku-5-5",
  });
  assert.equal(cloudRequest(local, "claude-haiku-5-5"), null);
});

test("a safety check for an Opus main agent goes to the helper, not Opus", () => {
  const opusCheck = JSON.stringify({ ...safetyCheck, model: "claude-opus-5-5" });

  assert.equal(JSON.parse(cloudRequest(opusCheck, "claude-haiku-5-5")).model, "claude-haiku-5-5");
});

test("a search goes to the helper without the session's thinking, at low effort", () => {
  const search = {
    model: "Flash-Next",
    thinking: { type: "adaptive" },
    output_config: { effort: "max" },
    tools: [{ type: "web_search_20250305", name: "web_search" }],
    messages: [],
  };

  const sent = JSON.parse(cloudRequest(JSON.stringify(search), "claude-haiku-5-5"));

  assert.equal(sent.thinking, undefined);
  assert.deepEqual(sent.output_config, { effort: "low" });
});

test("a turn that only quotes the safety check's prompt stays local", () => {
  const quoted = { model: "Flash-Next", system: "You are Claude Code.", messages: [{ role: "user", content: safetyCheck.system }] };

  assert.equal(cloudRequest(JSON.stringify(quoted), "claude-haiku-5-5"), null);
});

test("without a helper model, everything stays local", () => {
  const haiku = JSON.stringify({ model: "claude-haiku-5-5", messages: [] });
  const search = JSON.stringify({ model: "Flash-Next", tools: [{ type: "web_search_20250305" }], messages: [] });

  assert.equal(cloudRequest(haiku, ""), null);
  assert.equal(cloudRequest(search, undefined), null);
  assert.equal(cloudRequest(JSON.stringify(safetyCheck), ""), null);
});

// The notes' wording is the user's to change, so these tests only look at where the block lands.
const notes = "# Local model server\n- Keep reports short.";
const notesBlock = { type: "text", text: notes };
// A main agent or subagent turn: a system prompt and tools.
const agentTurn = {
  model: "Flash-Next",
  system: [{ type: "text", text: "You are Claude Code." }],
  tools: [{ name: "Bash", input_schema: { type: "object" } }],
  messages: [{ role: "user", content: "hi" }],
};
const withNotes = (request) => JSON.parse(rewriteRequest(JSON.stringify(request), {}, notes));

test("agent turns get the notes as the last text block of system, the same on every turn", () => {
  const later = { ...agentTurn, messages: [...agentTurn.messages, { role: "assistant", content: "hello" }, { role: "user", content: "more" }] };

  assert.deepEqual(withNotes(agentTurn).system, [...agentTurn.system, notesBlock]);
  assert.deepEqual(withNotes({ ...agentTurn, system: "You are a subagent." }).system, [{ type: "text", text: "You are a subagent." }, notesBlock]);
  assert.deepEqual(withNotes(later).system, withNotes(agentTurn).system);
});

test("safety checks, WebSearch and helper calls without tools do not get the notes", () => {
  const check = { ...safetyCheck, tools: agentTurn.tools };
  const search = {
    model: "Flash-Next",
    system: [{ type: "text", text: "You are an assistant for performing a web search tool use" }],
    tools: [{ type: "web_search_20250305", name: "web_search" }],
    messages: agentTurn.messages,
  };
  const title = { model: "Flash-Next", system: [{ type: "text", text: "Write a title." }], messages: agentTurn.messages };

  assert.equal(withNotes(agentTurn).system.at(-1).text, notes);
  for (const request of [check, search, title, { ...title, tools: [] }]) {
    assert.deepEqual(withNotes(request).system, request.system);
  }
});

test("with no notes, an agent turn is forwarded byte for byte", () => {
  const body = JSON.stringify(agentTurn);

  assert.equal(rewriteRequest(body, {}, ""), body);
  assert.equal(rewriteRequest(body), body);
  assert.notEqual(rewriteRequest(body, {}, notes), body);
});

test("a WebSearch request gives its query with domain filters as site: terms", () => {
  const search = JSON.stringify({
    model: "Flash-Next",
    tools: [{ type: "web_search_20250305", name: "web_search", allowed_domains: ["github.com"], blocked_domains: ["reddit.com"] }],
    messages: [{ role: "user", content: [{ type: "text", text: "Perform a web search for the query: llama.cpp release" }] }],
  });
  const turn = JSON.stringify({ model: "Flash-Next", tools: [{ name: "Bash" }], messages: [{ role: "user", content: "hi" }] });

  assert.equal(webSearchQuery(search), "llama.cpp release site:github.com -site:reddit.com");
  assert.equal(webSearchQuery(turn), null);
});

test("a text reply is an Anthropic message, streamed as events when asked", () => {
  const plain = JSON.parse(textMessage({ model: "m" }, "results").body);
  const events = textMessage({ model: "m", stream: true }, "results")
    .body.trim()
    .split("\n\n")
    .map((event) => JSON.parse(event.split("\ndata: ")[1]));

  assert.deepEqual(plain.content, [{ type: "text", text: "results" }]);
  assert.equal(plain.stop_reason, "end_turn");
  assert.deepEqual(
    events.map((event) => event.type),
    ["message_start", "content_block_start", "content_block_delta", "content_block_stop", "message_delta", "message_stop"],
  );
  assert.equal(events[2].delta.text, "results");
});

test("credentials go to Anthropic", () => {
  const headers = { authorization: "Bearer sk-ant-oat", host: "127.0.0.1:1", "anthropic-version": "2023-06-01" };

  assert.deepEqual(forwardHeaders(headers, new URL("https://api.anthropic.com"), Buffer.from("{}")), {
    authorization: "Bearer sk-ant-oat",
    host: "api.anthropic.com",
    "anthropic-version": "2023-06-01",
    "content-length": 2,
  });
});

test("credentials are not forwarded to the model server", () => {
  const headers = { authorization: "Bearer sk-ant-oat", "x-api-key": "sk-ant", host: "127.0.0.1:1", "anthropic-version": "2023-06-01" };

  assert.deepEqual(forwardHeaders(headers, new URL("http://pc:6868"), Buffer.from("{}")), {
    host: "pc:6868",
    "anthropic-version": "2023-06-01",
    "content-length": 2,
  });
});

const zomato = { name: "mcp__zomato__search", description: "Find restaurants", input_schema: { type: "object" }, defer_loading: true };
const toolSearch = { name: "ToolSearch", input_schema: { type: "object" } };
const searchTurn = [
  { role: "user", content: "find momos" },
  { role: "assistant", content: [{ type: "tool_use", id: "t1", name: "ToolSearch", input: { query: "zomato" } }] },
  { role: "user", content: [{ type: "tool_result", tool_use_id: "t1", content: [{ type: "tool_reference", tool_name: zomato.name }] }] },
];

test("a loaded tool is described where ToolSearch returned it, and the tool list stays the same", () => {
  const before = JSON.parse(rewriteRequest(JSON.stringify({ tools: [toolSearch], messages: searchTurn.slice(0, 1) })));
  const after = JSON.parse(rewriteRequest(JSON.stringify({ tools: [toolSearch, zomato], messages: searchTurn })));

  assert.deepEqual(after.tools, before.tools);
  assert.deepEqual(after.tools.map((tool) => tool.name), ["ToolSearch", "call_loaded_tool"]);
  const [text] = after.messages[2].content[0].content;
  assert.equal(text.type, "text");
  assert.match(text.text, /Loaded mcp__zomato__search[\s\S]*Find restaurants/);
});

test("a search that finds a tool already in the list says to call it directly", () => {
  const agent = { name: "Agent", input_schema: { type: "object" } };
  const turn = [
    { role: "user", content: "review this plan" },
    { role: "assistant", content: [{ type: "tool_use", id: "t1", name: "ToolSearch", input: { query: "select:Agent" } }] },
    { role: "user", content: [{ type: "tool_result", tool_use_id: "t1", content: [{ type: "tool_reference", tool_name: "Agent" }] }] },
  ];

  const after = JSON.parse(rewriteRequest(JSON.stringify({ tools: [toolSearch, agent], messages: turn })));
  const [text] = after.messages[2].content[0].content;
  assert.equal(text.text, "Agent is already loaded: call it directly.");
});

test("PostHog and Aftershoot names leave the deferred tool list, and only that list", () => {
  const list = (...names) =>
    ["The following deferred tools are now available via ToolSearch. Use ToolSearch to load them:", ...names, "", "# MCP Server Instructions"].join("\n");
  const all = list("WebSearch", "mcp__posthog__insights-list", "mcp__claude_ai_aftershoot-mcp__sentry_get_issue", "mcp__claude_ai_Gmail__search_threads");
  const kept = list("WebSearch", "mcp__claude_ai_Gmail__search_threads");
  const request = {
    messages: [
      { role: "user", content: "what does mcp__posthog__insights-list return?" },
      { role: "system", content: all },
      { role: "assistant", content: "ok" },
      { role: "user", content: [{ type: "text", text: all }] },
    ],
  };

  assert.deepEqual(JSON.parse(rewriteRequest(JSON.stringify(request))).messages, [
    { role: "user", content: [{ type: "text", text: "what does mcp__posthog__insights-list return?" }, reminder(kept)] },
    { role: "assistant", content: "ok" },
    { role: "user", content: [{ type: "text", text: kept }] },
  ]);
});

test("calls to a loaded tool go back to the model as call_loaded_tool", () => {
  const call = { type: "tool_use", id: "t2", name: zomato.name, input: { q: "momos" } };
  const messages = [...searchTurn, { role: "assistant", content: [call] }];

  const rewritten = JSON.parse(rewriteRequest(JSON.stringify({ tools: [toolSearch, zomato], messages })));

  assert.deepEqual(rewritten.messages[3].content[0], {
    ...call,
    name: "call_loaded_tool",
    input: { name: zomato.name, input: { q: "momos" } },
  });
});

test("the model's call_loaded_tool call reaches Claude Code as the real tool", () => {
  const reply = { content: [{ type: "tool_use", id: "t2", name: "call_loaded_tool", input: { name: zomato.name, input: { q: "momos" } } }] };

  assert.deepEqual(JSON.parse(unwrapReply(JSON.stringify(reply))).content[0], {
    type: "tool_use",
    id: "t2",
    name: zomato.name,
    input: { q: "momos" },
  });
});

test("a call_loaded_tool call wrapped twice still reaches Claude Code as the real tool", () => {
  const twice = { name: "call_loaded_tool", input: { name: zomato.name, input: { q: "momos" } } };
  const reply = { content: [{ type: "tool_use", id: "t3", name: "call_loaded_tool", input: twice }] };

  assert.deepEqual(JSON.parse(unwrapReply(JSON.stringify(reply))).content[0], {
    type: "tool_use",
    id: "t3",
    name: zomato.name,
    input: { q: "momos" },
  });
});

test("a streamed call_loaded_tool call is sent as the real tool, other events unchanged", async () => {
  const event = (data) => `event: ${data.type}\ndata: ${JSON.stringify(data)}\n\n`;
  const text = event({ type: "content_block_start", index: 0, content_block: { type: "text", text: "" } });
  const stream = [
    text,
    event({ type: "content_block_start", index: 1, content_block: { type: "tool_use", id: "t2", name: "call_loaded_tool", input: {} } }),
    event({ type: "content_block_delta", index: 1, delta: { type: "input_json_delta", partial_json: '{"name": "mcp__zomato__search", ' } }),
    event({ type: "content_block_delta", index: 1, delta: { type: "input_json_delta", partial_json: '"input": {"q": "momos"}}' } }),
    event({ type: "content_block_stop", index: 1 }),
  ].join("");
  const transform = unwrapEvents();
  const out = [];
  transform.on("data", (chunk) => out.push(chunk.toString()));
  // Split mid-event, as a socket does.
  transform.write(stream.slice(0, 150));
  transform.end(stream.slice(150));
  await new Promise((resolve) => transform.on("end", resolve));

  const events = out.join("").split("\n\n").filter(Boolean).map((raw) => JSON.parse(raw.split("data: ")[1]));
  assert.equal(out.join("").slice(0, text.length), text);
  assert.deepEqual(events.slice(1), [
    { type: "content_block_start", index: 1, content_block: { type: "tool_use", id: "t2", name: zomato.name, input: {} } },
    { type: "content_block_delta", index: 1, delta: { type: "input_json_delta", partial_json: '{"q":"momos"}' } },
    { type: "content_block_stop", index: 1 },
  ]);
});

// Strata's stream for a call to a tool the request did not declare: the call is text.
const textBlock = (index, ...texts) => [
  { type: "content_block_start", index, content_block: { type: "text", text: "" } },
  ...texts.map((text) => ({ type: "content_block_delta", index, delta: { type: "text_delta", text } })),
  { type: "content_block_stop", index },
];
const replyEnd = (extra = {}) => [
  { type: "message_delta", delta: { stop_reason: "end_turn", stop_sequence: null }, usage: { output_tokens: 43 }, ...extra },
  { type: "message_stop" },
];
const toolUse = (index, name, input) => [
  { type: "content_block_start", index, content_block: { type: "tool_use", id: "toolu_?", name, input: {} } },
  { type: "content_block_delta", index, delta: { type: "input_json_delta", partial_json: JSON.stringify(input) } },
  { type: "content_block_stop", index },
];

async function recover(events, schemas) {
  const stream = [": keep-alive\n\n", ...events.map((data) => `event: ${data.type}\ndata: ${JSON.stringify(data)}\n\n`)].join("");
  const transform = recoverCalls(schemas);
  const out = [];
  transform.on("data", (chunk) => out.push(chunk.toString()));
  transform.write(stream.slice(0, 100));
  transform.end(stream.slice(100));
  await new Promise((resolve) => transform.on("end", resolve));
  return out
    .join("")
    .split("\n\n")
    .filter((raw) => raw.startsWith("event:"))
    .map((raw) => JSON.parse(raw.split("data: ")[1]))
    .map((event) => {
      if (event.content_block?.type !== "tool_use") return event;
      assert.match(event.content_block.id, /^toolu_\w+$/);
      return { ...event, content_block: { ...event.content_block, id: "toolu_?" } };
    });
}

test("a call the server sent back as text reaches Claude Code as a tool_use after the text before it", async () => {
  // As Strata streamed it: the tag with the newlines before it, then the rest token by token.
  const call = ["\n\n<tool_call>", "\n<function=WebSearch>", "\n<parameter", "=query", ">", "\nllama.cpp", " latest"];
  call.push("\n</", "parameter", ">", "\n</function>", "\n</tool_call>");
  const rejected = { strata_rejected_tool_calls: [{ name: "WebSearch", reason: "undeclared" }] };

  const events = await recover([...textBlock(0, "I'll look", " it up.", ...call), ...replyEnd(rejected)]);

  assert.deepEqual(events, [
    ...textBlock(0, "I'll look", " it up."),
    ...toolUse(1, "WebSearch", { query: "llama.cpp latest" }),
    { ...replyEnd(rejected)[0], delta: { stop_reason: "tool_use", stop_sequence: null } },
    { type: "message_stop" },
  ]);
});

test("a reply that is only such a call has no text block, and values follow the loaded tool's schema", async () => {
  const thinking = [
    { type: "content_block_start", index: 0, content_block: { type: "thinking", thinking: "" } },
    { type: "content_block_delta", index: 0, delta: { type: "thinking_delta", thinking: "Search." } },
    { type: "content_block_stop", index: 0 },
  ];
  const call =
    `<tool_call>\n<function=${zomato.name}>\n` +
    "<parameter=q>\n2026\n</parameter>\n<parameter=limit>\n5\n</parameter>\n</function>\n</tool_call>";
  const schemas = { [zomato.name]: { type: "object", properties: { q: { type: "string" }, limit: { type: "integer" } } } };

  const events = await recover([...thinking, ...textBlock(1, "\n\n", call), ...replyEnd()], schemas);

  assert.deepEqual(events, [
    ...thinking,
    ...toolUse(1, zomato.name, { q: "2026", limit: 5 }),
    { ...replyEnd()[0], delta: { stop_reason: "tool_use", stop_sequence: null } },
    { type: "message_stop" },
  ]);
});

test("text that holds more than calls goes out as the server sent it", async () => {
  const quoted = "```\n<tool_call>\n<function=WebSearch>\n</function>\n</tool_call>\n```";

  const events = await recover([...textBlock(0, "Like this:\n", quoted), ...replyEnd()]);

  assert.equal(events.map((event) => event.delta?.text ?? "").join(""), `Like this:\n${quoted}`);
  assert.deepEqual(events.slice(-3), [{ type: "content_block_stop", index: 0 }, ...replyEnd()]);
});

test("a call at the end of a non-streamed reply's text becomes a tool_use", () => {
  const text = "Searching.\n\n<tool_call>\n<function=WebSearch>\n<parameter=query>\nmomos\n</parameter>\n</function>\n</tool_call>";
  const reply = { content: [{ type: "text", text }], stop_reason: "end_turn" };

  const { content, stop_reason } = JSON.parse(unwrapReply(JSON.stringify(reply)));

  assert.equal(stop_reason, "tool_use");
  assert.match(content[1].id, /^toolu_\w+$/);
  assert.deepEqual(content, [
    { type: "text", text: "Searching.\n\n" },
    { type: "tool_use", id: content[1].id, name: "WebSearch", input: { query: "momos" } },
  ]);
});
