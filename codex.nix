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

  # Codex has its own Gmail and Slack plugins (ChatGPT connectors); these two would
  # call Claude Code.
  codexMcpServers = builtins.removeAttrs mcpData.mcpServers [
    "slack"
    "gmail"
  ];

  extraSettings = {
    # npx checks the registry on every start, which can pass the 10 s default.
    chrome-devtools.startup_timeout_sec = 60;
    aftershoot-mcp.startup_timeout_sec = 60;
    # As in Claude Code: web pages go through Chrome DevTools only.
    peekaboo.disabled_tools = [ "browser" ];
    # Jira and Confluence only, with writes, as Claude Code's Rovo connector has.
    atlassian.disabled_tools = lib.subtractLists mcpData.atlassianWriteTools mcpData.atlassianExcludedTools;
  };

  codexMcpServer =
    name: v:
    assert lib.assertMsg (!(v ? headers)) "codex.nix: MCP headers are not mapped yet (${name})";
    (
      if v ? url then
        { inherit (v) url; }
      else
        {
          inherit (v) command;
          args = v.args or [ ];
        }
        // lib.optionalAttrs (v ? env) { inherit (v) env; }
    )
    // extraSettings.${name} or { };

  # auto matches Claude Code's auto mode: a reviewer model, not the user, decides
  # what leaves the sandbox. Notes are written every session (AGENTS.md).
  permissions =
    {
      yolo = {
        approval_policy = "never";
        sandbox_mode = "danger-full-access";
      };
      auto = {
        approval_policy = "on-request";
        approvals_reviewer = "auto_review";
        sandbox_mode = "workspace-write";
        sandbox_workspace_write = {
          network_access = true;
          writable_roots = [ "${config.home.homeDirectory}/Documents/Notes" ];
        };
      };
      restricted = {
        approval_policy = "on-request";
        approvals_reviewer = "user";
        sandbox_mode = "read-only";
      };
    }
    .${mode};

  codexConfig = permissions // {
    web_search = "live";
    # Repos that only have a CLAUDE.md still give Codex their instructions.
    project_doc_fallback_filenames = [ "CLAUDE.md" ];
    mcp_servers = builtins.mapAttrs codexMcpServer codexMcpServers;
  };
in
{
  home.activation.writeCodexConfig = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    mkdir -p "$HOME/.codex/skills"
    ${helpers.mergeToml "$HOME/.codex/config.toml" codexConfig}

    # Share Claude Code's own skills (folders with a SKILL.md, so not claude.ai's synced
    # ones): link each, keep real folders, drop links to removed skills.
    for link in "$HOME/.codex/skills"/*; do
      if [ -L "$link" ] && [ ! -e "$link/SKILL.md" ]; then rm "$link"; fi
    done
    for skill in "$HOME/.claude/skills"/*/; do
      link="$HOME/.codex/skills/$(basename "$skill")"
      if [ -f "$skill/SKILL.md" ] && [ ! -e "$link" ]; then ln -s "''${skill%/}" "$link"; fi
    done
  '';
}
