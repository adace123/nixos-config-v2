# AGENTS.md - Guidelines for Agentic Coding Agents

This file contains guidelines, commands, and conventions for agentic coding agents working in this NixOS/nix-darwin configuration repository.

## Repository Overview

This is a Nix flake-based configuration for managing macOS systems using nix-darwin and home-manager. The configuration includes system packages, user environment, development tools, and optional modules.

## Build/Test/Lint Commands

### Primary Commands

- `just check` - Run all checks (flake check, format, lint, pre-commit)
  - The recipe resolves the hook runner itself (`prek`, else `pre-commit`, else `/opt/homebrew/bin/pre-commit`) instead of relying on `PATH`. A non-interactive shell — an agent, cron, CI — never sources `~/.zshrc`, so Homebrew's bin dir is missing and a bare `pre-commit` fails with "command not found" while the `nix flake check` and Darwin build beside it succeed. If you add a recipe that calls a Homebrew-only tool, resolve it the same way.
- `nix flake check --all-systems` - Check flake for errors across all systems
- `nh darwin build .#darwinConfigurations.endor` - Build configuration without activating (requires manual activation via `just switch` which needs password)
- `nh clean` - Enhanced garbage collection with better UX
- `nh search <pkg>` - Fast package search via Elasticsearch

### Formatting Commands

- `just fmt` - Format all Nix files via justfile

### Linting Commands

- `statix` - Lint Nix code (runs as a pre-commit hook over the **whole tree**, not just the staged files)
  - `statix fix .` applies the auto-fixable suggestions; the hook itself only checks and never rewrites files
  - `repeated_keys` (W20) is disabled in `statix.toml` — dotted-path style such as `sops.age.keyFile = ...` is deliberate in this repo's module code
  - `statix.toml` `disabled` takes lint *names*, not codes: `disabled = ["W20"]` is accepted and silently does nothing
- `deadnix` - Find dead/unused Nix code
- `shellcheck` - Lint shell scripts
- `actionlint` - Lint GitHub Actions workflows (schema, expression contexts, and the shell inside `run:` blocks)
- `zizmor` - Security-audit GitHub Actions workflows (unpinned `uses:`, template injection, permissions, credential persistence)
- `markdownlint` - Lint Markdown files
- `yamlfmt` - Format YAML files

### Pre-commit Hooks

- `pre-commit run --all-files` - Run all hooks on all files
- `pre-commit install` - Install hooks
- `pre-commit uninstall` - Uninstall hooks

### Development Commands

- `nix develop` - Enter development shell
- `just dev` - Enter dev shell via justfile
- `just update` - Update flake inputs
- `just update-input <input>` - Update a specific flake input (commits the lockfile, like `just update`)

### Testing

There is no unit-test suite; validation is layered:

- `just check` - pre-commit hooks over the whole tree, `nix flake check`, then a
  dry Darwin evaluation (`nh darwin build --dry .#darwinConfigurations.endor`), which catches home-manager
  type errors.
- `nix flake check --all-systems` - evaluates every system's checks; the
  `checks.*.pre-commit` derivation re-runs the full hook suite. That is what CI
  enforces (`.github/workflows/flake-check.yml`).
- `pre-commit run --all-files` - the hooks alone, before committing. Statix
  checks the whole tree, so a failure here is often pre-existing, not yours.
- Post-deploy tests - `modules/home/ai/skills/post-deploy-test/tests/`
  (`run-all.sh` plus numbered checks) verify a deployed NixOS host; see the
  `post-deploy-test` skill.
- Real configuration is exercised by building and activating: `nh darwin build .#darwinConfigurations.endor`
  / `just switch` locally, `just nixos-deploy` for the hosts.

## Code Style Guidelines

### Nix File Structure

- Use 2-space indentation
- Prefer trailing commas in lists and attribute sets
- Order imports: standard library first, then local modules
- Use consistent attribute ordering: `config`, `pkgs`, `lib`, `...`

### Import Conventions

```nix
# Standard import pattern
{ config, pkgs, ... }:
{
  imports = [
    # Local modules first
    ./module1.nix
    ./module2.nix
  ];
}
```

### Package Management

- System packages: Add to `environment.systemPackages` in `modules/darwin/default.nix`
- User packages: Add to `home.packages` in `modules/home/default.nix`
- Homebrew: Add to appropriate lists in `modules/darwin/homebrew.nix`

### Naming Conventions

- Files: kebab-case (e.g., `core-settings.nix`, `auto-update.nix`)
- Modules: camelCase for attributes, kebab-case for filenames
- Variables: camelCase for Nix variables, UPPER_CASE for environment variables

### Attribute Set Style

```nix
# Good: Clear structure with comments
programs = {
  zsh = {
    enable = true;
    shellAliases = {
      ll = "ls -la";
      update = "nh darwin switch";
    };
  };
};

# Good: Use with-pkgs for package lists
home.packages = with pkgs; [
  ripgrep
  fd
  jq
];
```

### Error Handling

- Use `lib.optionalAttrs` for conditional configuration
- Prefer `mkIf` for conditional module inclusion
- Use `mkDefault` for overrideable defaults

### Configuration Patterns

```nix
# Conditional configuration
config = lib.mkIf config.programs.zsh.enable {
  # ... zsh config
};

# Optional configuration with defaults
programs.starship = {
  enable = true;
  enableBashIntegration = lib.mkDefault true;
};

# Environment variables
home.sessionVariables = {
  EDITOR = "nvim";
  DIRENV_LOG_FORMAT = "";
};
```

## Common Patterns

### Package Installation

```nix
# System packages
environment.systemPackages = with pkgs; [
  vim
  git
  curl
];

# User packages
home.packages = with pkgs; [
  ripgrep
  fd
  bat
];
```

### Program Configuration

```nix
programs = {
  zsh = {
    enable = true;
    shellAliases = {
      ll = "ls -la";
    };
  };

  starship = {
    enable = true;
    settings = { ... };
  };
};
```

### Service Configuration

```nix
systemd.user.services = {
  my-service = {
    Unit = { ... };
    Service = { ... };
    Install = { ... };
  };
};
```

## Module Organization

### Directory Structure

```text
modules/
├── darwin/              # System-level configuration
│   ├── default.nix      # Main system config
│   ├── homebrew.nix     # Homebrew packages
│   ├── fonts.nix        # Font configuration
│   └── auto-update.nix  # Auto-update service
├── home/                # User-level configuration (home-manager)
│   ├── 1password-agent.nix # 1Password SSH agent
│   ├── omniwm/          # OmniWM tiling window manager, bar widgets, watchers
│   ├── ai/              # AI configuration (Claude, Pi, Hermes; docs/ai.md)
│   ├── base.nix         # User identity, PATH, session variables
│   ├── default.nix      # Import list for the modules below
│   ├── fastfetch.nix    # System info display
│   ├── ghostty.nix      # Ghostty terminal emulator
│   ├── git.nix          # Git configuration
│   ├── nix.nix          # ~/.config/nix/nix.conf (Determinate Nix)
│   ├── nixvim.nix       # Nixvim module (enabled; Swift grammar excluded)
│   ├── nixvim/          # Neovim (nvf) config with LSP/Treesitter
│   ├── nodejs.nix       # Node.js development
│   ├── packages.nix     # CLI tools and dev utilities
│   ├── python.nix       # Python development
│   ├── secrets.nix      # SOPS location for home secrets
│   ├── starship.nix     # Starship prompt config
│   └── zsh.nix          # Zsh shell config + aliases
└── nixos/               # NixOS system modules (full inventory: docs/nixos.md)
```

### Module Creation Guidelines

1. Each module should be self-contained
2. Use imports for composition over inheritance
3. Provide sensible defaults
4. Document complex configurations
5. Handle missing dependencies gracefully

## Hostnames

The configuration targets a specific Darwin host. The default host is `endor` (set in `justfile`).

```bash
# Build for the default host (endor)
nh darwin build .#darwinConfigurations.endor

# Override the hostname explicitly
nh darwin switch -- --flake .#endor
nix build .#darwinConfigurations.endor.system
```

Bare `nh darwin build` resolves the *local* hostname as the flake attribute, and
that hostname (`enervee-ltqcw2y7pv`) is not a host in this flake — it fails with
`flake ... does not provide attribute 'packages.aarch64-darwin.darwinConfigurations.<hostname>...'`.
Always name the configuration (or let a `just` recipe interpolate `$HOST`).

## Deploying a New Service

Before adding any long-running service, container, or timer to a host, pick the
host deliberately. These rules apply to services added by an agent on its own
initiative as much as to ones it is asked for.

### Host selection

- **Check headroom first.** Read current RAM, disk, and CPU for the candidate host
  in the **Beszel hub** (tailnet-only; it is published by Caddy under the
  `beszel-domain` sops secret, and clients must be on the tailnet — see
  [docs/dathomir.md](docs/dathomir.md#beszel-hub-tailnet-only-with-a-real-tls-name)),
  and list what is **already running** there. Static specs (GPU, total RAM and disk,
  always-on status) are in [docs/nixos.md](docs/nixos.md) for the Pi hosts and
  [docs/dathomir.md](docs/dathomir.md) for the VPS. Do **not** fill a host past
  ~80% RAM — leave the remainder for page cache, Nix builds, and podman overhead.
- **Resource-heavy means stop, not squeeze.** Treat a service as heavy if it needs
  >2 GB RAM, a GPU, sustained CPU, or large persistent storage. If the service is
  heavy, or no host has the headroom, **stop and suggest alternatives** — a lighter
  equivalent, a trimmed config, on-demand scheduling, or new hardware — instead of
  deploying it to whatever host is closest to fitting.
- **Only deploy to hosts monitored by Beszel.** In this repo that is a host setting
  `beszelAgent = true` in `hosts/<name>/default.nix`: today **`coruscant`** and
  **`dathomir`**. `threepio` is not a target until its agent is enabled (see
  [docs/nixos.md](docs/nixos.md) and `modules/nixos/beszel-agent.nix`).
- **Never deploy to `endor`** (this macOS laptop: not always on, not monitored)
  unless the user explicitly asks. A darwin-side service also has to be a
  `home-manager`/`launchd` thing, not a NixOS module — see
  [docs/darwin.md](docs/darwin.md).
- **Dependencies count.** A service that pulls in a database, queue, or cache needs
  the headroom for those too, on the same host, and they may not be deployed to an
  excluded host either. Do not split a service from its dependencies across hosts
  without the user's agreement.

## Development Workflow

### Making Changes

1. Edit configuration files. If you are adding a service to a host, pick the host
   first — see [Deploying a New Service](#deploying-a-new-service).
2. Run `git add` for any **new files** — Nix flakes can only resolve git-tracked files
3. Run `just fmt` to format Nix files (required before committing)
4. Run `just check` to validate changes
5. **Update the documentation to match your changes (required before committing).** Any change that affects how the repo is used — new/removed modules, new/changed host(s), new workflows or commands, services, infrastructure, secrets, CI, or architecture — must be reflected in the docs. See [Documentation Map](#documentation-map) below for what lives where. When in doubt, update the docs.
6. **Add the `CHANGELOG.md` entry in the same commit (required before committing).** Every commit that changes behaviour gets an entry under `## [Unreleased]`, and a CalVer version heading when the change is released. See [Changelog & Versioning](#changelog--versioning) for the rules and the exemptions.
7. Build with `nh darwin build .#darwinConfigurations.endor` (user must run `just switch` to activate)

### Documentation Map

These are the repo's living docs — keep them in sync with the code:

- `README.md` — overview, architecture, quick start, common commands, doc index
- `AGENTS.md` — agent-specific guidelines (this file)
- `CHANGELOG.md` — release log: CalVer version headings plus the `Unreleased` section (see [Changelog & Versioning](#changelog--versioning))
- `docs/darwin.md` — macOS: setup, packages, customisation, `modules/home/` inventory
- `docs/nixos.md` — Pi/NixOS: provisioning, services, `modules/nixos/` inventory, `nixos-files/`
- `docs/home-assistant.md` — HA layout, integrations, automations, backups link
- `docs/backups.md` — Restic → R2 backups, schedule, retention, restore, DR
- `docs/dathomir.md` — OCI Always-Free VPS + `infra/` OpenTofu workflow
- `docs/ai.md` — AI agents (Claude, Pi, Hermes)
- `docs/deployment.md` — deploy/rollback/GC + CI (GitHub Actions) reference
- `docs/secrets.md` — SOPS secrets workflow
- `scripts/README.md` — helper shell scripts (incl. `ai-selector`)
- `infra/README.md` — OpenTofu workspace reference

**Apply these rules:**

- **Adding/removing/renaming a module or host** → update the relevant `docs/*.md` inventory table/tree (and `README.md` architecture if the shape changes).
- **Adding/renaming a `just` recipe or script** → note it in the doc that lists commands. New package/homebrew installs belong in the relevant module doc or `darwin.md`/`nixos.md` "Adding Packages" section.
- **Changing secrets, services, infrastructure, or CI** → update `secrets.md`, the host/module doc, `deployment.md`/`dathomir.md`, and `infra/README.md` as applicable.
- **New AI agent or skill** → update `docs/ai.md`.
- **Backup/restore/retention changes** → update `docs/backups.md`.
- **Any commit that changes behaviour** → add its `CHANGELOG.md` entry (and cut the CalVer heading when releasing) in the same commit. See [Changelog & Versioning](#changelog--versioning).
- **Transient plan/design artifacts** → write them to `.pi/plans/`, never `docs/`. See [Plan Artifacts](#plan-artifacts).
- Keep the doc's table of contents / file trees accurate; prune dead references. Docs are linted by `markdownlint` in pre-commit.

### Plan Artifacts

Transient agent planning artifacts (implementation plans, design scratch notes)
belong in **`.pi/plans/`**. That directory is globally gitignored, so plan files
stay out of `git status` in every repo — including this one, where `.pi/mcp.json`
is the only tracked file under `.pi/`.

Do **not** put plans in `docs/`. Everything under `docs/` is a living doc listed
in the [Documentation Map](#documentation-map) above; one-off plans are not, and
creating them there leaves untracked files in the tree and invites stale entries
in the map. Keep the plan in `.pi/plans/<topic>.md` and reference the tracking
card (`nixos-*` / `kanban-*`) in the plan itself, not in a doc index.

### Committing

- **Scope commits precisely.** Only stage files that are part of the current session's changes — never stage unrelated pending work from the working tree. Use `git diff --name-only` to verify you're only committing what was just discussed or modified.
- **Pre-commit hooks run on all staged files.** If an unrelated file has a hook failure (e.g. deadnix unused variable), the entire commit is blocked. Check `git diff --cached` for other staged changes and either fix or unstage them before committing.
- **Include the doc updates in the same commit as the code they describe.** If a change touches behaviour/workflow, its documentation update commits together with it — don't leave docs trailing in a later commit.
- **Include the `CHANGELOG.md` entry in the same commit as the change it describes**, and cut the CalVer version heading when the change is released. A handful of commit kinds are exempt — see [Changelog & Versioning](#changelog--versioning).
- After a failed commit, pre-commit stashes unstaged files and restores them. The commit is not created — fix the issue and retry.

> **Important:** Always run `just fmt` after editing Nix files. The pre-commit hooks will fail without proper formatting.
>
> **Important:** If you changed behaviour, also update the relevant docs (see [Documentation Map](#documentation-map)) **before** committing.
>
> **Important:** If you changed behaviour, also add the `CHANGELOG.md` entry **in the same commit** (see [Changelog & Versioning](#changelog--versioning)).

### Changelog & Versioning

`CHANGELOG.md` at the repo root is the release log, in
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) form. Versions are
**CalVer**: `YYYY.MM.DD`, plus a `.N` suffix for a second release on the same day
(`2026.10.07.1`). There is deliberately **no** `version` attribute in `flake.nix`
and no version file — the changelog heading *is* the version, and each version
is cut at one commit on `main`, the promotion commit.

**Every commit that changes behaviour adds an entry.** Append it under the
`## [Unreleased]` heading, grouped by change kind; add a group heading only when
it is missing:

```markdown
## [Unreleased]

### Fixed

- fix(kanban): only trust a pane link when the live agent in it is the card's own
```

- **The bullet is the commit subject verbatim.** Don't rewrite it into prose —
  the changelog and `git log` should read the same.
- **Same commit, always.** An entry that trails in a later commit has already
  shipped unlogged.
- **Append, never reorder or rewrite.** Add the bullet at the end of its group
  under `## [Unreleased]`; older version headings are history and stay untouched.
- **Release by promoting `[Unreleased]`.** When the accumulated entries ship
  (merged to `main`, or activated on a host), rename that section to
  `## [YYYY.MM.DD] - YYYY-MM-DD` — with `.N` if that day already has a version —
  and put a fresh empty `## [Unreleased]` above it. `just release` does exactly
  this and prints the version it cut; the promotion commit itself needs no entry.
- **Guidance, not a gate.** No pre-commit hook enforces this; a missing entry
  shows up in review, not in `just check`.

**Exempt — no entry and no version bump:**

- Merge commits (`Merge branch ...`, `Merge origin/main: ...`).
- Dependabot `flake.lock: Update` commits — `dependabot-auto-merge.yml`
  squash-merges them, and they are bot churn.
- Docs-only commits: `docs/**`, `README.md`, `AGENTS.md`, `infra/README.md`,
  `scripts/README.md`.
- CI-only commits: `.github/workflows/**`.
- Format/lint-only commits: `nixfmt`, `statix`, `deadnix`, `markdownlint`,
  `shfmt`, `yamlfmt` reflows and fixes that change no behaviour.
- The `[Unreleased]` promotion commit itself.
- Local scratch that nothing consumes: everything under `.pi/` except the
  tracked `.pi/mcp.json`.

Everything else — `feat`, `fix`, `refactor`, `perf`, `revert`, and the bare
`scope: description` subjects this repo also uses — gets an entry. When one
commit spans both exempt and non-exempt changes, the non-exempt part wins: add
the entry.

### Building for Remote NixOS Hosts

**Cannot build aarch64-linux on aarch64-darwin natively.** NixOS configurations
target Linux — building from a Darwin machine will fail with
`required system or feature not available: 'aarch64-linux'`. To deploy to a
remote NixOS host (e.g., coruscant RPi):

```bash
# Option 1: rsync the flake and build remotely
rsync -avz --exclude '.git/' --exclude 'result*' . root@<host>:/tmp/nixos-config
ssh root@<host> "cd /tmp/nixos-config && nixos-rebuild switch --flake .#<hostname>"

# Option 2: nixos-rebuild via nix run (if nixos-rebuild not locally installed)
# Requires a Linux builder or building on the target host

# Option 3: Use just nixos-deploy (hostname configured in justfile)
just nixos-deploy              # deploys to default host (coruscant)
just nixos-deploy 10.0.0.2     # deploys to specific IP
```

Evaluation can still be verified locally: `nix eval .#nixosConfigurations.<name>.config.system.build.toplevel.drvPath`

### Adding New Packages

- System packages: Add to `modules/darwin/default.nix`
- User packages: Add to `modules/home/default.nix`
- Homebrew: Add to `modules/darwin/homebrew.nix`
- Consider creating separate modules for complex configurations

### Updating Dependencies

- Run `just update` to update all flake inputs
- Use `just update-input nixpkgs` for specific updates
- Test thoroughly after updates

### SD Image CI / GitHub Actions

The `build-sd-image.yml` workflow builds an aarch64-linux SD image on a
**native `ubuntu-24.04-arm` runner** (no QEMU emulation). It builds
`.#nixosConfigurations.<host>-sd-image.config.system.build.sdImage` for any
host with an `-sd-image` variant (`coruscant`, `threepio`), triggered
manually (with a `host` input) or by path-filtered pushes. Key lessons:

- **Must `git push` before triggering**: `gh workflow run --ref main`
  uses whatever is on the remote `main` — local commits don't count.
- **Disable FlakeHub**: `nix-installer-action` defaults to FlakeHub
  which requires OIDC auth. Set `flakehub: false`.
- **No magic-nix-cache**: That action also requires FlakeHub auth and
  rate-limits easily. Remove it for infrequent builds.
- **Keep the sandbox enabled**: on the native arm64 runner there is no
  emulation, so no `extra-platforms` / `sandbox = false` hacks are needed.
  Substituter/keys come from the flake's `nixConfig` via `--accept-flake-config`.
- **Artifacts are named `nixos-sd-image-<host>-<sha>`** and include
  `sha256sums.txt` — the `nixos-build-ci` just recipe resolves the SHA from
  the run and must stay in sync with this naming.

## Special Considerations

### Nixvim Module

- Enabled via `./nixvim.nix` in `modules/home/default.nix`
- Treesitter grammars exclude Swift to avoid the Swift build dependency
- If Swift grammar support is needed, consider a binary cache

### Determinate Nix

- Using Determinate Nix installer instead of nix-darwin's Nix
- Nix settings configured via `~/.config/nix/nix.conf`
- Binary cache configured for llm-agents

### Work SSH Configuration

- Supports separate SSH keys for work/personal repos
- Work repos in `~/Projects/work/` use work SSH key automatically
- Configuration files not tracked in git for security

## Pre-commit Integration

- Comprehensive hook suite configured in `flake-parts/pre-commit.nix`
- Uses `prek` as pre-commit implementation
- Hooks run on `git commit` after installing via `pre-commit install`
- `statix.toml` (repo root) configures statix and is picked up automatically via statix's default `-c .`
- The gitleaks hook is also git-hooks.nix's **built-in**: its `args` already say `git --pre-commit --redact --staged --verbose`, which pre-commit appends after the entry. Do not override `entry` there either — a full `gitleaks git --pre-commit --staged --redact` entry produced `gitleaks git ... git ...`, and gitleaks read the trailing `git` as the path to scan and died with `FTL stat git: no such file or directory` on every commit.
- The statix hook is git-hooks.nix's **built-in check**: entry `statix check --format errfmt` with `pass_filenames = false`, so it checks the whole tree (honouring `.gitignore`) instead of the staged files. Do not add `args = [ "fix" ]` to it — pre-commit appends args as extra argv after the entry, so statix reads `fix` as its TARGET path, prints `config error: path error: file not found: fix`, and still exits **0**, checking nothing. There is no fix mode in the built-in hook; run `statix fix` by hand instead.
- Because the hook checks the whole tree, `nix flake check` (via `checks.pre-commit`) fails on *any* statix finding in the repo, not only on the files a commit touches.
- `markdownlint` lints every `*.md` including `CHANGELOG.md`. `.markdownlint.json` sets `MD024.siblings_only`, because repeating `### Added` / `### Fixed` under *different* version headings is the whole point of a changelog; without it the second version's group headings fail the hook.
- `actionlint` and `zizmor` both cover `.github/workflows/**`. actionlint's `entry` pins `-shellcheck=${pkgs.shellcheck}`: with the default lookup, a `shellcheck` missing from the hook's sandbox PATH makes actionlint **silently skip** the `run:`-block shell integration instead of failing, so inline workflow shell would go unchecked. The `shellcheck` hook itself only ever sees standalone `*.sh` files.
- The `zizmor` hook runs with `--offline`. The advisory-DB audits (`known-vulnerable-actions`, `impostor-commit`) need network, and `nix flake check` builds the hook suite in a sandbox without any — without the flag they fail the check rather than being skipped. Online audits are on by default outside the hook: run `zizmor --persona=auditor .` by hand for them (there is no `--online` flag; `--no-online-audits` is the middle ground, and `--gh-token` or `GH_TOKEN` raises the GitHub API limits). `--persona=auditor` also surfaces `undocumented-permissions`, so add a comment to every non-obvious `permissions:` entry.
- Every `uses:` is pinned to a commit SHA with a trailing `# vN` comment. Keep that comment: Dependabot's github-actions updater rewrites the SHA *and* the comment, and `zizmor` fails on any tag/branch reference (`unpinned-uses`).
- **`pre-commit run --all-files` only sees git-tracked files.** A brand-new file is invisible to the per-file hooks (shellcheck, shfmt, markdownlint, yamlfmt, gitleaks) until it has been `git add`ed, so `just check` can go green while a new script has never actually been linted. `statix`, `deadnix` and `nixfmt` are the exceptions: those hooks scan the whole tree, which is why a statix finding in a new file does surface. Add new files to the index (and re-run the hooks) before trusting a green suite — a conversion script once shipped without its executable bit, and with a `test -s` permission bug, purely because nothing had ever read it.
- **A global `core.hooksPath` also runs gitleaks here**, from `modules/home/git.nix`: a dispatcher directory scans staged content on every commit in every repository and then chains to this repo's own `pre-commit`/`prek` hook. So a commit can be blocked by gitleaks even when `prek run` was never invoked, and a hook failure you cannot reproduce locally is worth checking against that dispatcher (`git config --get core.hooksPath`). See [docs/darwin.md → Global git hooks](docs/darwin.md#global-git-hooks).

## Research Tools

### grep-mcp_searchGitHub (MCP)

Use this tool to search real-world code examples from millions of public GitHub repositories. This is particularly useful for:

- Finding correct usage patterns for libraries, frameworks, and tools
- Understanding how to configure tools like Neovim, Ghostty, etc.
- Discovering correct CLI arguments and flags for external formatters/linters

**When to use grep-mcp_searchGitHub:**

- When the user describes a problem with external tools (Neovim plugins, linters, formatters)
- When you need to look up correct configuration syntax for a tool
- When NixOS/nix documentation doesn't cover the specific use case
- When you need real-world examples of how others solved similar problems
- **Crucial for Nix:** Because Nix documentation can be fragmented, always use the `language: ["Nix"]` filter when looking for how to configure a specific package or option in a flake/home-manager setup.

**Examples:**

```text
# Find how others configure a specific Neovim plugin in Nix
# (Ensure you pass the language filter: language=["Nix"])
setupOpts = {

# Find how others configure Python formatters in Neovim
# (query for actual code patterns, not questions)
ruff format --stdin-filename

# Find correct prettier arguments with buffer_path
prettier --stdin-filepath

# Find how others use specific Neovim options
vim.opt.tabstop
```

**Note:** Search for actual code that would appear in files, not keywords or questions.

## Debugging Tips

### Build Issues

- Use `nix build .#darwinConfigurations.<hostname>.system` for detailed errors
- Check `/var/log/system.log` for nix-darwin issues
- Use `nh darwin generations` to view history

### Configuration Validation

- Run `just check` to validate config

### Common Problems

- Swift build timeouts: Disable nixvim or use binary cache
- Path issues: Ensure `/run/current-system/sw/bin` in PATH
- Permission issues: Use `sudo` for system-level changes
- HA `extraPackages` is a **function** (`_: []`), not a bare list (`[]`)
- HA `extraComponents` only includes integrations with Python deps —
  verify entries against the actual nixpkgs component list before adding

## Resources

- [nix-darwin documentation](https://github.com/LnL7/nix-darwin)
- [home-manager manual](https://nix-community.github.io/home-manager/)
- [Nixpkgs search](https://search.nixos.org/packages)
- [Nix language guide](https://nix.dev/manual/nix/stable/language/)
