{
  pkgs,
  inputs,
  config,
  ...
}:

let
  # The official Pi flake (github:earendil-works/pi) builds upstream's own
  # nix/package.nix, so the binary matches the release the installer and
  # `pi update` ship. The home-manager `programs.pi-coding-agent` module below
  # comes from home-manager itself — only the package is taken from the input.
  piPackage = inputs.pi.packages.${pkgs.stdenv.hostPlatform.system}.pi;
  # Skills shared with other agents (sourced from the mattpocock-skills input)
  commonSkills = import ./skills.nix { inherit inputs; };
in

{
  programs.pi-coding-agent = {
    enable = true;
    package = piPackage;
    extraPackages = [
      pkgs.git
      pkgs.nodejs
      pkgs.bun
    ];
    settings = {
      hideThinkingBlock = true;
      defaultProvider = "opencode-go";
      defaultModel = "deepseek-v4.1-flash";
      defaultThinkingLevel = "high";
      quietStartup = true;
      packages = [
        "git:github.com/otahontas/pi-coding-agent-catppuccin"
        "npm:pi-tool-display@0.5.0"
        "npm:pi-powerline-footer@0.22.0"
        "npm:pi-subagents@0.88.0"
        "git:github.com/nicobailon/pi-web-access"
        "npm:context-mode@2.1.8"
        "npm:@juicesharp/rpiv-todo@2.15.0"
        "npm:@juicesharp/rpiv-ask-user-question@2.15.0"
        "npm:@juicesharp/rpiv-advisor@2.15.0"
        "npm:@ff-labs/pi-fff@0.11.0"
        # Background shell jobs (`bg_run`), inspect-only child Pi agents
        # (`bg_delegate`), and the multi-model Fusion workflows — the pieces
        # pi-subagents does not cover (it orchestrates children, not shell
        # jobs). Versions are pinned like the rest of the npm list; nothing
        # updates them at activation. The two `git:` sources cannot be pinned by
        # rev (pi clones the URL, there is no ref syntax), so they follow their
        # default branch and only move on an explicit `pi-update`.
        # Note the package also applies Claude Code OAuth attribution and
        # exact-match prompt sanitization to Anthropic routes by default.
        "npm:pi-background-tasks@2.6.10"
        # Official Command Code provider: registers `command-code/<model>` for
        # every model on the plan, read live from the Provider API at startup.
        # The key lives in ~/.pi/agent/auth.json (`/login command-code`) or
        # CMD_API_KEY. Claude Haiku rejects requests with thinking on; use
        # `command-code/claude-haiku-5-5:off`.
        "npm:@commandcode/pi-commandcode-provider@0.3.0"
      ];
    };
  };

  # MCP servers are configured for Pi's own client: user-level servers live in
  # ~/.pi/agent/mcp.json (written below), project servers in .pi/mcp.json.
  # https://pi.dev/docs/latest/mcp documents the format. The pi-mcp-adapter
  # extension that used to own this file (with its own mcp-adapter.json name,
  # since <agent dir>/mcp.json was reserved for the built-in client) is gone —
  # there is now only the built-in client, and no `settings.json` key involved.
  #
  # Custom skills. ~/.pi/agent/skills/ is a global pi skill location, so
  # skills placed there are auto-discovered at startup (no settings change
  # needed). Each skill is a directory containing a SKILL.md per the Agent
  # Skills spec (https://agentskills.io/specification). Common skills come
  # from ./skills.nix; Pi-only skills are declared here.
  home.file = {
    # pi installs its npm extensions with `npm install --prefix
    # ~/.pi/agent/npm`, and npm reads the `.npmrc` of that prefix as its
    # *project* config — so this only affects pi's package installs/updates.
    #
    # It overrides prefer-offline=true from ~/.npmrc, which npm maps to HTTP
    # cache mode `force-cache`: cached registry metadata is reused no matter how
    # stale it is. The registry serves two packuments per package (compressed
    # "corgi" and full) and they are cached separately (the response carries
    # `vary: accept`), so the full copy is only refreshed by a full-metadata
    # request. Once it lags behind, it advertises a `latest` dist-tag taken from
    # the fresh corgi copy while missing that version, and `pi update
    # --extensions` dies with `ETARGET No matching version found for <pkg>@<v>`.
    # prefer-offline=false restores normal revalidation (metadata is
    # `max-age=300`) and keeps updates working.
    ".pi/agent/npm/.npmrc".text = "prefer-offline=false\n";

    # `description` is what the client lists the server as in the system prompt
    # and what tool search ranks its tools by; without it the first line of the
    # server's instructions is used after it connects.
    ".pi/agent/mcp.json".text = builtins.toJSON {
      mcpServers = {
        context7 = {
          url = "https://mcp.context7.com/mcp";
          description = "Up-to-date library and framework documentation for a given version";
        };
        grep-mcp = {
          url = "https://mcp.grep.app";
          description = "Search real-world code across millions of public GitHub repositories";
        };
      };
    };

    ".pi/agent/skills/commit-all" = {
      source = ./skills/commit-all;
      recursive = true;
    };

    # The board's judgement layer: when to note vs move vs block vs file a card,
    # which is the part the dispatch protocol (a prompt, so every line costs)
    # does not carry. The verbs stay in `herdr-kanban help`, which the skill
    # points at rather than quoting — a third copy of the protocol block would
    # be a third thing to drift. Global scope is deliberate: the board is
    # machine-wide across workspaces, so a dispatched agent is not the only one
    # that needs to find it. See adace123/herdr-kanban.
    ".pi/agent/skills/herdr-kanban" = {
      source = ./skills/herdr-kanban;
      recursive = true;
    };

    # Deterministic post-deploy checks for the NixOS hosts (HA logs, Caddy, HA
    # container, Beszel). Written for the OpenCode CLI under .opencode/skills/
    # and moved here when that CLI was dropped — the scripts resolve their own
    # directory, so nothing but SKILL.md's paths had to change. Edit them here,
    # not under ~/.pi, which is a read-only store symlink.
    ".pi/agent/skills/post-deploy-test" = {
      source = ./skills/post-deploy-test;
      recursive = true;
    };

    # OpenCode Go/Zen reject a request without `x-opencode-session` with
    # `400 MissingSessionID`. Pi sends it on its own requests, but that merge
    # lives in the coding agent's stream wrapper, so an extension running a
    # model itself — `@juicesharp/rpiv-advisor`'s reviewer side-call — never gets
    # it and the tool fails while the executor works. This extension registers
    # the session's own id as a provider header on `session_start`, which lands
    # on both paths and makes extension side-calls work. See the file header and
    # docs/ai.md.
    ".pi/agent/extensions/opencode-session.ts".source = ./pi-extensions/opencode-session.ts;

    ".config/rpiv-advisor/advisor.json".text = builtins.toJSON {
      modelKey = "opencode-go/glm-5.3-flash";
      effort = "high";
    };
  }
  // commonSkills.piFiles;

  # Extension updates are deliberately NOT run at activation. They used to be
  # (`pi update --extensions` on every switch), which meant an unattended
  # `home-manager switch` installed whatever the registry or a git default
  # branch served at that moment, as code that then runs inside agent sessions.
  # npm sources are version-pinned above; the git sources cannot be, so they
  # move only when a human runs `pi-update`.

  sops.secrets = {
    tinyfish-api-key = { };
  };

  # Render the TinyFish API key into web-search.json at activation.
  # pi-web-access v0.17+ resolves the config file from PI_CODING_AGENT_DIR,
  # then $XDG_CONFIG_HOME/pi, before falling back to ~/.pi — and this
  # machine exports XDG_CONFIG_HOME=/Users/aaron/.config, so the runtime
  # reads ~/.config/pi/web-search.json, NOT ~/.pi/web-search.json. Writing
  # to the wrong path silently ignores summaryModel and falls back to
  # github-copilot/claude-haiku-4.5 for summaries.
  # config.sops.secrets.<name> is a module option, not the decrypted value —
  # the placeholder is substituted with the real key by sops-install-secrets.
  sops.templates.".config/pi/web-search.json" = {
    content = builtins.toJSON {
      tinyfishApiKey = config.sops.placeholder.tinyfish-api-key;
      provider = "tinyfish";
      autoOpenBrowser = false;
      summaryModel = "opencode-go/deepseek-v4.1-flash";
    };
    path = "${config.home.homeDirectory}/.config/pi/web-search.json";
  };
}
