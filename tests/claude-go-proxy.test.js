const assert = require("node:assert/strict");
const test = require("node:test");

const { goHeaders, isChatModel, pickerOptions } = require("../scripts/claude-go-proxy.mjs");

test("Go models are offered in /model with a prefix that cannot clash with Claude's", () => {
  const options = pickerOptions([
    { id: "kimi-k3", name: "Kimi K3", type: "chat" },
    { id: "claude-haiku-5-5", type: "chat" },
  ]);

  assert.deepEqual(
    options.map((option) => [option.model, option.label]),
    [
      ["go-kimi-k3", "Go: Kimi K3"],
      ["go-claude-haiku-5-5", "Go: claude-haiku-5-5"],
    ],
  );
  assert.ok(options.every((option) => option.behavesAs));
});

test("embedding and decision models are not offered", () => {
  const models = [
    { id: "kimi-k3", type: "chat" },
    { id: "text-embedding-3-small", type: "embedding" },
    { id: "gpt-6-luna-decision", type: "chat" },
  ];
  assert.deepEqual(models.filter(isChatModel).map((model) => model.id), ["kimi-k3"]);
});

test("the Go key replaces the login credentials", () => {
  const headers = goHeaders({ authorization: "Bearer login", "x-api-key": "old", "anthropic-version": "2023-06-01" }, "go-key");
  assert.deepEqual(headers, { "anthropic-version": "2023-06-01", "x-api-key": "go-key" });
});
