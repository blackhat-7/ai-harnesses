{ lib, ... }:

{
  imports = [
    ./pi.nix
    ./omp.nix
    ./claude.nix
    ./codex.nix
    ./opencode.nix
    ./mcp.nix
    ./peekaboo.nix
    ./chats-backup.nix
  ];

  config.home.file =
    lib.genAttrs
      [
        ".claude/CLAUDE.md"
        ".codex/AGENTS.md"
        ".config/opencode/AGENTS.md"
        ".pi/agent/AGENTS.md"
        ".omp/agent/RULES.md"
        ".gemini/GEMINI.md"
      ]
      (_: {
        source = ./files/AGENTS.md;
      });

  options.aiHarnesses = {
    mode = lib.mkOption {
      type = lib.types.enum [
        "restricted"
        "auto"
        "yolo"
      ];
      default = "restricted";
      description = "Permission profile for generated AI harness configs.";
    };

    mcp = {
      browserHost = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "SSH host running Browser Profile MCP. Use null for local Chrome.";
      };
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Whether to generate and load MCP server configs.";
      };
      enabledServers = lib.mkOption {
        type = lib.types.nullOr (lib.types.listOf lib.types.str);
        default = null;
        description = "MCP server names to enable. null means all known servers.";
      };
    };

    claude.localModelBaseUrl = lib.mkOption {
      type = lib.types.str;
      default = "http://pc:6868";
      description = "Default base URL `claude-local` discovers local models from.";
    };

    omp.autoMode = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Whether OMP loads the automode permission reviewer in auto mode.";
    };

    pi.disabledPackages = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Pi package sources to omit, uninstall, and skip package-specific setup for.";
    };

    pi.localModelBaseUrl = lib.mkOption {
      type = lib.types.str;
      default = "http://pc:6868";
      description = "Base URL Pi uses to discover local models.";
    };

    pi.localSideBaseUrl = lib.mkOption {
      type = lib.types.str;
      default = "http://pc:6869";
      description = "Base URL Pi uses for local side models.";
    };
  };
}
