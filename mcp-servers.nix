{
  pkgs,
  lib,
  config,
  ...
}:
let
  mcpEnable = config.aiHarnesses.mcp.enable or true;
  selectedServers = config.aiHarnesses.mcp.enabledServers or null;

  atlassianReadOnlyTools = [
    "atlassianUserInfo"
    "getAccessibleAtlassianResources"
    "getJiraIssue"
    "getJiraIssueRemoteIssueLinks"
    "getJiraIssueTypeMetaWithFields"
    "getJiraProjectIssueTypesMetadata"
    "getIssueLinkTypes"
    "getTransitionsForJiraIssue"
    "getVisibleJiraProjects"
    "lookupJiraAccountId"
    "searchJiraIssuesUsingJql"
    "getConfluencePage"
    "getConfluencePageDescendants"
    "getConfluencePageFooterComments"
    "getConfluencePageInlineComments"
    "getConfluenceCommentChildren"
    "getConfluenceSpaces"
    "getPagesInConfluenceSpace"
    "searchConfluenceUsingCql"
  ];

  atlassianWriteTools = [
    "addCommentToJiraIssue"
    "addWorklogToJiraIssue"
    "createJiraIssue"
    "editJiraIssue"
    "transitionJiraIssue"
    "createConfluencePage"
    "updateConfluencePage"
    "createConfluenceFooterComment"
    "createConfluenceInlineComment"
    "addTeamworkGraphContext"
    "updateJsmOpsAlert"
    "createCompassComponent"
    "createCompassComponentRelationship"
    "createCompassCustomFieldDefinition"
  ];

  atlassianExcludedTools = atlassianWriteTools ++ [
    "getJsmOpsAlerts"
    "getJsmOpsScheduleInfo"
    "getJsmOpsTeamInfo"
    "bitbucketWorkspace"
    "bitbucketRepository"
    "bitbucketUser"
    "bitbucketDeployment"
    "bitbucketPullRequest"
    "bitbucketRepoContent"
    "bitbucketPipeline"
    "bitbucketEnvironment"
    "getTeamworkGraphContext"
    "getTeamworkGraphObject"
    "searchAtlassian"
    "fetchAtlassian"
    "getCompassComponent"
    "getCompassComponents"
    "getCompassComponentActivityEvents"
    "getCompassComponentLabels"
    "getCompassComponentTypes"
    "getCompassCustomFieldDefinitions"
    "getCompassComponentsOwnedByMyTeams"
  ];

  atlassianReadOnlyScopes = [
    "read:me"
    "read:account"
    "read:jira-work"
    "read:page:confluence"
    "read:hierarchical-content:confluence"
    "read:comment:confluence"
    "read:space:confluence"
    "search:confluence"
  ];

  # Installed once as uv tools (mcp.nix) and upgraded by `just update` in dotfiles.
  # uvx would build a fresh environment each time a dependency releases and keep
  # every old one in the cache (about 440 MB each for code-review-graph).
  uvToolSources = {
    bestiary = "--with yt-dlp git+https://github.com/blackhat-7/bestiary.git@main";
    code-review-graph = "code-review-graph";
  };
  uvToolBin = name: "${config.home.homeDirectory}/.local/bin/${name}";

  allMcpServers = {
    bestiary = {
      # Read the Reddit keys from the creds files: sessions not started from
      # fish (e.g. Paseo's systemd unit) do not have them in the environment.
      command = "sh";
      args = [
        "-c"
        ''
          REDDIT_CLIENT_ID=$(cat "$HOME/.config/creds/reddit_id.txt") \
          REDDIT_CLIENT_SECRET=$(cat "$HOME/.config/creds/reddit_secret.txt") \
          exec ${uvToolBin "bestiary"} serve
        ''
      ];
    };
    code-review-graph = {
      command = uvToolBin "code-review-graph";
      args = [ "serve" ];
      # Semantic search embeds with the local CPU embedding server (`lct up local`).
      # llama-server serves one model and ignores the name; the key is unused.
      env = {
        CRG_OPENAI_BASE_URL = "http://pc:6870/v1";
        CRG_OPENAI_MODEL = "qwen3-embedding-0.6b";
        CRG_OPENAI_API_KEY = "local";
        CRG_ACCEPT_CLOUD_EMBEDDINGS = "1";
      };
    };
    atlassian = {
      type = "http";
      url = "https://mcp.atlassian.com/v1/mcp";
    };
    indmoney = {
      type = "http";
      url = "https://mcp.indmoney.com/mcp";
    };
    posthog = {
      type = "http";
      url = "https://mcp.posthog.com/mcp?readonly=true&mode=tools";
    };
    chrome-devtools = {
      # Attach to the Chrome the user is already running: real profile, real
      # logins, and the open tab can be reused instead of opening a new one.
      command = "npx";
      args = [
        "-y"
        "chrome-devtools-mcp@latest"
        "--autoConnect=true"
        "--channel=stable"
        "--usageStatistics=false"
      ];
    };
    slack = {
      command = "node";
      args = [
        "${./scripts/connector-mcp.mjs}"
        "slack"
      ];
    };
    gmail = {
      command = "node";
      args = [
        "${./scripts/connector-mcp.mjs}"
        "gmail"
      ];
    };
  }
  // lib.optionalAttrs pkgs.stdenv.hostPlatform.isDarwin {
    # heimdall.aftershoot.dev blocks direct clients. Its work-tailnet name is open, and the
    # Mac's userspace work tailscaled reaches it only through its HTTP proxy, which
    # mcp-remote can use. The PC has no work tailnet. mcp-remote runs the Google sign-in.
    aftershoot-mcp = {
      command = "npx";
      args = [
        "-y"
        "mcp-remote@0.18.3"
        "https://heimdall.komodo-ghost.ts.net/mcp"
        "--enable-proxy"
      ];
      env.HTTPS_PROXY = "http://127.0.0.1:1055";
    };
    # Computer use: screenshots, clicks, typing. Installed by peekaboo.nix.
    peekaboo = {
      command = "peekaboo";
      # Without this, each session claims screen capture for itself and every
      # session after the first fails to start.
      args = [
        "mcp"
        "--bridge-socket"
        "${config.home.homeDirectory}/Library/Application Support/Peekaboo/bridge.sock"
        # The bridge host holds the TCC grants. Without foreground authority
        # the MCP server refuses focus and global input.
        "--allow-foreground"
        # Fallback for apps that reject synthetic typing, such as Zen.
        "--allow-temporary-clipboard"
      ];
    };
  };

  unknownServers =
    if selectedServers == null then
      [ ]
    else
      builtins.filter (name: !(builtins.hasAttr name allMcpServers)) selectedServers;
  mcpServers =
    assert lib.assertMsg (unknownServers == [ ])
      "Unknown aiHarnesses.mcp.enabledServers: ${builtins.concatStringsSep ", " unknownServers}";
    if !mcpEnable then
      { }
    else if selectedServers == null then
      allMcpServers
    else
      lib.filterAttrs (name: _: builtins.elem name selectedServers) allMcpServers;

  piMcpServer =
    name: v:
    let
      base = builtins.removeAttrs v [ "disabled" ];
    in
    base
    // {
      lifecycle = v.lifecycle or "lazy";
    }
    // lib.optionalAttrs (builtins.elem name [ "indmoney" "posthog" ]) {
      auth = "oauth";
    }
    // lib.optionalAttrs (builtins.elem name [ "slack" "gmail" ]) {
      # One tool, so expose it directly; a multi-day read runs past the 60s default.
      directTools = true;
      requestTimeoutMs = 300000;
    }
    // lib.optionalAttrs (name == "atlassian") {
      auth = "oauth";
      oauth = {
        scope = builtins.concatStringsSep " " atlassianReadOnlyScopes;
        clientName = "ai-harnesses read-only Atlassian MCP";
      };
      exposeResources = false;
      directTools = false;
      excludeTools = atlassianExcludedTools;
    };
in
{
  inherit
    atlassianExcludedTools
    atlassianReadOnlyScopes
    atlassianReadOnlyTools
    atlassianWriteTools
    mcpServers
    ;
  piMcpServers = builtins.mapAttrs piMcpServer mcpServers;
  uvTools = lib.filterAttrs (name: _: mcpServers ? ${name}) uvToolSources;
}
