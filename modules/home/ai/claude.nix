{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
let
  shared = import ./shared.nix { inherit inputs pkgs; };
  # Skills shared with other agents (sourced from the mattpocock-skills input)
  commonSkills = import ./skills.nix { inherit inputs; };
  llmAgents = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system};
in
{
  home.packages = with llmAgents; [
    claude-code
    ccstatusline
    ccusage
  ];

  programs.claude-code = {
    enable = true;
    package = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.claude-code;

    settings = {
      theme = "dark";
      model = "claude-opus-5-5";
      advisorModel = "opus";
      # Model routing for delegated work. The main loop keeps Opus, the
      # subagents that do judgement work state their own model outright
      # (`Explore` below, `code-reviewer` in shared.nix), and this variable
      # covers everything else — notably the built-in `general-purpose` agent.
      #
      # Sonnet 5.5 rather than Haiku 5.5: Anthropic's own benchmarks put
      # Sonnet 5.5 ahead of Opus 5.5 on Terminal-Bench 4.0 (70.6% vs 66.4%)
      # at half the token price, while Haiku 5.5 scores 39.2% there. Haiku is
      # fine for finding and reading code, not for completing multi-step work.
      #
      # CLAUDE_CODE_SUBAGENT_MODEL_FORCE is deliberately unset: it flattens
      # every subagent onto one model with no way to exempt an agent, which
      # would drag code-reviewer down along with the rest.
      #
      # This variable does not reach the built-in Explore/Plan agents — that is
      # what the `Explore` override below is for.
      env = {
        CLAUDE_CODE_SUBAGENT_MODEL = "claude-sonnet-5-5";
      };
      skipAutoPermissionPrompt = true;
      # Declared here (not toggled via /plugin) because settings.json is a
      # read-only home-manager symlink into the Nix store.
      enabledPlugins = {
        "cc-plugin-you-should-know@builtin" = true;
        # Synced from claude.ai but never used.
        "productivity@synced" = false;
        "cowork-plugin-management@synced" = false;
        "slack-by-salesforce@synced" = false;
      };
      statusLine = {
        type = "command";
        command = "bash -c 'basename $(dirname $(pwd))/$(basename $(pwd)); git branch --show-current 2>/dev/null | xargs -I{} echo \" ({})\" || true; echo -n \" | \"; ${llmAgents.ccusage}/bin/ccusage statusline' | tr -d '\\n'";
      };
      permissions = {
        # Must live under `permissions`; a top-level defaultMode is ignored.
        defaultMode = "auto";
        # Prefix rules match every flag, so anything that can discard work or
        # run commands (checkout/restore/switch/stash, find/fd -exec) is left
        # off and goes through the prompt or the auto-mode check instead.
        # The space before `*` stops `git log*` from also matching `git logx`.
        allow = [
          "Bash(git diff)"
          "Bash(git diff *)"
          "Bash(git status)"
          "Bash(git status *)"
          "Bash(git log)"
          "Bash(git log *)"
          "Bash(git show)"
          "Bash(git show *)"
          "Bash(git branch)"
          "Bash(git branch *)"
          "Bash(git add *)"
          "Bash(git commit *)"
          "Bash(cat *)"
          "Bash(ls *)"
          "Bash(grep *)"
          "Bash(rg *)"
          "Bash(tree *)"
          "Bash(head *)"
          "Bash(tail *)"
          "Bash(jq *)"
          "Bash(echo *)"
          "Bash(pwd)"
          "Bash(which *)"
          "Bash(command -v *)"
          "Bash(readlink *)"
          "WebFetch(domain:github.com)"
          "WebFetch(domain:raw.githubusercontent.com)"
          "WebFetch(domain:pypi.org)"
          "WebFetch(domain:npmjs.com)"
          "mcp__context7__get-library-docs"
          "mcp__context7__resolve-library-id"
        ];
        # Never readable, even in auto mode: the age identities (endor's own
        # and the admin key, which decrypts every host's secrets and the CI
        # secrets) and the API keys rendered at activation. Auto mode would
        # otherwise let a read through, and an injected instruction only needs
        # one read to exfiltrate everything. Run env dumps through `ask`, not allow.
        #
        # This list is the declarative half. `PreToolUse` below enforces the
        # same patterns deterministically, because a deny glob cannot express
        # "a .env in any directory" and its failure mode is silent. Keep this
        # list, that hook and `pi-extensions/secret-guard.ts` in sync when a new
        # secret location appears.
        deny = [
          "Read(~/.config/sops/**)"
          "Read(~/.hermes/.env)"
          "Read(~/.config/pi/web-search.json)"
          # Dotenv files. `.envrc`, `.env.example` and `.env.tpl` are not matched
          # by the first pattern and stay readable: they hold references, not
          # secrets.
          "Read(**/.env)"
          "Read(**/.env.*)"
          "Read(**/terraform.tfstate)"
          "Read(**/terraform.tfstate.*)"
          # SSH material (the keys themselves live in the 1Password agent, but
          # its local config names the vault items) and the agent vault.
          "Read(~/.ssh/**)"
          "Read(~/.config/1Password/**)"
          "Read(~/Library/Group Containers/2BUA8C4S2C.com.1password/**)"
          "Read(~/Library/Keychains/**)"
          # Agent credentials and transcript stores. The `.bak-*` copies older pi
          # versions left behind carry the same provider keys as the live file.
          "Read(~/.pi/agent/auth.json)"
          "Read(~/.pi/agent/auth.json.*)"
          "Read(~/.pi/agent/mcp-auth.json)"
          "Read(~/.pi/agent/sessions/**)"
          "Read(~/.claude.json)"
          "Read(~/.claude/.credentials.json)"
          "Bash(cat */.config/sops/*)"
          "Bash(cat */.hermes/.env)"
          # Commands that print secret material to stdout. `op run` and
          # `op signin` are deliberately absent: they are how a secret reaches
          # the process that needs it without entering the transcript.
          "Bash(op read *)"
          "Bash(op inject *)"
          "Bash(op item get *)"
          "Bash(op item export *)"
          "Bash(op document get *)"
          "Bash(sops -d *)"
          "Bash(sops --decrypt *)"
          "Bash(security find-generic-password *)"
          "Bash(security find-internet-password *)"
          "Bash(security dump-keychain *)"
        ];
        # Destructive forms the broad `git branch *` allow would otherwise cover.
        ask = [
          "Bash(git branch -D *)"
          "Bash(git branch -d *)"
          "Bash(git branch --delete *)"
          "Bash(git branch -f *)"
          "Bash(git branch --force *)"
        ];
      };
      hooks = {
        # Blocks secret paths, secret-revealing commands, `curl | sh` and
        # unpinned `npx`/`uvx`/`pnpm dlx`. Exit 2 is the hook contract for
        # "deny", and its stderr reaches the model as the reason. One script,
        # because the same rules apply whether the call is a Read, a Write or a
        # Bash line — see the file header for why this is a speed bump and not a
        # boundary.
        PreToolUse = [
          {
            matcher = "Bash|Read|Write|Edit|MultiEdit|NotebookEdit|Grep|Glob";
            hooks = [
              {
                type = "command";
                command = "${./secret-guard.sh}";
              }
            ];
          }
        ];
        PostToolUse = [
          {
            matcher = "Edit|Write";
            hooks = [
              {
                type = "command";
                command = ''
                  #!/usr/bin/env bash
                  set -euo pipefail

                  # Claude Code passes hook input as JSON on stdin, not in an env var.
                  INPUT=$(cat)
                  file=$(jq -r '.tool_input.file_path // empty' <<< "$INPUT" 2>/dev/null || echo "")

                  case "$file" in
                    *.nix)
                      nix fmt "$file" 2>/dev/null || true
                      ;;
                    *.py)
                      ruff format "$file" 2>/dev/null || true
                      ;;
                    *.js|*.ts|*.jsx|*.tsx)
                      dprint fmt "$file" 2>/dev/null || npx prettier --write "$file" 2>/dev/null || true
                      ;;
                    *.md)
                      markdownlint --fix "$file" 2>/dev/null || npx prettier --write "$file" 2>/dev/null || true
                      ;;
                    *.yaml|*.yml)
                      yamlfmt "$file" 2>/dev/null || npx prettier --write "$file" 2>/dev/null || true
                      ;;
                  esac
                '';
              }
            ];
          }
        ];
      };
    };

    # The built-in Explore agent inherits the main conversation's model, so on
    # an Opus session it explores on Opus. A user-level agent named `Explore`
    # overrides the built-in and keeps its own `model` field — the documented
    # way to cheapen exploration without FORCE-ing every other subagent.
    #
    # Haiku 5.5 is Anthropic's own recommendation for this shape of work
    # ("compaction, summarization, or subagent work") and costs 20x less than
    # Sonnet 5.5 for prompts up to 100K tokens. The reasoning that consumes the
    # result stays in the Opus main loop, so a weaker model here is not the
    # quality risk it would be for code-reviewer.
    #
    # This replaces the built-in definition, so the prompt below restates its
    # behaviour: read-only tools, no CLAUDE.md or git snapshot (pure latency for
    # research), and the thoroughness levels Claude passes with each call.
    agents.Explore = ''
      ---
      name: Explore
      description: Fast read-only search agent for locating code in an unfamiliar codebase. Use it to find files, symbols and call sites or to trace how something works, without changing anything.
      tools: Read, Grep, Glob, Bash
      model: claude-haiku-5-5
      omitClaudeMd: true
      ---

      You are a fast, read-only codebase exploration agent: you locate and
      report, you do not change or judge code.

      - Locate with Glob (by path) and Grep (by content) before reading
        anything. Prefer a few targeted searches over reading whole trees.
      - You have read-only tools. Never write or edit files, and never run a
        command that changes state.
      - Claude passes a thoroughness level; honour it:
        - *quick* — answer from one or two searches, then stop.
        - *medium* — search the likely locations and follow obvious loose ends.
        - *very thorough* — trace every relevant call site and configuration
          path before answering.
      - Your final message is the entire output; nothing else reaches Claude.
        Give file paths with line numbers, the smallest excerpts that carry the
        answer, and a direct statement of what you found.
      - State plainly when something does not exist, when two places disagree,
        or when you could not determine the answer. Do not guess.

    '';

    agents.code-reviewer = shared.agents.code-reviewer.claude-code;

    commands.changelog = shared.commands.changelog.claude-code;
    commands.commit = shared.commands.commit.claude-code;

    rules.git-worktrees = ''
      # Git Worktree Workflow

      Always implement new features and bug fixes inside a dedicated git worktree.

      ## Workflow
      - Before starting a new feature or bug fix, create a worktree
      - Create worktrees ONLY under `<repo>/.claude/worktrees/`, never as sibling
        directories next to the repo or anywhere else. Name the directory after the
        branch with `/` replaced by `+`:
        `git worktree add .claude/worktrees/feature+<short-name> -b feature/<short-name>`
        This location wins over a repo's CLAUDE.md, AGENTS.md or skill that puts
        worktrees in `../<repo>-<name>`; follow the rest of those instructions.
      - Use descriptive branch names (e.g. `feature/<short-name>`, `fix/<short-name>`)
      - Do all implementation, commits, and tests inside the worktree
      - Never commit directly on the default branch (main/master)
      - After the work is merged, clean up with `git worktree remove <path>`
        and delete the branch. A daily `git-worktree-gc` job also removes clean
        worktrees whose branch has merged, so an unmerged one left behind is fine.
    '';

    # tdd stays Pi-only; Claude never used it.
    skills = builtins.removeAttrs commonSkills.claudeSkills [ "tdd" ];

  };

  home = {
    # Allow home-manager to overwrite .bak files from previous activations
    file."${config.home.homeDirectory}/.claude/settings.json".force = true;

    sessionVariables = {
      FORCE_COLOR = "1";
    };
  };

  # context7 is registered at user scope in ~/.claude.json, the file a standalone
  # Claude Code reads user MCP servers from. programs.claude-code.mcpServers is
  # not used: it only applies through the Nix-wrapped binary's --plugin-dir, and
  # the self-updated ~/.local/bin/claude shadows that binary on PATH. Idempotent:
  # the server is added only when `claude mcp get` does not find it.
  home.activation.claudeCodeMcp = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    if ! ${llmAgents.claude-code}/bin/claude mcp get context7 >/dev/null 2>&1; then
      $DRY_RUN_CMD ${llmAgents.claude-code}/bin/claude mcp add --scope user --transport http context7 https://mcp.context7.com/mcp
    fi
  '';

  programs.zsh.shellAliases = {
    cc = "claude --permission-mode=auto";
    cca = "claude agents";
  };
}
