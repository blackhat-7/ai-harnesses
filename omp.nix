{
  pkgs,
  lib,
  config,
  ...
}:
let
  helpers = import ./helpers.nix { inherit pkgs; };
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
  home.packages = [ pkgs.omp ];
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
    skills:
      customDirectories: $(${pkgs.jq}/bin/jq -cn --args '$ARGS.positional' "''${skills[@]}")
    tools:
      approvalMode: ${if mode == "yolo" then "yolo" else "always-ask"}
    ${lib.optionalString auto ''extensions: ["$dir/pi-automode/index.ts"]''}
    EOF
  '';
}
