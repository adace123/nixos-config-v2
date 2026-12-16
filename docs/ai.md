# AI Coding Agents

Home-manager configures several AI coding assistants as CLI tools. All of it
lives under `modules/home/ai/`:

```text
modules/home/ai/
├── default.nix     # imports all agents below
├── omp.nix         # OMP: package + ~/.omp/agent/config.yml (roles, advisor)
├── pi.nix          # Pi (pi-coding-agent) + its MCP + skills
├── shared.nix      # Shared rules / code-reviewer / commands across agents
├── t3code.nix      # T3 Code: settings for the Homebrew-cask desktop app
├── skills/         # Nix-declared skills (commit-all, post-deploy-test)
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
Claude Code and `ccusage` and its version moves with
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
- **Permissions** — whitelists common read/git commands, asks on writes/pushes,
  and `permissions.deny` blocks the sops identities, the rendered API keys, every
  `*/.env*` file, SSH material, the 1Password data directories, and the agent
  credential and transcript stores. `op read`/`op inject`, `sops -d` and
  `security find-*-password` are denied too; `op run` is not, because it is how a
  secret reaches the process that needs it without entering the transcript. See
  [Secret guardrails for agents](#secret-guardrails-for-agents).
- **PreToolUse hook** (`secret-guard.sh`) — the deterministic half of that policy:
  it sees the actual tool input and exits 2 to block. A deny glob cannot express
  "a `.env` in any directory" and fails silently when it does not match.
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
  (`~/.t3/worktrees`, `~/.ao/data/worktrees`, `/tmp`), locked or detached ones,
  and ones with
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
  Code). The `programs.pi-coding-agent` module comes from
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
  with the shared skills plus the `commit-all` skill.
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

### Secret guard (`pi-extensions/`)

`modules/home/ai/pi-extensions/secret-guard.ts` gives Pi the path deny-list it
does not have. Pi exposes only `--tools` / `--exclude-tools`, which cannot say
"not this path", and its own
[`docs/security.md`](https://pi.dev/docs/latest/security) says plainly that Pi
"does not ask for approval before every tool call" and that only an OS-level
sandbox is a real boundary. The `tool_call` extension hook can block one, so
this file carries the same patterns as Claude's `permissions.deny` and
`secret-guard.sh`. Blocking is unconditional: no "allow once" prompt, because a
secret is either readable by an agent or it is not, and a dialog only trains the
habit of approving.

## Secret guardrails for agents

The agents on this machine can read, write and run anything this user can. That
is the exposure that matters: a `.env` read by an agent is a credential leaving
the machine through whatever provider the session is talking to, and no
review-the-transcript habit catches it in time.

**One policy, three enforcement points.** Keep them in sync when a new secret
location appears:

| Where | File | How it blocks |
| --- | --- | --- |
| Claude Code, declarative | `claude.nix` `permissions.deny` | Pattern list Claude applies before the tool runs |
| Claude Code, deterministic | `modules/home/ai/secret-guard.sh` | `PreToolUse` hook, exit 2 |
| Pi | `pi-extensions/secret-guard.ts` | `tool_call` extension hook, `{ block: true }` |

**Blocked:** `*.env` / `*.env.*` at any depth, `~/.config/sops/**` (including
`admin-keys.txt`, which decrypts every host and the CI secrets), `~/.ssh/**`,
`~/.config/1Password/**` and the 1Password Group Container,
`~/Library/Keychains/**`, `~/.pi/agent/{auth,mcp-auth}.json` and their `.bak-*`
copies, `~/.pi/agent/sessions/**`, `~/.claude.json`,
`~/.claude/.credentials.json`, `~/.config/pi/web-search.json`.

**Also blocked in a command or script:** `op read` / `op inject` / `op item get`
/ `op document get`, `sops -d`, `security find-generic-password` and friends,
`curl … \| sh`, and unpinned `npx` / `bunx` / `uvx` / `pnpm dlx`.

**Deliberately allowed:** `.envrc`, `.env.example`, `.env.sample` and `.env.tpl`
(references, not secrets), `op run` and `op signin` (the sanctioned way to inject),
and a bare `.env` *mention* that is not a read — `echo .env >> .gitignore` and
`grep .env .gitignore` stay usable, which is why the path rules and the
command-text rules are separate lists.

**This is a speed bump, not a boundary.** An agent that wants the bytes can
obfuscate a path (`cat .e''nv`) and get them. The controls that actually hold are
keeping secrets out of the agent's reach: SOPS-encrypted secrets rendered at
activation, SSH keys behind the 1Password agent, no plaintext in the tree. Treat
the guards as the thing that stops the accident, not the thing that stops an
attacker.

### Where the secrets still are

Known gaps as of the guard landing — a `.env`-shaped hole the guards now cover
for agents but do not remove from disk:

- `.env` files in most project checkouts under `~/Projects`, holding database
  passwords and service tokens. The template shape that replaces them is a
  `.env.tpl` of `op://` references injected at runtime with `op run`.
- `~/Projects/personal/nixos-config-v2/.env` no longer holds a 1Password
  service-account token; it was removed because nothing reads it and because it
  overrode the interactive session the SOPS-key recipes need. What is left is 14
  keys with **no consumer in the repository** — `WIFI_SSID`/`WIFI_PSK` are
  documented dead in [docs/nixos.md](nixos.md), and the Home Assistant, Kasa,
  VoIP and Grandstream values are read by nothing but an operator typing a
  `curl` by hand. Prune them once that is confirmed; the repo needs no `.env` at
  all, since `.envrc` uses `dotenv_if_exists`. See
  [docs/secrets.md → Repository env files](secrets.md#repository-env-files).
- The SOPS age identities live in plaintext under `~/.config/sops/`. The
  encrypted-key-in-1Password shape is not wired up yet because sops-nix's launchd
  agent needs the key at activation; the `.sops.yaml` comment describes the
  backup half of that story.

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

## T3 Code (`t3code.nix`)

The desktop app that hosts these agents' threads. It is installed from the
`t3-code` Homebrew cask (`modules/darwin/homebrew.nix`), **not** from Nix: the
cask is a self-updating beta (`auto_updates`), so a store copy would go stale or
be ignored by the app's own updater. `programs.t3code.package = null` is what
keeps the module off `home.packages` — it owns settings only, at
`~/.t3/userdata/settings.json`.

`programs.t3code` comes from home-manager itself; the pin has had it since
2026.05. Settings are **merged, not replaced**: `mutableUserSettings` keeps its
default (`true`), so activation layers the declared keys over the live file with
`jq '$dynamic * $static'`. A key the module does not name is left exactly as the
app wrote it, which is what lets the app keep owning its own state.

Declared: `favorites` (`claudeAgent`/opus, `pi`/Command Code DeepSeek),
`providerInstances` (opencode disabled, `pi` enabled, codex disabled,
`claudeAgent`), `storageCleanup.worktreeOnMerge` + `worktreeOnDelete`,
`idleCompaction`, `sidebarAutoSettleOnMerge`, `projectSettingsFolded`,
`providerDisplayNamesMigrated`, `githubStarPromptDismissed`.

Deliberately **not** declared, and therefore still app-owned:

- `projectSettingsOverrides` — per-project state keyed by project id; it belongs
  to this machine, not to a public repo.
- `providerInstances.opencode.config.serverPassword` — a credential. Only
  `config.serverUrl` is declared; the recursive merge keeps the live password.
- `client-settings.json` and `keybindings.json` — window, voice, browser and key
  state, plus hardware device ids. Neither `clientSettings` nor `keybindings` is
  set, so neither file is touched at all.

**First activation on a machine that already has the app.** `brew bundle` has no
`--adopt`, and the cask's `app` artifact raises rather than overwriting an
existing `/Applications/T3 Code (Beta).app`. Adopt it once by hand:

```bash
brew install --cask --adopt t3-code
```

With `auto_updates` the adopt skips the version comparison and leaves the
installed app where it is — it only registers it, so a running T3 Code is not
disturbed. This is the exception to the rule in
[darwin.md → Homebrew](darwin.md#homebrew) that a hand-copied app cannot be
declared.

**The cask's zap stanza is destructive.** It trashes
`~/Library/Application Support/t3code-v2`, which holds every thread, the state
database and the attachments — not just the app. The cask is declared in
`casks`, so `cleanup = "zap"` never reaches it; keep it declared.

**Worktrees.** T3 creates its worktrees under `~/.t3/worktrees/<repo>/<slug>-<hash>`,
which is outside the roots `git-worktree-gc` sweeps (see the Claude Code
section above), so T3 cleans up its own — the
two `storageCleanup` flags above. Do not point Claude's worktree rule at that
directory: T3 treats any path containing `/.t3/worktrees/` as its own and will
delete it.

A headless `t3 serve` service is available at `programs.t3code.server.enable`
(a launchd agent on darwin, a systemd user service on Linux) but is **not**
enabled here — the desktop app already runs the server on port 3773.

**Menu bar.** The OmniShell bar lists T3's threads through the `t3-agents`
widget, fed by a launchd agent that reads T3's own state database, because the
CLI cannot enumerate threads across projects. See
[docs/darwin.md → OmniShell](darwin.md#omnishell).

**Remote environment.** `modules/nixos/t3code.nix` runs a server on dathomir that
the app links to, so threads can run their agents there instead of on the laptop.
See [docs/dathomir.md → T3 Code](dathomir.md#t3-code-remote-environment).

## Adding / changing agents

1. Add/replace a module under `modules/home/ai/` and list it in `default.nix`.
2. Keep secrets out of the repo — reference SOPS placeholders
   (`config.sops.placeholder.<name>`) and declare the secret in `secrets.yaml`.
3. Any shared persona/rule change belongs in `shared.nix`.
4. Rebuild with `just switch`.

See [docs/darwin.md](darwin.md) for the shell/environment these agents run in.
