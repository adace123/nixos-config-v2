# justfile - Command runner for nixos-config-v2

# Default recipe to display help information
default:
    @just --list

# Default Darwin configuration hostname (override with: just <recipe> HOST=<name>)
# Exported so the DARWIN_* command strings below can use $HOST (just does not
# interpolate {{ }} inside := definitions).
export HOST := "endor"

# Default NixOS configuration hostname (override with: NHOST=<name> just <recipe>)
NHOST := env_var_or_default("NHOST", "coruscant")

# Where NixOS system builds run (override with: BUILD_HOST=<host> just <recipe>).
# dathomir is aarch64-linux, so it builds these hosts natively: ~18 s warm versus
# 25 min cold, and — more importantly — it keeps the compile off the Pi's USB root,
# which is the load that hard-stopped coruscant. BUILD_HOST=local builds on the
# target itself (old behaviour); BUILD_HOST=here builds on the machine running the
# command and copies the closure (what CI uses, so a deploy never compiles on the
# 2 OCPU VPS).
BUILD_HOST := env_var_or_default("BUILD_HOST", "dathomir-1")

# Default first-install NixOS configuration (must include Disko)
NINSTALL := "coruscant"

# Flags read as env vars inside nixos-flash; exported so the command-line
# override form also works: just YES=1 VERIFY_ONLY=1 nixos-flash /dev/diskX
# (just rejects overrides for variables that are not declared).
export YES := "0"
export VERIFY_ONLY := "0"

# Each variable self-selects nh vs the darwin-rebuild/nix-collect-garbage fallback at
# runtime, so recipes stay single-line and the fork logic lives in one place.
DARWIN_BUILD := "if command -v nh >/dev/null 2>&1; then nh darwin build .#darwinConfigurations.$HOST; else darwin-rebuild build --flake .#darwinConfigurations.$HOST; fi"
DARWIN_CHECK := "if command -v nh >/dev/null 2>&1; then nh darwin build --dry .#darwinConfigurations.$HOST; else darwin-rebuild build --flake .#darwinConfigurations.$HOST; fi"
DARWIN_SWITCH := "if command -v nh >/dev/null 2>&1; then nh darwin switch --no-nom .#darwinConfigurations.$HOST; else sudo darwin-rebuild switch --flake .#darwinConfigurations.$HOST; fi"
DARWIN_GENERATIONS := "if command -v nh >/dev/null 2>&1; then nh darwin generations; else darwin-rebuild --list-generations; fi"
DARWIN_ROLLBACK := "if command -v nh >/dev/null 2>&1; then nh darwin rollback; else darwin-rebuild --rollback; fi"
CLEAN_30D := "if command -v nh >/dev/null 2>&1; then nh clean all --keep-since 30d; else sudo nix-collect-garbage --delete-older-than 30d; fi"
CLEAN_ALL := "if command -v nh >/dev/null 2>&1; then nh clean all --optimise; else sudo nix-collect-garbage -d && nix-store --optimize; fi"

# Resolve the pre-commit-compatible hook runner instead of trusting the caller's
# PATH. A non-interactive shell — an agent, cron, CI — never sources ~/.zshrc, so
# Homebrew's bin dir is absent, and a bare `pre-commit` dies with "command not
# found" while the `nix flake check` and Darwin build in the same recipe succeed.
# That reads as a hook failure when nothing was linted at all.
#
# `prek` goes first: it is the runner the installed git hooks already use, and it
# lives in the home-manager profile, which is on PATH for every user process.
# Homebrew's `pre-commit` is the fallback, then its absolute path for a shell
# with no profile at all. Both accept `run --all-files` and read the same
# generated .pre-commit-config.yaml.
RESOLVE_PRECOMMIT := 'if command -v prek >/dev/null 2>&1; then PRECOMMIT_BIN=prek; elif command -v pre-commit >/dev/null 2>&1; then PRECOMMIT_BIN=pre-commit; elif [ -x /opt/homebrew/bin/pre-commit ]; then PRECOMMIT_BIN=/opt/homebrew/bin/pre-commit; else echo "no pre-commit runner found: install prek (home-manager) or pre-commit (brew)" >&2; exit 1; fi'

import 'just/darwin.just'
import 'just/nixos.just'
import 'just/secrets.just'

[group('workflow')]
pre-commit:
    #!/usr/bin/env bash
    set -euo pipefail
    {{ RESOLVE_PRECOMMIT }}
    "$PRECOMMIT_BIN" run --all-files

# Format all Nix files via the flake formatter (same nixfmt as the pre-commit hook)
[group('workflow')]
fmt:
    nix fmt

# Run pre-commit, flake check, and validate the Darwin configuration
# (deep evaluation, catches type errors in home-manager)
[group('workflow')]
check:
    #!/usr/bin/env bash
    set -euo pipefail
    {{ RESOLVE_PRECOMMIT }}
    "$PRECOMMIT_BIN" run --all-files
    nix flake check
    {{ DARWIN_CHECK }}

# Cut a release: promote the CHANGELOG's [Unreleased] entries to a CalVer heading
[group('workflow')]
release:
    #!/usr/bin/env bash
    # Versions are YYYY.MM.DD, plus .1, .2, ... for further releases on the same
    # day. The rules live under "Changelog & Versioning" in AGENTS.md.
    set -euo pipefail

    CHANGELOG="CHANGELOG.md"
    if [[ ! -f "$CHANGELOG" ]]; then
        echo "❌ $CHANGELOG not found - run this from the repo root."
        exit 1
    fi

    UNRELEASED_LINE="$(grep -n '^## \[Unreleased\]' "$CHANGELOG" | head -1 | cut -d: -f1 || true)"
    if [[ -z "$UNRELEASED_LINE" ]]; then
        echo "❌ No '## [Unreleased]' heading in $CHANGELOG."
        exit 1
    fi

    # Entries are anything between [Unreleased] and the next '## [' heading
    ENTRIES="$(awk -v start="$UNRELEASED_LINE" '
        NR <= start { next }
        /^## \[/ { exit }
        { line = $0; if (line ~ /^[[:space:]]*$/) next; print line }
    ' "$CHANGELOG")"
    if [[ -z "$ENTRIES" ]]; then
        echo "Nothing to release: the [Unreleased] section has no entries."
        echo "Add an entry to $CHANGELOG first (AGENTS.md -> Changelog & Versioning)."
        exit 1
    fi

    TODAY="$(date +%Y.%m.%d)"
    ISO_TODAY="$(date +%Y-%m-%d)"
    TODAY_ESC="${TODAY//./\\.}"
    VERSION="$TODAY"
    if grep -q "^## \[$TODAY_ESC\]" "$CHANGELOG"; then
        N=1
        while grep -q "^## \[$TODAY_ESC\.$N\]" "$CHANGELOG"; do
            N=$((N + 1))
        done
        VERSION="$TODAY.$N"
    fi

    # The released entries stay put; only the heading above them changes
    awk -v line="$UNRELEASED_LINE" -v version="$VERSION" -v iso="$ISO_TODAY" '
        NR == line {
            print "## [Unreleased]"
            print ""
            print "## [" version "] - " iso
            next
        }
        { print }
    ' "$CHANGELOG" > "$CHANGELOG.new"
    mv "$CHANGELOG.new" "$CHANGELOG"

    echo "✅ Released $VERSION"
    echo ""
    grep -n '^## \[' "$CHANGELOG" | head -4
    echo ""
    echo "Commit $CHANGELOG - the promotion commit itself needs no entry."

# Update flake inputs
[group('workflow')]
update:
    nix flake update --commit-lock-file --accept-flake-config

# Update a specific input (e.g., just update-input nixpkgs)
[group('workflow')]
update-input INPUT:
    nix flake update {{ INPUT }} --commit-lock-file --accept-flake-config

# Show flake info
[group('workflow')]
info:
    nix flake show

# Show flake metadata
[group('workflow')]
metadata:
    nix flake metadata

# Enter development shell
[group('workflow')]
dev:
    nix develop

# Setup work SSH keys and configuration
[group('workflow')]
setup-work-ssh:
    ./scripts/setup-work-ssh.sh

# Install the ASIX AX88179 USB->Ethernet driver (Homebrew's cask is disabled)
[group('workflow')]
setup-asix-ethernet:
    ./scripts/setup-asix-ethernet.sh

# Check for available updates (pulls if flake.lock changed, notifies via macOS)
[group('workflow')]
check-updates:
    ./scripts/check-for-updates.sh

# Check the npm cache for stale registry metadata that makes `npm install
# <pkg>@latest` / `pi update --extensions` fail with ETARGET
# (see scripts/check-npm-cache.sh and docs/ai.md)
[group('workflow')]
npm-cache-check:
    ./scripts/check-npm-cache.sh

# Show auto-update service status and trigger manual check
[group('workflow')]
auto-update-status:
    #!/bin/bash
    echo "Nix Config Auto-Update Service"
    echo "=============================="
    echo ""
    echo "This service is managed by nix-darwin."
    echo "It will be automatically installed when you run 'just switch'."
    echo ""
    echo "Configuration:"
    echo "  - Runs daily at 10:00 AM"
    echo "  - Checks for flake.lock changes on origin/main"
    echo "  - Notifies you when updates are available"
    echo "  - You manually run 'just switch' to apply updates"
    echo ""
    echo "Current status:"
    launchctl list | grep nix-config-auto-update || echo "  Service not loaded (run 'just switch' to enable)"
    echo ""
    echo "Logs:"
    echo "  /tmp/nix-darwin-update.log"
    echo ""
    echo "Manual commands:"
    echo "  launchctl start nix-config-auto-update    # Trigger check now"
    echo "  just switch                               # Apply updates"
    echo ""
    read -p "Trigger update check now? (y/n) " -n 1 -r
    echo
    if [[ $REPLY =~ ^[Yy]$ ]]; then
        launchctl start nix-config-auto-update
        echo "Update check triggered. Check notifications and logs."
    fi
