{
  pkgs,
  lib,
  config,
  ...
}:
let
  helpers = import ./helpers.nix { inherit pkgs; };
  mcpData = import ./mcp-servers.nix { inherit pkgs lib config; };
  mode = config.aiHarnesses.mode or "restricted";
  isYolo = mode == "yolo";
  isRestricted = mode == "restricted";

  # `claude` itself keeps its own Anthropic login; this wrapper only sets a
  # local endpoint for the sessions it starts. Models are discovered at runtime.
  claudeLocal = pkgs.writeShellApplication {
    name = "claude-local";
    runtimeInputs = [
      pkgs.curl
      pkgs.jq
      pkgs.gnugrep
      pkgs.nodejs
    ];
    text = builtins.replaceStrings [ "@defaultBaseUrl@" "@shim@" "@notes@" "@mainNotes@" ] [
      config.aiHarnesses.claude.localModelBaseUrl
      "${./scripts/claude-local-shim.mjs}"
      "${./files/claude-local-notes.md}"
      "${./files/claude-local-main-notes.md}"
    ] (builtins.readFile ./scripts/claude-local.sh);
  };

  # Claude Code with OpenCode Go models listed in /model next to the Claude models.
  claudeGo = pkgs.writeShellApplication {
    name = "claude-go";
    runtimeInputs = [ pkgs.nodejs ];
    text = builtins.replaceStrings [ "@proxy@" ] [ "${./scripts/claude-go-proxy.mjs}" ] (
      builtins.readFile ./scripts/claude-go.sh
    );
  };

  # Claude Code reaches Aftershoot, Atlassian, Slack and Gmail through claude.ai connectors, so the
  # local MCP servers would only duplicate them (slack and gmail would call Claude Code itself).
  claudeMcpServers = builtins.removeAttrs mcpData.mcpServers [
    "aftershoot-mcp"
    "atlassian"
    "slack"
    "gmail"
  ];

  hasMcp = name: builtins.hasAttr name claudeMcpServers;
  claudeMcpAllows =
    lib.optionals (hasMcp "bestiary") [ "mcp__bestiary" ]
    ++ lib.optionals (hasMcp "chrome-devtools") [ "mcp__chrome-devtools" ]
    ++ lib.optionals (hasMcp "peekaboo") [ "mcp__peekaboo" ];

  claudeSettings = {
    "$schema" = "https://json.schemastore.org/claude-code-settings.json";
    statusLine = {
      type = "command";
      command = ''bash "$HOME/.claude/statusline-command.sh"'';
    };
    attribution = {
      commit = "";
      pr = "";
    };
    # One browser path: Chrome DevTools MCP on the running Chrome.
    deniedMcpServers = [
      { serverName = "claude-in-chrome"; }
    ];
    permissions =
      if isYolo then
        {
          defaultMode = "bypassPermissions";
        }
      else
        {
          # Only user-level settings can start a session in auto mode, and
          # activation rewrites this file, so it has to live here.
          defaultMode = "auto";
          allow = [
            "Read"
            "Glob"
            "Grep"
            "LSP"
            "Task"
            "WebFetch"
            "WebSearch"
          ] ++ claudeMcpAllows;
          ask = [ "mcp__chrome-devtools__new_page" ] ++ lib.optionals isRestricted [
            "Edit"
            "Write"
          ];
          deny = [ "mcp__peekaboo__browser" ];
        };
    enabledPlugins = {
      "pyright-lsp@claude-plugins-official" = true;
      "gopls-lsp@claude-plugins-official" = true;
    };
  };
in
{
  home.packages = [
    claudeLocal
    claudeGo
  ];

  home.activation.writeClaudeConfig = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    mkdir -p "$HOME/.claude"
    ${helpers.copyFile "$HOME/.claude/statusline-command.sh" ./scripts/claude-statusline.sh}
    chmod +x "$HOME/.claude/statusline-command.sh"
    rm -f "$HOME/.claude/notify.sh"
    # claude-local's shim leaves these tools' names out of the prompt; /data-tools brings them back.
    mkdir -p "$HOME/.claude/commands"
    ${helpers.copyFile "$HOME/.claude/commands/data-tools.md" ./files/data-tools.md}
    ${helpers.writeJson "$HOME/.claude/settings.json" claudeSettings}
    ${helpers.mergeJson "$HOME/.claude.json" {
      mcpServers = claudeMcpServers;
      # Chrome is driven through Chrome DevTools MCP, not the extension.
      claudeInChromeDefaultEnabled = false;
    }}
  '';
}
