{
  inputs,
  pkgs,
  lib,
  ...
}:
let
  # User-level MCP servers for OMP's native provider: it reads exactly
  # ~/.omp/agent/mcp.json (discovery/builtin.ts). Kept in sync with the Pi
  # user-level file in pi.nix. Installed as a writable regular file for the
  # same reason as config.yml — `/mcp` toggles servers by rewriting the
  # enable lists in this file, and a read-only store symlink would fail with
  # EACCES. Declared values are re-asserted on the next switch.
  #
  # OMP has no per-server `description` field (only `instructions`), so the
  # descriptions pi.nix sets are deliberately absent: OMP shows the server name
  # plus whatever instructions the server itself returns.
  mcpConfig = pkgs.writeText "omp-mcp.json" (
    builtins.toJSON {
      mcpServers = {
        context7 = {
          type = "http";
          url = "https://mcp.context7.com/mcp";
        };
        grep-mcp = {
          type = "http";
          url = "https://mcp.grep.app";
        };
      };
    }
  );

  # Catppuccin as shipped, with the user-prompt bubble lifted off the page:
  # the built-in maps userMessageBg to `mantle` (#181825) on a `base` (#1e1e2e)
  # terminal, so the bubble the renderer fills is nearly invisible. surface0
  # (#313244) is the palette's own raised surface; OMP's user bubble has no
  # border option, so the fill is the whole affordance.
  #
  # The Catppuccin base is vendored beside this module because the official
  # flake does not expose it as a standalone theme file. Custom themes must
  # carry every schema token; keep this copy aligned with the pinned theme
  # schema in the OMP source.
  catppuccinTheme = builtins.fromJSON (builtins.readFile ./omp-dark-catppuccin.json);
  userPromptTheme = catppuccinTheme // {
    name = "dark-catppuccin-blocks";
    colors = catppuccinTheme.colors // {
      userMessageBg = "surface0";
      userMessageText = "text";
    };
  };
in
{
  imports = [ inputs.omp.homeManagerModules.default ];

  # OMP's package and Home Manager module come from the official flake input;
  # this module declares our user-specific writable config and settings.
  #
  # The hand-installed brew `omp` (/opt/homebrew/bin/omp, can1357/tap) this
  # replaces has been removed, so `omp` on PATH is this profile's binary.
  programs.omp = {
    enable = true;
    settings = {
      hideThinkingBlock = true;
      # "box" is the "Rounded Box" composer: status line embedded in the top
      # border, compact 2-line prompt.
      composer.shape = "box";
      # Claude-Code-style next-prompt suggestion: after each completed turn
      # the model predicts your next message as ghost text in the empty
      # composer (Tab/→ inserts without sending). Costs one extra billed
      # request per turn (counted in /stats).
      composer.predictions = true;
      # Nerd Font glyphs for icons/symbols; requires a Nerd Font in the terminal
      # (or a Glyph Protocol terminal, which ships icons in-band).
      symbolPreset = "nerd";
      theme.dark = "dark-catppuccin-blocks";
      # No native browser. The `browser` eval prelude (Puppeteer, cmux/Tern
      # surfaces, relay, CDP) is disabled outright; the `browser-routing` skill
      # sends web work to ego lite when a UI or the signed-in profile is needed
      # and to agent-browser when it is not. This also stops OMP dropping
      # browser MCP servers from discovery, which it does while the built-in
      # prelude is callable.
      browser.enabled = false;
      # The home-manager module reinstalls config.yml on every switch, and the
      # declarative file has no `setupVersion` (OMP writes that itself when the
      # wizard finishes). OMP therefore reads the version as 0, treats setup as
      # never completed, and replays the onboarding wizard on the next launch
      # (every start, if the wizard is dismissed with Ctrl-C, which skips the
      # completion write). Every choice its scenes ask for is declared here
      # anyway; `omp setup` still forces the full wizard when it is wanted.
      startup.setupWizard = false;
      tools = {
        approvalMode = "always-ask";
        # Per-tool overrides are honoured in every mode. `always-ask` only
        # auto-approves read-tier tools, so allow the write-tier ones — `edit`
        # (also covers moves/renames and `apply_patch`), `write`, and
        # `ast_edit` — the same way `bash` is allowed. Anything still exec-tier
        # (eval, browser, task) keeps prompting.
        approval.bash = "allow";
        approval.edit = "allow";
        approval.write = "allow";
        approval.ast_edit = "allow";
      };
      # Transcript noise: `toolActivity = "hidden"` keeps tool calls/results
      # out of the transcript (the TUI still shows status rows), which also
      # quiets web_search output. This replaces the boolean
      # `display.hideToolActivity` OMP migrated away from in 19.x. There is no
      # per-tool "hide web_search results" knob — `web_search.enabled = false`
      # is the only way to silence it, and that removes the tool entirely.
      display.toolActivity = "hidden";
      # Scores cited below are the Artificial Analysis Intelligence Index
      # v5.0.2. CommandCode's per-model pages now report the same version
      # (spot-checked 2026-12: GLM-5.3-Flash 27.7, Spark 1.3 36.6, Sonnet 5.5
      # 54.7), but never mix a v5.0.2 number with a v4.3 one from an older page.
      modelRoles = {
        # Normal interactive work: commandcode deepseek-v4.1-flash (native
        # vision, 1M ctx, 66K max out). Thinking level pins reasoning effort;
        # high is the default. The GOAT plan gives this model the largest
        # allowance (~256k requests/month) and its $0.003 cache-read rate is
        # the cheapest reasoning model there, so long sessions stay cheap.
        default = "commandcode/deepseek/deepseek-v4.1-flash:high";
        # Fast, cheap utility work: reads, searches, titles, handoffs. Nothing
        # reasons from its output, so the cheapest bulk model wins — MiMo
        # Flash at $0.14/$0.28 per 1M undercuts the DeepSeek default and has no
        # thinking levels to pay for.
        smol = "commandcode/xiaomi/mimo-v2.6-flash";
        # Thorough reasoning where latency is fine: reviewer agent, hard
        # problems. Muse Ember 1.1 scores 40.8 (AA v5.0.2) — above Ergo, Spark,
        # Haiku and every other non-premium model — at $0.07/$0.35 per 1M with
        # a $0.002 cache read, and GOAT allows ~88.5k requests/month. It is
        # cross-family from the DeepSeek default and needs no contributor
        # opt-in. The commandcode entry declares no thinking levels, so no
        # `:effort`; it is text-only, which is fine for code review. OMP's
        # catalog still reports `pricingStatus: unknown` (0/0) for it, so Agent
        # Hub cost is blank for these roles; billing is the GOAT rate above.
        slow = "commandcode/meta/muse-ember-1.1";
        # Passive per-turn review (see `advisor` below): deliberately
        # cross-family from the DeepSeek default for independent judgment.
        # GLM-5.3-Flash at high effort is the same reviewer Pi's rpiv-advisor
        # points at ($0.15/$0.50 per 1M, 1M ctx) — a full-strength flash model
        # rather than a contributor endpoint, and still cheap per turn.
        advisor = "commandcode/z-ai/glm-5.3-flash:high";
        # General subagent work. Same model as `default` so parallel workers
        # draw on the plan's largest allowance (~256k requests/month) instead
        # of draining a small one.
        task = "commandcode/deepseek/deepseek-v4.1-flash:high";
        # Plan-mode architecture: 1M context on the same Muse Ember 1.1 as
        # `slow` — 40.8 (AA v5.0.2) against Ergo's 38, on an ~88.5k
        # requests/month allowance against Ergo's ~6.9k, at a fifth of Ergo's
        # price and with a 15x cheaper cache read. Cross-family independence is
        # not required of `plan`; the reviewer/security-reviewer pair carries
        # it. No `:effort` — the commandcode entry declares no thinking levels.
        # Text-only, so the fallback keeps Qwen 0902 for image-bearing plans.
        plan = "commandcode/meta/muse-ember-1.1";
        # UI/UX work: the highest-scored model on the plan (55, AA v5.0.2) with
        # native vision and 1M context, but only ~$10/month. Designer runs are
        # occasional, and the fallback chain drops to Qwen when it runs out.
        designer = "commandcode/claude-sonnet-5-5:medium";
        # Commit messages: single-shot, diff-heavy, judgment over speed.
        # Ember 1.1 scores 40.8 (AA v5.0.2) against Haiku 5.5's 36.5, costs
        # $0.07/$0.35 per 1M against $0.10/$0.50, cache-reads at $0.002 against
        # $0.01, and has a real 1M window where the commandcode Haiku entry is
        # 100k before the 5x long-context tier. No `:effort` — the entry
        # declares no thinking levels.
        commit = "commandcode/meta/muse-ember-1.1";
        # Titles, memory summaries, speech cleanup: cheapest output wins, and
        # MiMo Flash's 1M context keeps long session summaries safe.
        tiny = "commandcode/xiaomi/mimo-v2.6-flash";
        # Image inspection: the strongest declared-vision model that still has
        # a whole monthly pool to itself. Muse Spark 1.3 scores 37 at
        # $1.25/$4.25 per 1M with 1M context and native vision, ahead of Gemini
        # 3.8 Flash (31, $1.50/$7.50) on both intelligence and price at the
        # same $0.15 cache rate (AA v5.0.2), and the role is rare enough that
        # its ~2.1k requests/month never bind. Sonnet 5.5 (55) scores higher
        # but its $10 allowance belongs to `designer`. The DeepSeek default and
        # GLM-5.3-Flash both declare vision on their own entries, hence they
        # back the fallback.
        vision = "commandcode/meta/muse-spark-1.3:high";
      };
      # Independent security review: MiMo V2.6 Pro is a distinct family from
      # the DeepSeek default, the Muse reviewer, and the Qwen planner; it
      # scores 30 (AA v5.0.2) at $0.435/$0.87 per 1M. The entry declares no
      # thinking levels, so no `:effort` suffix.
      task.agentModelOverrides.security-reviewer = "commandcode/xiaomi/mimo-v2.6-pro";
      # The reviewer and security-reviewer already are the independent check;
      # stacking the advisor on them doubles review cost for a second opinion
      # that is the same model.
      task.agentAdvisor = {
        reviewer = "off";
        security-reviewer = "off";
      };
      # Retry fallback chains: the active chat model's primary is its
      # `modelRoles.<role>` above; these are the ordered fallbacks walked on
      # provider errors (429s, quota walls, outages) when
      # `retry.modelFallback` is on (the default). Cross-family where it
      # matters: default/slow fall back across DeepSeek/Muse/GLM so one model
      # failing doesn't kill the turn.
      # No contributor endpoint is used anywhere: `slow` moved from
      # `muse-spark-1.3-contributor` to standard-endpoint Muse Ember 1.1, so
      # every role and every chain leg is a standard endpoint and training-data
      # exposure is opt-in only for a role that deliberately chooses it (none
      # currently do). `slow`, `plan` and `commit` all name Muse Ember 1.1, so
      # they share its ~88.5k-request/month pool; if it walls, their chains
      # diverge at the first leg (plan to Qwen 0902 for image-bearing plans,
      # slow/commit to the DeepSeek default) rather than stacking on one model.
      # GLM-5.3-Flash fan-in is deliberate: advisor's
      # primary, and a fallback leg of default/plan/slow/task/vision, because
      # it is cheap with the deepest pool after DeepSeek (~59k req/mo). Task's
      # first fallback is the fast DeepSeek SKU so a DeepSeek quota wall does
      # not dump default and task onto GLM at once. Muse Spark 1.3 standard
      # (~2.1k req/mo) is the `vision` primary — rare enough that the thin pool
      # never binds — and only the last leg of default and advisor. Designer
      # fallback matches `:medium` effort; smol/tiny/commit fallbacks pin
      # `:low` effort to stay cheap — nothing reasons from their output.
      #
      # Cross-provider tail: the first two legs of every chain stay inside
      # commandcode, which covers a per-model pool running out (the GOAT plan
      # meters each model separately) but not the plan itself going dry — a
      # 5h/weekly credit wall fails every commandcode selector at once, which
      # leaves a commandcode-only chain with nothing to walk to. The last two
      # legs are OpenCode Zen's free tier: `*-free` models at $0/0 per 1M, with
      # no plan quota to exhaust and a rate limit instead (see below).
      #
      # Prerequisite: `opencode-zen` is an API-key provider, so `omp login
      # opencode-zen` (https://opencode.ai/auth) is how the key gets stored —
      # and it is why `retry.usageAwareFallback` stays off: that path
      # deliberately excludes plain API keys, so these legs only ever fire on a
      # provider error.
      #
      # Measured on 2026-11-18, after refreshing the key: the free tier does
      # not serve on demand. Every `*-free` call answers
      # `429 FreeUsageLimitError` with `retry-after` ≈ 85 minutes
      # (account-wide, so a new key does not reset it), and the calls that do
      # succeed land on a rotated OpenCode Go credential — the cancelled plan's
      # keys, valid only until that period ends. Treat these two legs as
      # best-effort: they cost nothing, they serve when the window happens to be
      # open, and they fast-fail otherwise. They are not a guarantee.
      #
      # The free catalog is also volatile: it went from 46 entries to 11 in a
      # day, so a selector here can start answering `Model … not found` without
      # any config change. Re-check every `opencode-zen/*` leg against
      # `omp models --json` before touching this list.
      #
      # Model choice is conservative where the choice is real: the DeepSeek
      # free entry is the same upstream family as the commandcode default,
      # `hy4-flash-free` and `nemotron-3.5-super-vl-free` keep a 1M window (the
      # DeepSeek free entry drops to 200k), and every vision leg is one of those
      # two image-capable free entries. Contributor endpoints, paid or free,
      # stay out of this list: no role opts into data use, so neither does the
      # fallback.
      #
      # `agentModelOverrides.security-reviewer` names a model outside every
      # role, so it gets its own model-selector key, which OMP matches whenever
      # that model is active regardless of role.
      retry.fallbackChains = {
        default = [
          "commandcode/z-ai/glm-5.3-flash:high"
          "commandcode/meta/muse-spark-1.3:high"
          "opencode-zen/deepseek-v4.1-flash-free:high"
          "opencode-zen/hy4-flash-free:high"
        ];
        smol = [
          "commandcode/z-ai/glm-5.3-flash:low"
          "commandcode/deepseek/deepseek-v4.1-flash:low"
          "opencode-zen/mimo-v2.6-flash-free:low"
          "opencode-zen/flint-40b-free:low"
        ];
        slow = [
          "commandcode/deepseek/deepseek-v4.1-flash:high"
          "commandcode/z-ai/glm-5.3-flash:high"
          "opencode-zen/deepseek-v4.1-flash-free:high"
          "opencode-zen/hy4-flash-free:high"
        ];
        advisor = [
          "commandcode/deepseek/deepseek-v4.1-flash:high"
          "commandcode/meta/muse-spark-1.3:high"
          "opencode-zen/hy4-flash-free:high"
          "opencode-zen/deepseek-v4.1-flash-free:high"
        ];
        task = [
          "commandcode/deepseek/deepseek-v4.1-flash-fast:high"
          "commandcode/z-ai/glm-5.3-flash:high"
          "opencode-zen/deepseek-v4.1-flash-free:high"
          "opencode-zen/hy4-flash-free:high"
        ];
        plan = [
          "commandcode/Qwen/Qwen3.8-Max-0902:xhigh"
          "commandcode/z-ai/glm-5.3-flash:high"
          "opencode-zen/hy4-flash-free:high"
          "opencode-zen/deepseek-v4.1-flash-free:high"
        ];
        designer = [
          "commandcode/Qwen/Qwen3.8-Max-0902:medium"
          "commandcode/deepseek/deepseek-v4.1-flash:high"
          "opencode-zen/hy4-flash-free:medium"
          "opencode-zen/nemotron-3.5-super-vl-free:medium"
        ];
        commit = [
          "commandcode/deepseek/deepseek-v4.1-flash:low"
          "commandcode/z-ai/glm-5.3-flash:low"
          "opencode-zen/flint-40b-free:low"
          "opencode-zen/deepseek-v4.1-flash-free:low"
        ];
        tiny = [
          "commandcode/deepseek/deepseek-v4.1-flash:low"
          "commandcode/z-ai/glm-5.3-flash:low"
          "opencode-zen/mimo-v2.6-flash-free:low"
          "opencode-zen/flint-40b-free:low"
        ];
        vision = [
          "commandcode/deepseek/deepseek-v4.1-flash:high"
          "commandcode/z-ai/glm-5.3-flash:high"
          "opencode-zen/hy4-flash-free:medium"
          "opencode-zen/nemotron-3.5-super-vl-free:medium"
        ];
        "commandcode/xiaomi/mimo-v2.6-pro" = [
          "commandcode/z-ai/glm-5.3-flash:high"
          "opencode-zen/deepseek-v4.1-flash-free:high"
          "opencode-zen/hy4-flash-free:high"
        ];
      };
      # A commandcode model that has hit its 5h/weekly wall answers 429/402
      # immediately. Off (the default), a turn whose thinking is signed by that
      # model keeps retrying it through `retry.maxRetries` (10 doublings from
      # 500ms) before the chain is reached at all — minutes of stalling on a
      # wall that will not move inside the turn. On, the rate-limit error walks
      # the chain straight away, so a per-model pool that is spent moves to the
      # cross-family leg instead of burning the backoff budget.
      #
      # `retry.usageAwareFallback` stays off: it would only spend the same
      # plan-wide credits on another commandcode model, and there is no
      # external plan for the reserve margin to protect. Turn it on together
      # with real cross-provider legs, not before them.
      retry.rateLimitWalksChain = true;
      # Autonomous memory: project-scoped summaries/lessons from persisted
      # sessions, injected as a Memory Guidance block at startup
      # (`memory://root`, `memory://root/MEMORY.md`, `memory://root/learned.md`
      # via `read`). `autolearn` adds the `learn` tool so durable lessons land
      # in `learned.md` (newest-first, capped, secret-redacted).
      memory.backend = "local";
      autolearn.enabled = true;
      # TUI polish: `nerd` status line matches `symbolPreset = "nerd"` above;
      # `subagentLivePreview` adds each pinned agent's current tool call under
      # its jump-list row.
      statusLine.preset = "nerd";
      # `tui.mouse` stays off. It enables inline click-to-focus on live subagent
      # cards and jump-list rows, but the capture it turns on (`?1000h`/`?1003h`)
      # makes the terminal send wheel reports to OMP, and OMP's inline handler
      # consumes every SGR report while acting only on clicks and motion — the
      # main transcript (native scrollback, there is no app-level scroll)
      # therefore never scrolls on wheel. Upstream documents the cost as "wheel
      # scroll becomes Shift+wheel while on", and stray tracking-state changes
      # from child TUIs make even that intermittent. Click-to-focus remains
      # available through the Agent Hub (Alt+A); plain wheel scrolling is worth
      # more than one-click focus, and capture also steals native selection
      # (Shift+drag while on).
      tui.mouse = false;
      display.subagentLivePreview = true;
      advisor = {
        enabled = true;
        # Quietest available: no hide-advisor knob exists (advisor cards
        # always render when notes deliver), so minimise cards instead of
        # hiding them. Review every 10th eligible update, accept at most
        # one non-blocker note per update, only blockers wake a finished
        # turn, and concerns cool down for 5 primary turns after one
        # steers. Blockers always break through.
        reviewInterval = 10;
        maxNotesPerUpdate = 1;
        continueSeverity = "blocker";
        immuneTurns = 5;
      };
    };
  };

  # Same writable-file treatment as config.yml (see mcpConfig above).
  home.activation.ompMcpConfig = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    run mkdir -p "$HOME/.omp/agent"
    run install -m 600 ${mcpConfig} "$HOME/.omp/agent/mcp.json"
  '';

  # OMP's native skill provider scans ~/.omp/agent/skills, and its scanner
  # follows directory symlinks (`isDirectory() || isSymbolicLink()`), so the
  # store links created here are discovered like real dirs. The two interview
  # skills come from the same mattpocock input Pi uses; commit-all is the
  # in-repo skill Pi also installs. browser-routing is OMP-only: it replaces
  # the disabled built-in browser with ego lite / agent-browser.
  # Keybindings live in a separate keybindings.yml (never in config.yml).
  # A plain store symlink is fine here, unlike config.yml/mcp.json: OMP only
  # reads this file, migrating legacy names in memory (write-back happens
  # solely for legacy keybindings.json or renamed actions, neither of which
  # this canonical file triggers).
  home.file = {
    ".omp/agent/themes/dark-catppuccin-blocks.json" = {
      text = builtins.toJSON userPromptTheme + "\n";
    };
    ".omp/agent/skills/grilling" = {
      source = "${inputs.mattpocock-skills}/skills/productivity/grilling";
      recursive = true;
    };
    ".omp/agent/skills/grill-me" = {
      source = "${inputs.mattpocock-skills}/skills/productivity/grill-me";
      recursive = true;
    };
    ".omp/agent/skills/commit-all" = {
      source = ./skills/commit-all;
      recursive = true;
    };
    ".omp/agent/skills/browser-routing" = {
      source = ./skills/browser-routing;
      recursive = true;
    };
    # The /tree branch-jump actions are unbound by default; Alt+[ / Alt+]
    # step between visible branches without opening the tree. (Ghostty sends
    # Option as Alt via macos-option-as-alt.)
    ".omp/agent/keybindings.yml".text = ''
      app.tree.previousBranch: Alt+[
      app.tree.nextBranch: Alt+]
    '';
  };
}
