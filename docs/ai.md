# AI Coding Agents

Home-manager configures several AI coding assistants as CLI tools. All of it
lives under `modules/home/ai/`:

```text
modules/home/ai/
├── default.nix     # imports all agents below
├── omp.nix         # OMP: package + ~/.omp/agent/config.yml (roles, advisor)
├── pi.nix          # Pi (pi-coding-agent) + its MCP + skills
├── herdr/          # Herdr terminal multiplexer
│   ├── herdr.nix   #   config.toml + plugin/extension/skill deployment
│   ├── kanban-config.toml # our herdr-kanban settings (workspace codes, models)
│   ├── pi-extensions/ #  pi-side hooks (the pane state bridge)
│   └── plugins/    #   in-repo herdr plugins; herdr-kanban is the flake input
│       ├── picker/ #   herdr-picker (generic fuzzy picker)
│       └── automations/ # herdr-automations (cron-scheduled agent runs)
├── shared.nix      # Shared rules / code-reviewer / commands across agents
├── skills/         # Nix-declared skills (commit-all, herdr-kanban, post-deploy-test)
└── skills.nix      # Skills synced from the mattpocock/skills flake input
```

Shell aliases (`modules/home/zsh.nix` / agent modules)

Ollama, the local LLM server these agents can point at, is not an agent and so
lives outside `modules/home/ai/` — it is in `modules/home/ollama.nix`, documented
under [docs/darwin.md → Ollama](darwin.md#ollama).

| Alias | Command |
|-------|---------|
| `cc` / `cca` | `claude --permission-mode=auto` / `claude agents` |
| — | `pi` (Pi) |
| — | `hermes` |
| — | `omp` (OMP) |
| `ai-selector` | Interactive picker (see [scripts/README.md](../scripts/README.md)) |

## OMP (`omp.nix`)

OMP (oh-my-pi) is managed through the official `omp` flake input, pinned in
`flake.nix` to release `v19.4.1`. Its flake exports both the package and the
Home Manager module used by `modules/home/ai/omp.nix`; the package builds from
source, so the initial build is slower than the `llm-agents` cache-backed
packages. `just update` keeps the release tag; update the URL deliberately
when choosing a newer OMP release. The official Home Manager module writes
`~/.omp/agent/config.yml` as a writable file, so OMP's runtime rewrites work
and declared values are reasserted on each switch.

`llm-agents` deliberately does not follow our nixpkgs. `cache.numtide.com`
substitutes by derivation hash, and its CI builds the remaining agent packages
against its own pinned nixpkgs. Following ours turned those packages into local
source builds. Nix adopts the transitive inputs from llm-agents' own
`flake.lock`, so `just update-input llm-agents` stays a 0-byte substitution for
those packages; the cost is a second nixpkgs in our lock. OMP no longer comes
from that pin. The brew `omp` it replaced is gone: Homebrew's `cleanup = "zap"`
removed the leftover formula at the first activation after the Nix package
landed.

The Catppuccin theme base is vendored in `omp-dark-catppuccin.json`. When the
pinned OMP source updates, compare its tokens with `FOREGROUND_KEYS` and
`BACKGROUND_KEYS` in `packages/tui/src/theme/schema.ts` from `inputs.omp` (the
19.x source replaced the standalone `theme-schema.json`); add newly required
tokens or OMP falls back to its builtin `dark` theme. The v19.4.1 flake does
not ship a standalone `dark-catppuccin.json` to recopy.

Model roles (`modelRoles`, thinking suffix after `:`):

- **`default` — `commandcode/deepseek/deepseek-v4.1-flash:high`**: normal
  interactive work. Native vision, 1M context, 66K max output; thinking level
  pins reasoning effort.
- **`smol` — `commandcode/xiaomi/mimo-v2.6-flash`**: fast/cheap utility work —
  reads, searches, titles, prewalk handoffs. Nothing reasons from its output,
  so the cheapest bulk model wins ($0.14/$0.28 per 1M, no thinking levels).
- **`slow` — `commandcode/meta/muse-ember-1.1`**: thorough reasoning where
  latency is fine (reviewer agent, hard problems). Muse Ember 1.1 scores 40.8
  (AA v5.0.2) — above Ergo, Spark, Haiku and every other non-premium model — at
  $0.07/$0.35 per 1M with a $0.002 cache read, and GOAT allows ~88.5k
  requests/month. It is cross-family from the DeepSeek default, needs no
  contributor opt-in, and the commandcode entry declares no thinking levels, so
  it takes no `:effort`. Text-only: an image-bearing slow turn falls through to
  the vision-capable DeepSeek leg.
- **`advisor` — `commandcode/z-ai/glm-5.3-flash:high`** with
  `advisor.enabled = true` plus the quietest available tuning (no hide-advisor
  knob exists — advisor cards always render when notes deliver):
  `reviewInterval = 10`, `maxNotesPerUpdate = 1`, `continueSeverity =
  "blocker"`, `immuneTurns = 5`. Passive review, deliberately cross-family from
  the DeepSeek default. Same reviewer Pi's `rpiv-advisor` points at;
  $0.15/$0.50 per 1M makes it affordable on most turns.
- **`task` — `commandcode/deepseek/deepseek-v4.1-flash:high`**: general
  subagent work; the same model as `default` so parallel workers draw on the
  largest allowance.
- **`plan` — `commandcode/meta/muse-ember-1.1`**: plan-mode architecture. 1M
  context on the same Muse Ember 1.1 as `slow` — 40.8 (AA v5.0.2) against
  Ergo's 38, on an ~88.5k requests/month allowance against Ergo's ~6.9k, at a
  fifth of Ergo's price and with a 15× cheaper cache read. Cross-family
  independence is not required of `plan` (the reviewer/security-reviewer pair
  carries it), and the large pool absorbs bursty plan sessions. No `:effort`
  (the commandcode entry declares no thinking levels); text-only, so the
  fallback chain keeps Qwen 0902 for image-bearing plans.
- **`designer` — `commandcode/claude-sonnet-5-5:medium`**: UI/UX work. The
  highest-scored model on the plan (55, AA v5.0.2) with native vision, but only
  ~$10 allowance; the fallback drops to Qwen when it runs out.
- **`commit` — `commandcode/meta/muse-ember-1.1`**: single-shot, diff-heavy
  commit messages. 40.8 (AA v5.0.2) against Haiku 5.5's 36.5, at $0.07/$0.35
  per 1M against $0.10/$0.50, cache-reading at $0.002 against $0.01, with a real
  1M window where the commandcode Haiku entry is 100k before the 5× long-context
  tier starts. No `:effort` (the commandcode entry declares no thinking levels).
- **`tiny` — `commandcode/xiaomi/mimo-v2.6-flash`**: titles, memory
  summaries, speech cleanup; cheapest output, 1M context.
- **`vision` — `commandcode/meta/muse-spark-1.3:high`**: image inspection. The
  strongest declared-vision model that keeps a whole pool to itself (37,
  $1.25/$4.25 per 1M, 1M context, AA v5.0.2); Sonnet 5.5 scores higher but its
  $10 allowance belongs to `designer`, and the role is too rare for ~2.1k
  requests/month to bind.

`task.agentModelOverrides.security-reviewer =
"commandcode/xiaomi/mimo-v2.6-pro"` puts security review on a fourth family
(30, $0.435/$0.87 per 1M, AA v5.0.2); `task.agentAdvisor` turns the advisor off
for the reviewer and security-reviewer, which are already the independent check.

Fallbacks: `retry.fallbackChains` covers every role above (`default`, `smol`,
`slow`, `advisor`, `task`, `plan`, `designer`, `commit`, `tiny`, `vision`) plus
one model-selector key for `commandcode/xiaomi/mimo-v2.6-pro` —
`agentModelOverrides.security-reviewer` names a model outside every role, and a
model-selector key matches whenever that model is active, whatever role started
the turn. The first two legs of every chain are `commandcode` selectors,
cross-family where it matters (DeepSeek ↔ Muse ↔ GLM ↔ Qwen), so they cover a
**model-level** pool running out — the GOAT plan meters each model separately —
but not a plan-wide 5h/weekly credit wall, which fails every `commandcode`
selector at once.

The chains end on OpenCode Zen's free tier: two `*-free` legs per role, $0 per
1M. Measured on 2026-11-18 after refreshing the key, that tier does not serve on
demand: every call answers `429 FreeUsageLimitError` with `retry-after` ≈ 85
minutes (account-wide — a new key does not reset it), and the calls that do
succeed land on a rotated OpenCode Go credential, i.e. the cancelled plan's keys,
valid only until that period ends. Treat the legs as best-effort: free, serving
when the window happens to be open, fast-failing otherwise. The free catalog is
volatile too (46 entries fell to 11 in a day), so a selector can start answering
`Model … not found` with no config change — re-check every `opencode-zen/*` leg
against `omp models --json`. Model choice is conservative where the choice is
real: the free DeepSeek entry mirrors the commandcode default's family, and
`hy4-flash-free` and `nemotron-3.5-super-vl-free` keep a 1M window (the DeepSeek
entry is 200k); every vision leg is one of the image-capable free entries
(`hy4-flash-free`, `nemotron-3.5-super-vl-free`). Contributor endpoints, paid or
free, are excluded: no role opts into data use, so neither does the fallback.

Prerequisite: `opencode-zen` is an API-key provider, so `omp login opencode-zen`
(opens <https://opencode.ai/auth>) is how the key is stored. That is also why
`retry.usageAwareFallback` stays off: the path excludes plain API keys, and these
legs only ever fire on a provider error.

Not encoded: GitHub Copilot (declined), OpenCode Go (plan cancelled; it answers
only until the current period ends), OpenRouter (pay-per-token, balance too
small for a long request), and local Ollama (a 9B ternary build that produced no
output within three minutes).

No contributor endpoint is used now: `slow` moved from
`muse-spark-1.3-contributor` to standard-endpoint Muse Ember 1.1, so every role
and every chain leg is a standard endpoint and training-data exposure is opt-in
only for a role that deliberately chooses it (none currently do). `slow`,
`plan` and `commit` share Ember's ~88.5k-request/month pool; when it walls,
their chains diverge at the first leg instead of stacking on one model. Designer
matches `:medium` effort on Qwen 3.8 Max then falls back to DeepSeek; task falls
back to the fast DeepSeek SKU then GLM;
`smol`/`tiny`/`commit` fallbacks pin `:low` effort to stay cheap. GLM-5.3-Flash
fan-in (advisor primary, plus a fallback leg of default/plan/slow/task/vision)
is deliberate: cheap, ~59k req/mo, the deepest pool after DeepSeek. Muse Spark
1.3 standard (~2.1k req/mo) is the `vision` primary and the last leg of default
and advisor.

Retry behaviour: `retry.rateLimitWalksChain = true` walks a chain on the first
rate-limit error instead of retrying the walled model through `retry.maxRetries`
(10 doublings from 500ms — minutes of stalling on a wall that cannot move inside
the turn), so a spent per-model pool reaches the cross-family leg immediately.
A provider-wide wall now walks to the Zen free legs instead of ending the turn
outright — subject to that ~85-minute rate limit, so it can still end the turn.

Memory: `memory.backend = "local"` builds project-scoped summaries/lessons
from persisted sessions, injected as a Memory Guidance block at startup
(readable via `read` at `memory://root`, `memory://root/MEMORY.md`,
`memory://root/learned.md`). `autolearn.enabled = true` adds the `learn` tool
so durable lessons land in `learned.md`.

Display: `hideThinkingBlock = true` hides reasoning;
`display.toolActivity = "hidden"` (formerly the boolean
`display.hideToolActivity`) keeps tool calls/results (including
`web_search` output) out of the transcript. There is no per-tool "hide
web_search results" knob — `web_search.enabled = false` removes the tool
entirely. `theme.dark = "dark-catppuccin-blocks"` is a derived catppuccin
theme (built from the flake input's `dark-catppuccin.json`) whose only change
is `userMessageBg = surface0`: OMP fills your prompt with that background and
has no border option, and the stock `mantle` is nearly the same shade as the
page. `statusLine.preset = "nerd"` matches `symbolPreset`; `display.subagentLivePreview = true`
shows each pinned agent's current tool call under its jump-list row.
`tui.mouse` is deliberately `false`: enabling it captures the mouse for
click-to-focus on live subagent cards, which also routes wheel reports to OMP
(whose inline handler ignores them) so the transcript stops scrolling on the
wheel and native selection needs Shift+drag. The Agent Hub (Alt+A) focuses
subagents by keyboard instead.

Skills, keybindings, and MCP: `~/.omp/agent/skills/grilling`, `grill-me`
(same `mattpocock-skills` input Pi uses), the in-repo `commit-all` and
`browser-routing` are linked under `~/.omp/agent/skills` (OMP's scanner
follows the store symlinks). `~/.omp/agent/keybindings.yml` binds the unbound
`/tree` branch-jump actions to `Alt+[` / `Alt+]`. `context7` and `grep-mcp` are
installed as `~/.omp/agent/mcp.json` by activation — a writable file, because
`/mcp` rewrites enable lists there. The repo-local `.omp/mcp.json` adds the
`nixos` server (via `uvx mcp-nixos`), mirroring Pi's `.pi/mcp.json`.
OMP has no per-server description field, so the Pi `description` keys are
omitted and the server name plus its own instructions are what it shows.

Browser: `browser.enabled = false` removes OMP's built-in `browser` eval
prelude (Puppeteer, cmux/Tern surfaces, relay, CDP). Web work goes through the
`browser-routing` skill instead: ego lite (`ego-browser`, headed, the user's
real profile and sessions) whenever a UI, a login, or a visual check is
needed; `agent-browser` (headless CLI) for public pages, bulk crawls, PDFs,
and CI. Setting the prelude off also stops OMP filtering browser MCP servers
out of discovery, which it does while the built-in browser is callable.

`agent-browser` is the prebuilt package from `llm-agents`
(`packages.<system>.agent-browser`, 0.41.1 at the current lock) added in
`modules/home/ai/default.nix`, so it substitutes from `cache.numtide.com` like
Claude Code and Herdr and its version moves with
`just update-input llm-agents` — no version string in this repo. Do not also
`npm install -g` it: `~/.npm-global/bin` is prepended to PATH in base.nix and
would shadow the profile copy. ego lite is installed by its own DMG installer
and is not managed here.

Approvals: `tools.approvalMode = "always-ask"` (read-tier tools only are
auto-approved) with per-tool overrides that allow `bash`, `edit`, `write` and
`ast_edit`; `eval` and `task` still prompt.

Onboarding: `startup.setupWizard = false`. OMP gates its setup wizard on a
`setupVersion` key that it writes into `config.yml` itself once the wizard
finishes — a key the declarative file does not contain, so each switch resets
the stored version to 0 and the next launch replays the wizard. Since every
choice the scenes ask for (model roles, glyphs, composer, theme) is declared
here, the startup wizard is off; run `omp setup` to force it on demand.

## Shared configuration (`shared.nix`)

Defines cross-agent building blocks reused by Claude Code:

- **Rules** — `code-quality` and `best-practices` (loaded into each agent's
  context/instructions).
- **`code-reviewer` agent** — a senior-code-reviewer persona for Claude Code,
  pinned to `claude-sonnet-5-5` (see the subagent model routing below).
- **`changelog` / `commit` commands** — conventional-commits style helpers.

Edit these once in `shared.nix` to change all agents that use them.

## Skills (`skills.nix`)

A curated set of agent skills is sourced from the **`mattpocock/skills`** flake
input so they stay in sync with upstream. The list currently includes
`productivity/grilling`, `productivity/grill-me`, and `engineering/tdd`.

- **Pi** gets them under `~/.pi/agent/skills/` (auto-discovered at startup).
- **Claude Code** gets the whole skill directory (including supporting files
  like `tdd`'s tests) via `programs.claude-code.skills`.

Add a skill by appending its `skills/<path>` to `commonSkills` in `skills.nix`.

- Pi-only skill: `commit-all` (a Nix-declared skill, not from upstream) is
  installed via `home.file` in `pi.nix`. It stages an explicit, filtered path
  list rather than `git add -A`, so scratch files and unrelated pending work
  stay out of the commit.
- Pi-only skill: `post-deploy-test` (`modules/home/ai/skills/post-deploy-test/`)
  — deterministic post-deploy checks for the NixOS hosts (HA logs, HA container,
  Caddy, Beszel). It lived under `.opencode/skills/` for the OpenCode CLI and
  moved here when that CLI was dropped; the scripts resolve their own directory,
  so they still run from anywhere. Pi gets it via `home.file` in `pi.nix`.
- Local skill for both: `herdr-kanban`
  (`modules/home/ai/skills/herdr-kanban/`) is the board's judgement layer for
  agents the board did not dispatch. Pi gets it via `home.file` in `pi.nix`,
  Claude Code via `programs.claude-code.skills` in `claude.nix` — see the
  [board manual](https://github.com/adace123/herdr-kanban/blob/main/docs/kanban.md).
- Upstream skill for both: `herdr` is never stored in this repo. It is derived
  from the pinned `herdr` binary (`herdr --skill`, the release-matched copy of
  `skills/herdr/SKILL.md`) by `modules/home/ai/herdr/herdr.nix`, so the skill
  cannot drift from the CLI that serves the pane the agent runs in. Pi gets it
  at `~/.pi/agent/skills/herdr`, Claude Code via
  `programs.claude-code.skills` — see
  [herdr.dev/docs/agent-skill](https://herdr.dev/docs/agent-skill/). A copy
  installed earlier with `npx skills add -g` lives outside Nix; delete
  `~/.agents/skills/herdr` so nothing keeps reading that one.

## Claude Code (`claude.nix`)

- Packages: `claude-code` (+ `ccstatusline`, `ccusage`).
- Defaults: `claude-opus-5-5`, `dark` theme, `auto` permission mode.
- **Subagent model routing** — the main loop and the built-in `Plan` agent stay
  on Opus. `Explore` is overridden to `claude-haiku-5-5` (read-only search;
  20x cheaper than Sonnet 5.5 for prompts up to 100K tokens, and Anthropic's own
  recommendation for subagent-shaped work). Every other subagent without a model
  of its own — including the built-in `general-purpose` agent — defaults to
  `claude-sonnet-5-5` via `CLAUDE_CODE_SUBAGENT_MODEL`. `code-reviewer` pins
  `claude-sonnet-5-5` in its own frontmatter, since frontmatter outranks that
  variable. `CLAUDE_CODE_SUBAGENT_MODEL_FORCE` is deliberately unset: it would
  flatten every subagent onto one model with no way to exempt an agent.
  `CLAUDE_CODE_SUBAGENT_MODEL` alone does not reach the built-in Explore/Plan
  agents, which is why `Explore` needs its own override. The pinned model IDs
  require `claude-code` ≥ 2.1.293 (Haiku 5.5; Opus 5.5 needs 2.1.280 and Sonnet
  5.5 needs 2.1.284), so keep the `llm-agents` input current.
- **Status line** — running directory + git branch + `ccusage` usage.
- **MCP:** `context7` (HTTP), registered at user scope by an activation step
  (`claude mcp add --scope user`, skipped when `claude mcp get` already finds it).
- **Permissions** — whitelists common read/git commands, asks on writes/pushes.
- **PostToolUse hook** — auto-formats edited files by extension (`nix fmt`,
  `ruff format`, `dprint`/`prettier`, `markdownlint`, `yamlfmt`).
- **Git worktree rule** — Claude-only rule (defined in `claude.nix`, not
  `shared.nix`): implement features/fixes in a dedicated worktree under
  `<repo>/.claude/worktrees/<type>+<slug>` (overriding repo docs that say
  `../<repo>-<slug>`), never commit directly on the default branch.
  `.claude/worktrees/` is in the global git ignore (`git.nix`).
- **Worktree cleanup** (`worktree-gc.nix`, `git-worktree-gc.sh`) — a daily
  launchd job (10:00, `~/Library/Logs/git-worktree-gc.log`) sweeps every repo
  directly under `~/Projects/work` and `~/Projects/personal`. It removes a
  linked worktree, and deletes its branch, when the branch is merged into
  origin's default branch or its upstream is gone, the tree is clean, and HEAD
  has not moved for 24 h (`GRACE_HOURS`). Worktrees outside those roots
  (`~/.herdr/worktrees`, `/tmp`), locked or detached ones, and ones with
  changes are kept. It never fetches; `fetch.prune = true` in `git.nix` keeps
  `[gone]` current. Preview with `git-worktree-gc --dry-run`.
- **No `Read(*)` allow** — auto mode covers reads; the `deny` list still blocks
  the sops identities and rendered API keys.
- Config is Nix-managed at `~/.claude/settings.json` (`force = true`).

## Pi — `pi-coding-agent` (`pi.nix`)

Pi is a Rust-based conversational coding agent.

- Default provider `opencode-go` / model `deepseek-v4-flash`, thinking `high`.
- **Package** — the `pi` flake input is upstream's own flake, pinned in
  `flake.nix` to revision `f9daca3`. It uses upstream `nix/package.nix`;
  upstream `main` currently has a missing npm integrity hash for
  `@earendil-works/pi-schema`, which nixpkgs' `importNpmLock` rejects. Keep the
  pin until upstream fixes that lock entry; then update the URL in `flake.nix`
  deliberately. `llm-agents` no longer provides Pi (it still provides Claude
  Code and Herdr). The `programs.pi-coding-agent` module comes from
  home-manager.
- Ships many Pi packages/extensions (subagents, context-mode, todo, web-access,
  powerline footer, fff, background-tasks, etc.). Every `npm:` source is
  **version-pinned** in `pi.nix`; the two `git:` sources cannot be pinned by rev
  (pi clones the URL and has no ref syntax), so they follow their default branch
  and only move on an explicit `pi-update`. Nothing updates at activation.
- **`pi-background-tasks`** adds background shell jobs (`bg_run` / `/bg`), an
  inspect-only child Pi agent (`bg_delegate`), the fixed-purpose Fusion
  workflows, and a footer dock (default **Shift↓**). It also applies Claude Code
  OAuth attribution, cache policy and exact-match prompt sanitization to
  Anthropic routes by default — worth knowing here, since Anthropic subscription
  traffic goes through those same routes.
- **`@commandcode/pi-commandcode-provider`** — the official Command Code
  provider. It adds every model on the Command Code plan as
  `command-code/<model>`, read live from the Provider API at startup, so new
  models need no update. Store the key once with `/login command-code` (it lands
  in `~/.pi/agent/auth.json`) or export `CMD_API_KEY`. Claude Haiku rejects
  requests with thinking on, so pick `command-code/claude-haiku-5-5:off`.
- **`~/.pi/agent/npm/.npmrc`** — pins `prefer-offline=false` for pi's own
  extension installs (`npm install --prefix ~/.pi/agent/npm`, where npm reads it
  as the project config), so `pi update --extensions` revalidates registry
  metadata even if `prefer-offline` is re-added user-wide. Why it matters: npm
  maps `prefer-offline=true` to HTTP cache mode `force-cache`, which serves
  cached metadata of any age, and the registry caches the full and compressed
  packuments separately (`vary: accept`) — so a stale full copy can advertise a
  `latest` version it does not contain and npm aborts with
  `ETARGET No matching version found for <pkg>@<version>`.
- **Extension updates** — `pi update --extensions` is **manual** (`pi-update`
  sets `NPM_CONFIG_PREFER_OFFLINE=false`). It used to run at every activation,
  which meant an unattended switch installed whatever the registry or a git
  default branch served at that moment, as code that runs inside agent sessions;
  that hook is gone and the npm sources are pinned. To diagnose a stale-cache
  recurrence, `just npm-cache-check` flags the precondition offline, and
  `npm cache verify` clears it (details in `scripts/README.md`).
- **`~/.pi/agent/mcp.json`** — `context7` + `grep-mcp`, written by `home.file`
  and read by Pi's **built-in** MCP client. Project-scoped servers live in the
  tracked `.pi/mcp.json` at the repo root (`nixos` via `uvx mcp-nixos`), so that
  file is the one to edit for repo-local MCP. The `pi-mcp-adapter` extension and
  its separate `mcp-adapter.json`/`settings`-JSON format are gone; native tools
  surface as `mcp__<server>__<tool>`, and `/mcp` manages connections at runtime.
- **`~/.pi/agent/skills/`** — global auto-discovered skill location; populated
  with the shared skills plus the `commit-all` and `herdr-kanban` skills.
- **`~/.pi/agent/extensions/opencode-session.ts`** — `pi-extensions/opencode-session.ts`
  via `home.file`; see [OpenCode session headers](#opencode-session-headers-pi-extensions).
- **`~/.config/pi/web-search.json`** — TinyFish search config rendered at
  activation from the `tinyfish-api-key` SOPS secret. Note the path: because
  this machine sets `XDG_CONFIG_HOME`, the runtime reads `~/.config/pi/`, not
  `~/.pi/`.
- **Unattended repair** — `scripts/omp-fix.sh` hands a failed build or activation
  log to `omp`: interactive TUI with a terminal (`just switch`, so the repair
  streams live), and a **read-only** diagnosis headless (`--diagnose`, the daily
  auto-update agent) that gets `read,glob,grep,find` only — no edits, no
  commands, no fetching. Both are normal omp sessions, saved under
  `~/.omp/agent/sessions` and reopenable with `omp -r`. The interactive repair
  is left uncommitted for review, and `OMP_FIX=0` disables it. See
  [docs/deployment.md](deployment.md#when-a-switch-fails).

### OpenCode session headers (`pi-extensions/`)

OpenCode Go/Zen answer `400 MissingSessionID` to a request that does not carry
`x-opencode-session` — the id routes the conversation and keeps its prompt cache
warm ([opencode.ai/docs/go](https://opencode.ai/docs/go/#where-can-i-use-it)).
Pi sends it on its own requests: the agent loop passes its session id to the
model runtime, whose `transformHeaders` adds `x-opencode-session` /
`x-opencode-client`. That merge lives in the coding agent's stream wrapper, so
it covers only Pi's main request path.

An extension that runs a model **itself** — the shape needed to call a model
inside a tool call — goes through `ModelRuntime.completeSimple`, which applies
the provider's configured headers but never Pi's per-session ones. With an
`opencode-go` reviewer, `@juicesharp/rpiv-advisor` (2.10.1, latest) therefore
fails with `400 MissingSessionID` while the executor model works fine.
`modules/home/ai/pi-extensions/opencode-session.ts` closes the gap: on
`session_start` it registers `x-opencode-session` as a **provider header**
(`pi.registerProvider()` with headers and no `models` preserves the provider's
models and auth, and those headers are resolved into every request's auth
headers on *both* paths). The value is the session's own id — the same
`sessionManager.getSessionId()` Pi passes to its wrapper — so Pi's own traffic is
unchanged and extension side-calls start working. Providers outside OpenCode are
left alone.

Extensions load at Pi startup: restart Pi (or `/reload`) after a switch.
Verified in print mode — without the extension the advisor returns
`400 MissingSessionID`; with it, a real GLM-5.3-Flash answer (checked both loaded
with `-e` and auto-discovered from an `extensions/` directory).

## Hermes (`hermes.nix`)

- **Package** — the `hermes-agent` flake input is pinned in `flake.nix` to
  revision `44ec783`, the last one packaged with npm. Upstream switched its JS
  workspaces to pnpm on 2026-11-05 and pins a single `fetchPnpmDeps` hash in
  `nix/pnpm-deps-hash`, generated on Linux; on aarch64-darwin pnpm installs a
  different store (platform-specific optional dependencies), so every later
  revision fails its fixed-output build with
  `hash mismatch in hermes-agent-pnpm-deps`. Upstream's `nix.yml` builds only
  on ubuntu, so its CI does not catch this. Unpin deliberately once upstream
  ships a per-platform hash or its CI covers darwin.
- `config.yaml` (`~/.hermes/config.yaml`) and `.env` are **Nix-managed** — do
  **not** run `hermes config set KEY VAL` (the atomic-replace will fail on a
  store symlink).
- Default model `deepseek-v4-flash` via the `opencode-go` provider; holographic
  memory provider; manual approvals.
- Secrets (`opencode-api-key`, `opencode-zen-api-key`) injected into
  `~/.hermes/.env` from SOPS.

## Herdr (`herdr/herdr.nix`)

[Herdr](https://github.com/nikki93/herdr) is a terminal multiplexer that hosts
agents. `config.toml` is Nix-managed with a Catppuccin theme, pane/workspace
keybindings, prefixed popup commands (lazygit, a Pi `commit-all` popup), and the
kanban board on **`prefix+k`** plus quick capture on **`ctrl+shift+k`** (see
[Herdr Kanban plugin](#herdr-kanban-plugin)).

### `config.toml` ownership and plugin-rewritten blocks

`xdg.configFile."herdr/config.toml"` makes `~/.config/herdr/config.toml` a
**read-only symlink into the Nix store**. Herdr itself is fine with that, but a
plugin that *rewrites* the file (herdr-radar, herdr-tsk, herdr-picker settings)
writes a temp file and renames it into place, which **replaces the symlink with
a real file**. Two consequences:

- The next `just switch` finds a real file where it expects its symlink, backs
  it up to `config.toml.bak` and restores the symlink — so everything the
  plugin wrote (including its managed blocks) is silently dropped, and only the
  keys in `herdr.nix` survive. Put anything you want to keep across a switch
  into `herdr.nix`, not the live file.
- Removing such a plugin without unwinding its config leaves **orphaned
  managed blocks** behind. Fenced `# >>> <plugin> … block` regions written by
  herdr-radar are the known case: they redefine `[ui.sidebar.agents]` /
  `[ui.sidebar.spaces]` rows using only plugin-supplied `$`-tokens (e.g.
  `$title_working`, `$space_label`). Herdr drops tokens whose metadata is never
  reported, and drops a row when none of its tokens have a value — so once the
  plugin stops reporting, Spaces and Agents render with **no titles at all**.

  Uninstall in the plugin's documented order (`herdr plugin action invoke
  hhdebb.herdr-radar.unconfigure` *before* `herdr plugin uninstall …`) so the
  blocks and tokens are cleared. To recover after the fact, delete the fenced
  blocks from `~/.config/herdr/config.toml` (or reinstall the plugin) and run
  `herdr server reload-config`; without those tables Herdr falls back to its
  built-in rows, which use `state_icon` / `workspace` / `agent` and always
  render. Herdr-radar also adds a `[ui] tab_bar_right` command that reads
  `~/.local/state/herdr/plugins/hhdebb.herdr-radar/tabbar.txt` every few
  seconds — that entry keeps failing in `herdr-server.log` until the block is
  removed.

### Herdr Picker plugin

A `.sh` herdr plugin (`modules/home/ai/herdr/plugins/picker/`) — a generic
fuzzy picker over eight categories, bound to **`ctrl+C`**
(`type = "plugin_action"`, action `herdr-picker.launch`):

- **spaces** — focus a herdr workspace
- **sessions** — attach to a named herdr session
- **tabs** — focus a herdr tab
- **worktrees** — open/focus a git worktree (scoped to the current repo)
- **files** — open a project file with `$EDITOR`
- **commands** — run a custom command
- **agents** — show agent cwd/status/workspace, then focus the agent
- **automations** — list scheduled automations (cron, workspace, agent, last
  run); selecting one fires it now (manual trigger)

No argument = **menu** (pick a category, then an item); pass a category to jump
straight in. The picker opens as a **small centred popup**
(`placement = "popup"`) and everything **runs scoped to the current directory**
(captured from `HERDR_PLUGIN_CONTEXT_JSON`). The `tv` picker includes a preview
pane showing the selected label, source, and launch action; in **files** mode it
previews the actual file contents instead (`bat` with line numbers when
available, plain `cat` otherwise). The `fzf` fallback gains the same file
preview in files mode.

**Configuring the popup size** — the size is repo-managed in
`modules/home/ai/herdr/plugins/picker/config.toml`, copied to the plugin's config
dir on every activation (real, editable file):

```toml
[ui]
width = "70%"         # terminal cells (integer) or a percentage like "80%"
height = "70%"
close_on_exit = true   # false keeps the popup open until Enter
```

A command entry may override the default for itself:

```toml
[[keys.command]]
command = "just switch"
description = "build + activate darwin config"
close_on_exit = false
```

Commands come from two sources (project commands listed first):

- **Global** — `[[keys.command]]` entries in `config.toml` (the plugin's own
  keybinding is skipped).
- **Project** — a project-local `<repo>/.herdr-picker.toml` using the same
  format, discovered at the repo root (nearest git repo):

  ```toml
  [[keys.command]]
  command = "just check"
  description = "run checks"
  ```

The other categories are reachable as plugin actions too (`herdr-picker.spaces`,
`herdr-picker.sessions`, `herdr-picker.tabs`, `herdr-picker.worktrees`,
`herdr-picker.files`, `herdr-picker.commands`, `herdr-picker.agents`,
`herdr-picker.automations`), so you
can bind or trigger them directly.

Registration is handled automatically: a `home.activation` block copies the two
plugin files into a stable directory (`~/.config/herdr/plugins-managed/picker/`)
and runs `herdr plugin link` there if the plugin isn't already registered. A
plain `just switch` is all that's needed — no manual `herdr plugin link`.

(The copy-to-a-stable-dir step matters: `herdr plugin link` canonicalises the
linked path, so pointing it at a store symlink would go stale on every rebuild.)

### Herdr Automations plugin

A `.sh` herdr plugin (`modules/home/ai/herdr/plugins/automations/`),
inspired by [herdr-shepherd](https://github.com/mikedclarke/herdr-shepherd):
run coding agents on a cron schedule. Each automation specifies a **cron
schedule**, **workspace**, **agent**, and **command** in a `[[automation]]`
block in its repo's `.herdr-automations.toml` (the legacy global dir
`~/.config/herdr/plugins/config/herdr-automations/automations/*.toml` still
works as a fallback; names must be unique across all sources):

```toml
[[automation]]
name = "morning-digest"
description = "Weekday tech-news briefing"  # optional: shown in list/picker/notifications
cron = "15 6 * * 1-5"          # 5-field cron (or @hourly/@daily/@weekly/@monthly/@yearly)
workspace = "ops"              # herdr workspace label (created if missing)
agent = "claude"               # herdr agent kind (claude | codex | pi | opencode | ...)
model = "sonnet"               # optional: --model for kinds that accept it
agent_args = ["--verbose"]     # optional: verbatim extra flags for the agent
command = "Prepare the morning digest per DIGEST.md."
directory = "~/projects/ops"   # optional cwd when creating the workspace
enabled = true                 # optional, default true (omitted = live)
auto_close = true              # optional: close the workspace when the run ends
watch_minutes = 240           # optional: stop watching after N minutes (default 240)
```

A daemon spawned by the plugin's `[[startup]]` hook ticks once a minute over
every repo in its registry (`automations.sh repos add <path>`; the wizard
registers automatically) plus the global fallback dir, and fires due
automations as visible herdr workspaces (resolve-or-create the
workspace, start the agent in a pane, submit the command), then leaves the
session open for review. Semantics mirror shepherd's: edits to the TOML files
apply within a minute with no restart, missed schedules are dropped (no
backfill after sleep/downtime), an automation never fires twice in the same
minute, and a manual run refuses while a scheduled run is still active.
A background watcher follows each scheduled run: one notification if the
agent blocks on input, `completed` / `attention` / `cancelled` recorded to
history (`auto_close` tidies the workspace on completion, `watch_minutes`
bounds the watch), and pre-start failures (herdr unreachable, prompt
rejected) retry on later ticks up to 3 attempts within 10 minutes.
A broken entry disables only itself (other blocks in the same file keep running)
and shows its error in listings. Each
run's pane gets `HERDR_AUTOMATION=<name>` and `HERDR_TRIGGER=<schedule|manual>`
in its environment.

```bash
# from inside herdr (the daemon needs herdr's socket env)
automations.sh daemon --detach  # start the scheduler (the startup hook does this)
automations.sh list             # table: name, schedule, enabled, last + next run
automations.sh status           # daemon liveness + the list
automations.sh run <name>       # fire now (manual trigger)
automations.sh open <name>      # focus the workspace of the last run
automations.sh history [name]   # newest-first run history
automations.sh show <name>      # details + run/enable/open actions
automations.sh board [--once]   # live htop-style table (static with --once)
automations.sh repos [add|remove <path>]  # repo registry
automations.sh enable <name> | automations.sh disable <name>
```

(The CLI lives at `~/.config/herdr/plugins-managed/automations/automations.sh`
after `just switch`.)

All automations are visible in the picker (`ctrl+C` → **Automations**, or the
`herdr-picker.automations` action), which shows each entry's description, cron, workspace,
agent, and last run. The list leads with a **+ board** row (live htop-style
table: vim navigation, run/enable/open keys, auto-refresh) followed by
**+ new automation…**, then one row per automation — selecting one opens a
details view (schedule, next run, history) with run/enable/open actions.
**+ new automation…** opens a guided creation wizard (schedule presets,
workspace/agent pickers, validation with the daemon's own parser) that appends
to the current repo's `.herdr-automations.toml` (registering the repo and
migrating any global automations in on first save), enabled from the start.
Same wizard via `automations.sh new`.
First run seeds a disabled
`example-cron.toml`; automation files are user data and are never overwritten
by later `just switch` runs.

### Pi pane state (`pi-extensions/`)

herdr's pi integration (`~/.pi/agent/extensions/herdr-agent-state.ts`, written
by `herdr integration install pi` and **herdr-managed — do not edit it**) reports
whether a turn is *running*, and that is all herdr's sidebar, `agent list` and
the kanban board know. Pi's `ask_user_question` runs **inside** a turn, so a pane
sitting on a questionnaire kept reporting `working`: the board's card stayed in
**In Progress** and the spinner never stopped, even though the agent was stopped
waiting on you.

`modules/home/ai/herdr/pi-extensions/herdr-ask-blocked.ts` is a **sibling**
extension — `home.file` → `~/.pi/agent/extensions/`, the place herdr's own file
header points extra hooks at — that translates
`@juicesharp/rpiv-ask-user-question`'s `rpiv:ask-user:blocked` event onto the
`herdr:blocked` channel the integration already consumes (the same channel
pi-subagents uses to report a run that needs attention). It raises at most once
per lower, labels the state with the question being asked, and clears on
`agent_settled` as a safety net, so the integration's count cannot stick.

So a waiting pane reads **Blocked** while the questionnaire is open and
**Working** again the instant you answer — which is exactly the transition the
board's Blocked ⇄ In Progress reconciliation watches for. Extensions load at Pi
startup: restart Pi (or `/reload` for an auto-discovered file) after a switch.

### Herdr Kanban plugin

The board lives in its own repo —
[adace123/herdr-kanban](https://github.com/adace123/herdr-kanban) — pinned here
as the `herdr-kanban` flake input and enabled as `programs.herdr-kanban` in
`herdr.nix`. That repo owns the Python TUI, its Nix packaging, and the
deployment (the plugin directory, the config copy, `herdr plugin link`,
restarting the reconciler). This repo keeps the keybindings, the pi-side bridge
below, and `kanban-config.toml` with our workspace codes and model names.

A board for agent work: every card carries the workspace it belongs to, the
agent that should do it, and that agent's live state. Press `s` on a card and
the board opens a tab in that workspace, starts the agent there, and hands it
the task; found work becomes a linked card instead of a lost sentence in chat.

**It has its own manual:
[herdr-kanban/docs/kanban.md](https://github.com/adace123/herdr-kanban/blob/main/docs/kanban.md).**
The shortcuts worth knowing from here:

- `prefix+k` — the board, as an overlay over the current pane
- `ctrl+shift+k` — capture a task in a popup; `^n` on that form saves **and**
  sends it in one keystroke
- `s` — send the selected card, `!` — show only the cards whose agents are
  waiting on an answer

## Herdr mobile (dathomir)

The official [Herdr mobile app](https://herdr.dev/mobile/) drives agents through
**herdr-core** over SSH — no bridge, no vhost, no pairing. That host-side setup
is not home-manager: it runs on `dathomir`, the machine whose core owns the
agents, in [`modules/nixos/herdr-core.nix`](../modules/nixos/herdr-core.nix) —
the core, Claude Code and omp (prebuilt llm-agents omp; the source-built
`omp-native` OOMs the 2 OCPU guest), plus linger and a `systemd --user` oneshot
that keeps the core running across logouts.

The phone connects as the **same Unix user** as the core (`nixos`), through
Tailscale SSH, which the tailnet policy puts in check mode. Agents started there
work on dathomir's checkouts; the app moves no files, so code travels over git
(or `rsync`). See
[docs/dathomir.md → Herdr core](dathomir.md#herdr-core-agents-on-your-phone-over-ssh).

## Adding / changing agents

1. Add/replace a module under `modules/home/ai/` and list it in `default.nix`.
2. Keep secrets out of the repo — reference SOPS placeholders
   (`config.sops.placeholder.<name>`) and declare the secret in `secrets.yaml`.
3. Any shared persona/rule change belongs in `shared.nix`.
4. Rebuild with `just switch`.

See [docs/darwin.md](darwin.md) for the shell/environment these agents run in.
