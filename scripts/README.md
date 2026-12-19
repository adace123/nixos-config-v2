# Scripts Directory

This directory contains utility scripts for the Nix configuration.

## Files

- `ai-selector.sh` - Interactive AI assistant picker (`gum`-based); installed to
  `~/.local/bin/ai-selector` (see `modules/home/base.nix`)
- `setup-work-ssh.sh` - Configure separate SSH keys for work repositories
- `setup-asix-ethernet.sh` - Install the ASIX AX88179 USB→Ethernet driver
  (`just setup-asix-ethernet`); Homebrew's cask is disabled upstream
- `setup-yubikey-sudo.sh` - Configure YubiKey for sudo authentication
- `yubikey-sudo-shim.sh` - Notify when sudo auth is required (used by `just switch`; only installed when the laptop lid is closed)
- `omp-fix.sh` - Hand a failed build or activation log to `omp`: interactive repair with a terminal (`just switch`), read-only diagnosis headless (`--diagnose`, daily auto-update agent); `OMP_FIX=0` skips
- `install-brew.sh` - Pinned, SHA-256-verified Homebrew installer shared by `bootstrap.sh` and `just install-brew`
- `check-for-updates.sh` - Report whether `origin/main` has a `flake.lock` bump and fast-forward only that (`just check-updates`); non-lockfile changes are reported and left alone
- `check-npm-cache.sh` - Report stale npm metadata that breaks `npm install
  <pkg>@latest` and `pi update --extensions` (`just npm-cache-check`)
- `check-nix-caches-sync.sh` - Fail if `flake.nix`'s literal `nixConfig` drifts
  from `nix-caches.nix`, the source of truth (pre-commit hook and CI)
- `dathomir-convert.sh` - Convert the `dathomir` OCI instance from its Oracle
  platform image (Ubuntu) to NixOS in place, then activate the flake config
  (`just dathomir-convert`)
- `README.md` - This file

## AI Assistant Selector

`ai-selector.sh` lets you pick a coding assistant from a menu (Claude Code,
Gemini CLI, GitHub Copilot) using `gum`. It is installed at
`~/.local/bin/ai-selector` by `modules/home/base.nix`. Requires `gum` (in
`home.packages`). Run it with:

```bash
ai-selector
```

## Auto-Update Service

The automatic update functionality lives in `modules/darwin/auto-update.nix` as a nix-darwin launchd agent, enabled in `modules/darwin/default.nix` (`services.nix-config-auto-update.enable = true`). Full behaviour is documented in [docs/deployment.md → Auto-updates](../docs/deployment.md#auto-updates).

`check-for-updates.sh` remains the manual counterpart: `just check-updates`
reports whether `origin/main` carries a `flake.lock` bump and fast-forwards only
that commit. A push that touches anything else is listed and never pulled.

### How It Works

- **Schedule**: Runs daily at 10:00 AM
- **Guard**: Skips when the checkout is not on `main`, or when tracked files are modified — local work is never pulled or switched out from under you
- **Fetch**: `git fetch origin main`; exits quietly when `main` did not move
- **Trust gate**: proceeds only when the diff is `flake.lock` alone. Modules, activation scripts, the justfile and workflows run code (as you, then as root), so such commits are only reported — apply them yourself with `just switch`
- **Merge**: `git merge --ff-only <origin/main>`; exits quietly when `main` did not move
- **Build**: `nh darwin build` — a commit that does not build is reported and never activated
- **Diagnosis**: a failed build or activation goes to `omp` through `omp-fix.sh --diagnose`, which is strictly read-only (`read,glob,grep,find`); it reports the cause and makes no changes (`autoFix = false` disables)
- **Switch**: `sudo -n nh darwin switch`; without a sudoers rule this fails immediately (no terminal for Touch ID) and the agent notifies you to run `just switch`
- **Notification**: One persistent notification per outcome: applied, needs review, built-only, build failed, switch failed
- **Never**: runs `nix flake update` — the lockfile is bumped in CI, not on the host

### Checking Service Status

```bash
just auto-update-status
```

### Manual Trigger

```bash
launchctl start nix-config-auto-update
```

### View Logs

```bash
tail -f /tmp/nix-darwin-update.log
```

## npm Cache Check

`check-npm-cache.sh` reports the one npm cache state that silently breaks tag
resolution (`npm install <pkg>@latest`, `pi update --extensions`):

```bash
just npm-cache-check          # or ./scripts/check-npm-cache.sh [npm-cache-dir]
```

**Why it breaks.** npm caches a package's compressed ("corgi") and
full-metadata packuments under the *same* cache key, as two cacache index
records distinguished only by `vary: accept`. `prefer-offline=true` becomes HTTP
cache mode `force-cache`, which serves both without revalidation, so the full
record can lag behind the compressed one. Tag resolution then reads `latest` from
the fresh compressed record, does not find that version in the stale full
record, and aborts:

```text
npm error notarget No matching version found for <pkg>@<version>
```

`--prefer-online` does **not** help (npm checks `preferOffline` first);
`NPM_CONFIG_PREFER_OFFLINE=false` does, because env config outranks `.npmrc`.

**The check** is offline and mechanical: it flags keys whose newest
full-metadata record is more than `MAX_LAG_SECONDS` (default 3600) older than
their newest compressed record. Exit `1` means the cache can serve a wrong
answer for those packages.

**The fix** is `npm cache verify`: it rebuilds the index keeping the newest
record per key, so the stale variant is dropped and refetched, while the ~800 MB
of cached content stays. (`npm cache clean --force` also works but re-downloads
everything.)

See `docs/ai.md` for how this bit Pi's extension updates.

## dathomir conversion

`dathomir-convert.sh` finishes off provisioning the OCI VPS. OpenTofu creates the
instance from an Oracle **platform image** (an Always Free tenancy cannot import a
custom image — `custom-image-count = 0`), and this script replaces that Ubuntu
install with NixOS:

```bash
just dathomir-convert              # default target: dathomir
just dathomir-convert dathomir-1   # when the tailnet name came back suffixed
```

It is deliberately operator-run rather than cloud-init driven: the instance has
no public IP, so an unattended conversion that fails leaves a box reachable only
through OCI's VNC console. Here a failure leaves Ubuntu up and reachable, and the
script is safe to re-run (an instance that is already NixOS skips straight to
activating the flake config, which is built on the host because this workstation
has no aarch64-linux builder).

Mechanically it: copies the Tailscale auth key from `/var/lib/tailscale/` to
`/etc/nixos/` (survives the pivot, unlike `/var`), adds `var/lib/tailscale` to
`/etc/NIXOS_LUSTRATE` so the node keeps its identity, fetches `nixos-infect` at a
pinned revision and verifies its SHA-256 before copying the verified file to the
host (nothing unverified is piped into a root shell), runs it with
`NIXOS_IMPORT=./dathomir-import.nix` (the module copied in from
`infra/dathomir-infect-import.nix`), reboots into NixOS, then runs
`NHOST=dathomir just nixos-deploy <target>`. See [docs/dathomir.md](../docs/dathomir.md).

## USB Ethernet driver

`setup-asix-ethernet.sh` installs the vendor driver for the ASIX AX88179 USB 3.0
gigabit dongle (USB ID `0b95:1790`):

```bash
just setup-asix-ethernet                          # install
./scripts/setup-asix-ethernet.sh --uninstall      # remove
```

The chip is USB vendor-class (`bDeviceClass 0xFF`), so macOS publishes the USB
interface and then binds nothing to it — no `en*`, nothing in Network settings,
which reads as a dead adapter but is a missing driver. Homebrew's
`asix-ax88179` cask would install the same package, but it is disabled upstream
(`disable! date: "2026-09-01", because: :fails_gatekeeper_check`) and `brew`
refuses disabled casks, so it cannot live in `modules/darwin/homebrew.nix`
without failing adoption. The script vendors the package instead, pinned by
SHA-256 and signature-checked before installing.

The script then launches the vendor app, because a DriverKit extension stays
invisible to System Settings until its host app submits an activation request —
the installer alone leaves the Driver Extensions panel empty. Approving the
extension and rebooting are manual. On a Jamf-managed Mac that approval can be
policy-blocked. See [docs/darwin.md](../docs/darwin.md).

## SSH Configuration

### Work SSH Setup

To use separate SSH keys for work repositories:

```bash
just setup-work-ssh
```

This configures automatic SSH key selection based on repository path.

### YubiKey Sudo Setup

To enable YubiKey for sudo authentication:

```bash
./scripts/setup-yubikey-sudo.sh
```

## Legacy Auto-Update

The previous standalone auto-update scripts have been removed in favor of the nix-darwin managed service. The old implementation included:

- `auto-update.sh` - Complex bash script with backup/rollback
- `auto-update.conf` - Configuration file

These have been replaced with a simpler, more reliable notification-only approach.
