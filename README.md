# ai-harnesses

Shared Home Manager config for Claude Code, Codex, Gemini CLI, opencode, Pi, Oh My Pi, and MCP catalogs.

Keep this repo focused on portable harness config, not machine-specific system
configuration.

## Usage

As a flake input:

```nix
inputs.ai-harnesses.url = "github:blackhat-7/ai-harnesses/main";
# Optional if the parent flake already pins readonly-bash:
inputs.ai-harnesses.inputs.readonly-bash.follows = "readonly-bash";
```

Then import the Home Manager module:

```nix
inputs.ai-harnesses.homeManagerModules.default
```

Optional mode and MCP selection:

```nix
aiHarnesses.mode = "restricted"; # default: ask for writes/unknown bash
# aiHarnesses.mode = "auto";     # Pi and Oh My Pi use pi-automode
# aiHarnesses.mode = "yolo";     # container/sandbox use: allow broadly

aiHarnesses.mcp.enable = true;         # false writes empty MCP configs
aiHarnesses.mcp.enabledServers = null; # all known servers, or e.g. [ "bestiary" "browser-work" ]
# aiHarnesses.mcp.browserHost = "macbook"; # omit when Chrome runs locally

# Optional: omit packages, uninstall stale copies, and skip their patches/setup.
aiHarnesses.pi.disabledPackages = [ "npm:pi-claude-style-tools" ];
```

MCP selection is static Nix config, not env/project config, so a vivarium agent cannot self-enable disabled MCPs through this module.

For local development, keep the committed input on GitHub and override it from
the command line when needed:

```bash
nix build .#homeConfigurations.<name>.activationPackage \
  --override-input ai-harnesses path:/path/to/ai-harnesses
```

## Chrome

Install [Browser Profile MCP](https://github.com/guilhermegm/browser-profile-mcp) in
`~/.local/share/browser-profile-mcp` on the Chrome host. Run `npm ci --omit=dev --ignore-scripts`
there. Pair each extension once using `node bridge.js profile work` or
`node bridge.js profile personal` in the matching profile. Keep the codes private.
Leave a regular window open for each profile. Test each server with `tabs(action="list")`.
When migrating, remove the old Codex entry with `codex mcp remove chrome-devtools`.

## Source of truth

- MCP servers live in `mcp-servers.nix`.
- Claude Code config lives in `claude.nix`.
- Codex config lives in `codex.nix`.
- opencode config lives in `opencode.nix`.
- Pi config lives in `pi.nix`. Local model discovery URLs are
  `aiHarnesses.pi.localModelBaseUrl` and `aiHarnesses.pi.localSideBaseUrl`; set them
  to addresses Strata accepts on each host.
- Oh My Pi config lives in `omp.nix`.
- Global engineering guidance lives in `files/AGENTS.md` and is linked to each harness's standard user-level instruction path.
- Provider login/auth is not synced here. Each harness keeps its own auth flow and credentials.
- Aftershoot and Atlassian MCP auth use OAuth. Pi requests only Jira/Confluence read/search scopes for Atlassian and hides known write/non-Jira/Confluence tools via `excludeTools`; org-level Atlassian permissions are still the hard read-only boundary.
- Claude Code does not get the `atlassian` MCP server; Atlassian there comes from the claude.ai "Atlassian MCP" connector. Pi and opencode still use it.
- The `slack` and `gmail` MCP servers (`scripts/connector-mcp.mjs`) give pi and opencode read-only Slack and Gmail through Claude Code's claude.ai connectors: each call runs `claude -p` on Haiku with only the connector's read tools allowed (~6s for a lookup, about a minute to count hundreds of messages; uses your Claude plan). With `export: true` they save the raw pages to a file for exact counts with code. Slack message permalinks come back as `slack://` links that open the desktop app at the message. Claude Code itself uses the connectors directly.
- `readonly-bash` is consumed as a flake input and exposed to Pi/opencode wrappers.
- Pi uses `pi-lean-ctx` in additive, lean-profile mode for compressed reads and persistent caching while keeping native bash on the readonly-bash permission path.
- `code-review-graph` and `bestiary` are installed once as uv tools (upgraded by `just update` in dotfiles) and started lazily from the shared MCP catalog.
- `pi --lean` (`patches/lean-mode.ts`) cuts the fixed prompt from ~20k to ~9k tokens for small-context local models (`pi --local --lean`): it hides the tools and skills that `piLeanConfig` in `pi.nix` leaves out. Hidden skills still run via `/skill:name`.

## Oh My Pi

Run `omp login openai-codex` once per host. Use `/model` to switch between
Codex, OpenCode Go and llama.cpp Tuner (`lct`). Go reads `~/.config/creds/opencode.txt`.
`omp models refresh lct` updates the local list after a model change.
Subagents (`scout`, `sonic`, `reviewer`) inherit the selected model via
`@default`; activation re-exports the bundled agents with that override.

Global instructions live in `RULES.md` so workers inherit them. OMP reads
project `AGENTS.md` or `CLAUDE.md`, preferring `AGENTS.md` at the same level.
Skills come from Claude's local and synced folders. Hosted services used by
individual skills still need their own connections.

In auto mode the current model reviews tool calls through Pi's reviewer.
Check `/automode status`. The native CLI keeps approval prompts if the extension
fails to load. Paseo's Full Access mode explicitly selects unattended operation.
Use Always Ask for manual approval. The reviewer does not provide an OS sandbox.

Local MCP servers run directly. `scripts/codex-mcp.py` shares the signed-in Codex
CLI's Slack, Gmail, Atlassian, PostHog and INDmoney tools without a model turn.
Slack, Gmail and Atlassian use explicit read lists. Reconnect Slack or Gmail in
ChatGPT and run `codex mcp login <server>` for expired server credentials.

## Codex

`codex.nix` sets these keys in `~/.codex/config.toml` and keeps the rest, which Codex
and the ChatGPT app write themselves (project trust, plugins, the app's own MCP servers).
Tables are merged per entry, so a server removed here stays in the file until deleted by hand:

- `mcp_servers` from `mcp-servers.nix`, minus `slack` and `gmail` (they call Claude Code).
  Atlassian keeps Jira/Confluence writes, as Claude Code's Rovo connector does.
- Permissions by `aiHarnesses.mode`. `auto` is Codex's match for Claude Code's auto mode:
  workspace-write sandbox with network, `approvals_reviewer = "auto_review"`, and
  `~/Documents/Notes` writable.
- `web_search = "live"`.
- `project_doc_fallback_filenames = ["CLAUDE.md"]`, so repos with only a CLAUDE.md still give Codex their instructions.

Activation also links every skill in `~/.claude/skills` into `~/.codex/skills`, so a new
skill shows in Codex after the next switch.

One-time setup on each machine:

```bash
npm i -g @openai/codex          # like pi and opencode, in ~/.npm-global (the Mac has Homebrew's)
codex login --device-auth
codex mcp login atlassian       # also posthog, indmoney
codex plugin add google-calendar@openai-curated-remote
codex plugin add google-drive@openai-curated-remote
```

Gmail and Slack come installed with the ChatGPT account.

## Local models in Claude Code

`claude-local` starts Claude Code against a local Anthropic-compatible server
(llama.cpp `--jinja`, Ollama >= 0.14, or any gateway serving `/v1/messages`).
Plain `claude` is untouched and keeps its Anthropic login.

```bash
claude-local                     # local main agent; `opus` subagents run on Claude Opus
claude-local --model opus        # Opus main agent; sonnet and haiku work runs locally
claude-local --no-opus           # all agents local; Claude Haiku only for helper calls, WebSearch, safety checks
claude-local --offline           # everything local, no Claude usage
LOCAL_MODEL=qwen claude-local    # first served model whose name contains "qwen"
claude-local -p 'hello'          # all other arguments go to claude
```

| Mode | Main agent | `haiku`/`sonnet` subagents | `opus` subagents | Haiku role, WebSearch, safety checks |
|---|---|---|---|---|
| default | local | local | Claude Opus | local; WebSearch and local agents' checks on Claude |
| `--model opus` | Claude Opus | local | Claude Opus | local; Opus's checks as in plain `claude` |
| `--no-opus` | local | local | local | Claude Haiku |
| `--offline` | local | local | local | local; WebSearch from Exa |

- The launcher decides what `haiku`, `sonnet` and `opus` mean, so one CLAUDE.md
  rule ("haiku for lookups, sonnet for edits, opus for hard calls") holds in
  every mode. `/model opus` and `/model <local>` move the main agent in-session.
- In the default mode `files/claude-local-main-notes.md` is added to the main
  agent's system prompt (only the main agent's): a local main agent sends hard
  calls to `opus` with a self-contained brief; an Opus main agent gives the work
  to local subagents. Built-in Explore and Plan given no model run on the main
  model, so the note tells Opus to give them `haiku` or `sonnet`.
- Paseo asks for the model `local`, which the launcher turns into the served model.
- Offline, Claude Code sends WebSearch to the main model as Anthropic's
  server-side `web_search` tool, which a local server cannot run, so the shim
  answers it from Exa's hosted search (no key, rate limited, as Pi's web
  search): 8 results with highlights, each cut to 1,200 characters. WebFetch
  needs no Claude usage either: its domain check sends only the domain name.
- Otherwise the shim sends requests for Claude models to Anthropic over the
  claude.ai login, and WebSearch and auto mode's safety checks from local agents
  to Claude Haiku (they need the internet and use Claude usage). The checks
  judge every tool call and took a fifth to a third of the local model's busy
  time. Searches go without the session's thinking, at low effort: at max
  effort one search took 149 s instead of 11.

- Models are discovered from `GET /v1/models` at startup, never pinned. Each one
  is named after its file (`Qwen3.8-27B-Uncensored-Q4_K_M`), because llama.cpp
  serves gguf paths as model ids and Claude Code shows the id verbatim in
  `/model` and the status line. `/model <name>` switches in-session; the shim
  turns the name back into the id the server serves.
- The server URL defaults to `aiHarnesses.claude.localModelBaseUrl`
  (`http://pc:6868`); `LOCAL_MODEL_BASE_URL` overrides it per run.
- The served context window (`meta.n_ctx`) becomes `CLAUDE_CODE_MAX_CONTEXT_TOKENS`,
  otherwise Claude Code assumes 200k for models it does not know.
- MCP tools load on demand through tool search, so a session starts with only the
  ~15 built-in tools. A local server lists declared tools at the top of the prompt
  and accepts calls only to them, so declaring each loaded tool would make it read
  the whole conversation again. Instead the shim puts the tool's definition where
  ToolSearch returned it and the model calls it through `call_loaded_tool`, which
  the shim turns back into the real call for Claude Code. When the model calls a
  tool by its own name anyway (loaded or not), the server cannot read the call
  and Strata sends it back as text, which Claude Code would show before ending
  the turn. The shim turns that text into the call, so Claude Code runs it or
  tells the model to load the tool first.
- Sessions keep the claude.ai login, since an API key or token turns the
  connectors off. The shim passes the login's credentials only to Anthropic,
  never to the model server.
- Claude Code hides server errors behind silent retries, so the shim writes the
  request and error of any rejected call to `$TMPDIR/claude-local-error.json`.
- `files/claude-local-notes.md` tells the model the server's limits: it
  answers one request at a time and caches few long chats, so the model should
  run few subagents, prefer fresh ones over forks, ask for short reports and read
  only what it needs. The shim adds the file as the last text block of `system`
  on every agent turn (the main agent's and each subagent's: requests that carry
  tools, not safety checks, WebSearch or helper calls). It does this for every
  way of starting the session, including Paseo through the Agent SDK. The wrapper
  passes the file as `CLAUDE_LOCAL_NOTES`. The block is the same on every turn,
  so the server still reuses its cached prompt. Plain `claude` is untouched.
- `scripts/claude-local-shim.mjs` is a local proxy that rewrites three things on the
  way out: it maps display names back to server ids (from `CLAUDE_LOCAL_MODELS`),
  it adds the notes above, and it turns the `role: "system"` messages Claude Code sends inside the
  conversation (the environment block, then updates such as a changed working
  directory or a message queued while it works) into `<system-reminder>` text in
  the user turn where each stands. Strict chat templates (Qwen and friends) reject
  a non-leading system message with HTTP 500, which Claude Code retries silently
  until the session looks hung. Moving them into the top-level `system` instead
  changes the start of the prompt with every update, and the server re-reads the
  whole conversation (76K tokens, 28 s, measured). With a helper model it sends requests for
  Claude models, WebSearch and safety checks (recognised by their system prompt)
  to `api.anthropic.com` instead; without one it answers WebSearch from Exa.

## Go models in Claude Code

`claude-go` starts Claude Code with the OpenCode Go models added to `/model`, next to
the Claude models. Plain `claude` is untouched. The key comes from
`~/.config/creds/opencode.txt` (`OPENCODE_GO_KEY_FILE` overrides it).

```bash
claude-go                      # /model lists "Go: <name>" rows
claude-go --model go-kimi-k3   # a Go model as the main agent
```

- Rows are named `go-<id>` so Go's `claude-haiku-5-5` cannot clash with the real one.
  `scripts/claude-go-proxy.mjs` strips the prefix and sends those requests to Go's
  Anthropic API (`https://opencode.ai/inference/go/v1/messages`) with the Go key. Every other
  request goes to Anthropic with the claude.ai login, which is never sent to Go.
- Claude Code lists a gateway's `/v1/models` only for API-key sessions, which would drop the
  login and its connectors. So the proxy writes a `modelPicker` setting (`--settings`) from
  `~/.cache/claude-go-models.json`. The cache is refreshed in the background on every start and
  used by the next one; only the first start waits (up to 2 s) for Go.
- Go routes by session, and Claude Code sends its own session header, so none is added.
- Claude Code does not know Go's context windows and assumes its own, so a Go model with a
  smaller window than that can overflow before auto-compact runs.
- Embedding and decision models are left out.

## Atlassian MCP auth and read-only setup

1. In **Atlassian Administration > Rovo > Rovo MCP server**, allow only trusted client domains, keep **OAuth 2.1** enabled, and turn **API token** auth off unless you explicitly need headless service auth.
2. In the **Permissions** tab, allow **Read** and **Search** only for Jira/Confluence; block **Write**. Use **Edit details** if you need per-app control, and do not auto-allow future write permissions.
3. Apply this Home Manager module so the `atlassian` MCP server is written.
4. In Pi, run `/mcp-auth atlassian` or `mcp({ action: "auth-start", server: "atlassian" })`, open the URL, sign in, then complete with `mcp({ action: "auth-complete", server: "atlassian", args: '{"redirectUrl":"PASTE_REDIRECT_URL"}' })`.

## PostHog MCP auth and read-only setup

- PostHog uses browser OAuth; no API key, client ID, or client secret needs to be stored here. Sign in with an account that has access to the desired PostHog project. PostHog routes US/EU accounts automatically.
- Apply this Home Manager module, then run `/mcp-auth posthog` in Pi (or use your harness's MCP OAuth login). If `aiHarnesses.mcp.enabledServers` is an explicit list, add `"posthog"` to it first. Credentials remain local to each harness.
- The shared URL uses `readonly=true&mode=tools`: PostHog excludes create/update/delete tools server-side and exposes individual read tools instead of the generic `exec` interface. This is a session restriction, not a reduction of your account's underlying permissions.
- Optionally append `&project_id=YOUR_PROJECT_ID` to pin the connection to one project and remove the project/organization switching tools.
- See [PostHog's auth and read-only documentation](https://posthog.com/docs/model-context-protocol/faq).

## readonly-bash auto-approval

- Home Manager builds the generic Go core with Nix and writes the runtime config to `~/.pi/agent/readonly-bash.json`.
- Pi loads this repo's `readonly-bash-classifier.js` through `settings.json`; activation removes any stale auto-discovered copy under `~/.pi/agent/extensions`.
- opencode loads a generated local plugin at `~/.config/opencode/plugins/readonly-bash.js`, copied from `readonly-bash-opencode-plugin.mjs`.
- Pi allows exactly the Nix-store `readonly-bash-runner` command. Unknown Pi bash stays on ask.
- Pi uses `pi-claude-style-tools` for grouped compact native tool rendering. The extension is configured with transparent tool chrome (`toolBackground = "transparent"`) and grouped rows (`groupToolCalls = true`) to avoid copy-unfriendly outer borders while keeping compact grouping. Activation also patches assistant markdown to render flush-left and disables language-tagged code-fence boxes so copied text/code does not include decorative bullets, indents, or border pipes.
- opencode keeps bash commands unchanged in the transcript; its plugin auto-replies once to `permission.asked` only when `readonly-bash classify` marks every requested bash pattern read-only. Unknown opencode bash stays on ask.

## Generated files

Home Manager writes:

- `~/.claude/CLAUDE.md`, `~/.codex/AGENTS.md`, `~/.config/opencode/AGENTS.md`, `~/.pi/agent/AGENTS.md`, and `~/.gemini/GEMINI.md` from `files/AGENTS.md`
- `~/.claude/settings.json`
- `~/.claude.json`
- `~/.codex/config.toml` (only the keys above)
- `~/.omp/agent/{RULES.md,config.yml,models.yml,mcp.json}` and the OMP reviewer copy
- `~/.config/opencode/opencode.json`
- `~/.config/opencode/package.json`
- `~/.config/opencode/plugins/readonly-bash.js`
- `~/.config/opencode/agent/reviewer.md`
- `~/.pi/agent/settings.json`
- `~/.pi/settings.json`
- `~/.pi/agent/readonly-bash.json`
- `~/.pi/agent/extensions/pi-permission-system/config.json`
- `~/.pi/agent/extensions/pi-lean-ctx/config.json`
- `~/.pi/agent/subagents.json`
- `~/.pi/agent/lean.json`
- `~/.pi/agent/keybindings.json`
- `~/.pi/web-search.json`
- `~/.config/mcp/mcp.json`
- `~/.config/mcp/mcp.catalog.json`

Manual edits to those generated files are not the source of truth.

## Pi subagents

- Pi uses `@gotgenes/pi-subagents` plus `@gotgenes/pi-permission-system` for Claude Code/opencode-style live subagent visibility, steering, graceful turn limits, and native forwarded permission prompts.
- Home Manager does not patch either package after install; the previous legacy `pi-subagents`/`pi-permission-system` forwarding patches are intentionally dropped in favor of the native gotgenes integration.

## Adding another harness

Add a renderer module that consumes the shared `mcpServers` attrset from
`mcp-servers.nix` and the shared `.claude/skills` path. Keep provider/model auth
separate unless the harness explicitly supports portable config.
