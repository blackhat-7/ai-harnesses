{
  pkgs,
  lib,
  config,
  ...
}:
let
  codexVersion = "0.180.0";
  codexAssets = {
    aarch64-darwin = {
      name = "codex-package-aarch64-apple-darwin.tar.gz";
      hash = "sha256:5f97f7d00c22de7823bfd2da5561a0f76c444749b7b0917fd6ffaa33831934b1";
    };
    x86_64-darwin = {
      name = "codex-package-x86_64-apple-darwin.tar.gz";
      hash = "sha256:e3f772f590c2faf3bfee44c96b3c24f6491cc5b142356a32a567110afede27de";
    };
    aarch64-linux = {
      name = "codex-package-aarch64-unknown-linux-musl.tar.gz";
      hash = "sha256:bb96fb69894e0047233cb116a231cb14048c48245dd3a78cc4133925e5c580d8";
    };
    x86_64-linux = {
      name = "codex-package-x86_64-unknown-linux-musl.tar.gz";
      hash = "sha256:2cb8bcc392ab7d5a18e767bbd7350fbd88d499ada25d6ba7baaf33dc10b70cb2";
    };
  };
  codexAsset = codexAssets.${pkgs.stdenv.hostPlatform.system};
  # Keep the helper binaries and sandbox resources next to the CLI.
  codex = pkgs.runCommand "codex-${codexVersion}" { } ''
    mkdir -p "$out"
    tar -xzf ${pkgs.fetchurl {
      url = "https://github.com/openai/codex/releases/download/rust-v${codexVersion}/${codexAsset.name}";
      inherit (codexAsset) hash;
    }} -C "$out"
  '';

  helpers = import ./helpers.nix { inherit pkgs; };
  mcpData = import ./mcp-servers.nix { inherit pkgs lib config; };
  mode = config.aiHarnesses.mode or "restricted";

  # Codex has its own Gmail and Slack plugins (ChatGPT connectors); these two would
  # call Claude Code.
  codexMcpServers = builtins.removeAttrs mcpData.codexOmpServers [
    "slack"
    "gmail"
  ];

  extraSettings = {
    browser-personal.startup_timeout_sec = 20;
    browser-work.startup_timeout_sec = 20;
    aftershoot-mcp.cwd = config.home.homeDirectory;
    aftershoot-mcp.startup_timeout_sec = 60;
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
    model_context_window = 872000;
    web_search = "live";
    apps.connector_76869538009648d5b282a4bb21c3d157.enabled = false;
    # Repos that only have a CLAUDE.md still give Codex their instructions.
    project_doc_fallback_filenames = [ "CLAUDE.md" ];
    mcp_servers = builtins.mapAttrs codexMcpServer codexMcpServers;
  };
in
{
  home.packages = [ codex ];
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
