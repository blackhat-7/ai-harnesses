{
  pkgs,
  lib,
  config,
  ...
}:
let
  helpers = import ./helpers.nix { inherit pkgs; };
  # OMP 19.7 adds per-scout MCP scoping. Use the upstream release until nixpkgs has it.
  ompVersion = "19.7.0";
  ompAssets = {
    aarch64-darwin = {
      name = "omp-darwin-arm64";
      hash = "sha256:f392147ef836de1982375d83b3449bf394fcadef0f5b849c008e660e17aea6ab";
    };
    x86_64-darwin = {
      name = "omp-darwin-x64";
      hash = "sha256:991ef3092f50100ccf9d70f42f01a52cd5f5b6f33e0cb5caf0b3a5451dabbe2a";
    };
    aarch64-linux = {
      name = "omp-linux-musl-arm64";
      hash = "sha256:09b4c28d5bee778c28bcb792b8c856e5c14a7b3859a93d46aad9ac834589c9e8";
    };
    x86_64-linux = {
      name = "omp-linux-musl-x64";
      hash = "sha256:47f89ecee66a2a460242fa09735f023ff118c8a627f3b6b3141e49605bdb159a";
    };
  };
  ompAsset = ompAssets.${pkgs.stdenv.hostPlatform.system};
  omp = pkgs.runCommand "omp-${ompVersion}" { } ''
    install -Dm755 ${pkgs.fetchurl {
      url = "https://github.com/can1357/oh-my-pi/releases/download/v${ompVersion}/${ompAsset.name}";
      inherit (ompAsset) hash;
    }} "$out/bin/omp"
  '';
  inherit (import ./mcp-servers.nix { inherit pkgs lib config; }) mcpServers atlassianReadOnlyTools;
  mode = config.aiHarnesses.mode;
  auto =
    mode == "auto"
    && !(builtins.elem "npm:@czottmann/pi-automode" config.aiHarnesses.pi.disabledPackages);
  # Codex already owns the OAuth sessions. Keep local processes native to OMP.
  shared = lib.filterAttrs (
    name: _:
    builtins.elem name [
      "slack"
      "gmail"
      "atlassian"
      "posthog"
      "indmoney"
    ]
  ) mcpServers;
  local = builtins.removeAttrs mcpServers (builtins.attrNames shared);
  filters = builtins.mapAttrs (
    name: _: if name == "atlassian" then atlassianReadOnlyTools else null
  ) (builtins.removeAttrs shared [ "posthog" ]);
  servers =
    local
    # Listing Aftershoot tools can exceed 30s. This setting also controls
    # tool calls, so keep OMP's normal ten-minute tool deadline.
    // lib.optionalAttrs (local ? aftershoot-mcp) {
      aftershoot-mcp = local.aftershoot-mcp // {
        timeout = 600000;
      };
    }
    // lib.optionalAttrs (shared != { }) {
      codex = {
        command = "${pkgs.python3}/bin/python3";
        args = [
          "${./scripts/codex-mcp.py}"
          (builtins.toJSON filters)
        ]
        ++ builtins.attrNames local;
        cwd = config.home.homeDirectory;
      };
    };
  localUrl =
    if pkgs.stdenv.hostPlatform.isLinux then
      "http://127.0.0.1:6868"
    else
      config.aiHarnesses.claude.localModelBaseUrl;
in
{
  home.packages = [ omp ];
  home.activation.writeOmpConfig = lib.hm.dag.entryAfter [ "writeBoundary" "install-pi" ] ''
    dir="$HOME/.omp/agent"
    mkdir -p "$dir"
    ${helpers.writeJson "$dir/mcp.json" { mcpServers = servers; }}
    cat > "$dir/models.yml" <<'EOF'
    providers:
      opencode-go:
        apiKey: "!cat $HOME/.config/creds/opencode.txt"
      strata:
        baseUrl: ${localUrl}/v1
        api: openai-completions
        apiKey: local
        discovery:
          type: openai-models-list
          timeoutMs: 1000
    EOF
    ${lib.optionalString auto ''
      # OMP 19 dropped pi-tui. Adapt only the interactive classifier picker in
      # our copy of Pi's reviewer. Keep the actual decision logic shared.
      modules="$HOME/.pi/agent/npm/node_modules"
      reviewer="$dir/pi-automode"
      mkdir -p "$reviewer" "$dir/extensions/pi-automode"
      cp -R "$modules/@czottmann/pi-automode/extensions/." "$reviewer/"
      ln -sfn "$modules" "$reviewer/node_modules"
      # Leave the native prompt active if the reviewer fails to load.
      cat > "$reviewer/index.ts" <<'EOF'
      import { lookup } from "@oh-my-pi/pi-coding-agent/config/registry";
      import autoMode from "./auto-mode.ts";
      export default function (pi) {
        autoMode(pi);
        const mode = lookup("tools.approvalMode");
        if (mode.provenance(pi.pi.settings) === "global") mode.override(pi.pi.settings, "yolo");
      }
      EOF
      cat > "$reviewer/auto-mode/model-selector.ts" <<'EOF'
      import { formatModelSpec } from "./model.ts";
      export async function promptForClassifierModel(ctx) {
        if (ctx.hasUI) return ctx.ui.select("Classifier model", (await ctx.modelRegistry.getAvailable()).map(formatModelSpec));
      }
      EOF
      ${helpers.writeJson "$dir/extensions/pi-automode/config.json" {
        autoMode = {
          allowInsideWorkingDirectory = true;
          classifierModel = "opencode-go/deepseek-v4.1-flash";
          classifierReasoningLevel = "low";
          classifierTimeoutMs = 25000;
        };
      }}
    ''}
    skills=("$HOME/.claude/skills")
    for synced in "$HOME"/.claude/skills/synced/*/; do
      if [ -d "$synced" ]; then skills+=("$synced"); fi
    done
    cat > "$dir/config.yml" <<EOF
    modelRoles:
      default: openai-codex/gpt-6.3-astra
    browser:
      enabled: false
    mcp:
      evalNamespaces: true
      startupTimeoutMs: 5000
    task:
      agentMcp:
        scout: none
    skills:
      customDirectories: $(${pkgs.jq}/bin/jq -cn --args '$ARGS.positional' "''${skills[@]}")
    tools:
      approvalMode: ${if mode == "yolo" then "yolo" else "always-ask"}
    ${lib.optionalString auto ''extensions: ["$dir/pi-automode/index.ts"]''}
    EOF
  '';
}
