# Darwin recipes (imported by ../justfile).

# Build the Darwin configuration without activating
[group('darwin')]
build:
    {{ DARWIN_BUILD }}

# Install Homebrew (called automatically by `just switch` when brew is missing)
[private]
install-brew:
    #!/bin/bash
    set -euo pipefail
    # Pinned to a reviewed upstream commit and hash-verified before exec: the
    # installer runs sudo steps, and `HEAD` is whatever upstream serves at fetch
    # time. Bump both values together (keep them in sync with bootstrap.sh).
    BREW_INSTALL_REV=7986efac25016e41eed7e471666140c06f9d97cf
    BREW_INSTALL_SHA256=5f333bbe53bc490e51e7ccb1df8779b3dd6ee73a1a7379efda216edb08ccb148
    BREW_TMP="$(mktemp -t brew-install.XXXXXX)"
    trap 'rm -f "$BREW_TMP"' EXIT
    curl -fsSL "https://raw.githubusercontent.com/Homebrew/install/${BREW_INSTALL_REV}/install.sh" -o "$BREW_TMP"
    if [ "$(shasum -a 256 "$BREW_TMP" | awk '{print $1}')" != "$BREW_INSTALL_SHA256" ]; then
        echo "Homebrew installer checksum mismatch — refusing to run it" >&2
        exit 1
    fi
    /bin/bash "$BREW_TMP"

    # Add Homebrew to PATH for Apple Silicon Macs (idempotent — don't append twice)
    if [[ $(uname -m) == "arm64" ]]; then
        if ! grep -q "brew shellenv" ~/.zprofile; then
            echo 'eval "$(/opt/homebrew/bin/brew shellenv)"' >> ~/.zprofile
        fi
        eval "$(/opt/homebrew/bin/brew shellenv)"
    else
        # For Intel Macs
        if ! grep -q "brew shellenv" ~/.zprofile; then
            echo 'eval "$(/usr/local/bin/brew shellenv)"' >> ~/.zprofile
        fi
        eval "$(/usr/local/bin/brew shellenv)"
    fi

    echo "Homebrew installed successfully!"

# Build and activate the Darwin configuration
[group('darwin')]
switch:
    #!/usr/bin/env bash
    set -euo pipefail

    # A switch ends in `sudo`, and sudo reads the password/Touch ID prompt from
    # the controlling terminal. With none (an agent, a launchd job, a redirected
    # stdin) sudo dies with "a terminal is required", but only after nh has built
    # the whole system and set the profile — a log that looks like a build
    # failure and gets handed to omp. Stop before the build instead. A cached
    # credential (`sudo -v`) is enough; `just build`/`just check` never need it.
    if ! ( exec </dev/tty ) 2>/dev/null && ! /usr/bin/sudo -n true 2>/dev/null; then
        echo "Error: 'just switch' needs a terminal to authenticate sudo." >&2
        echo "Run it from an interactive shell, or cache the credential first: sudo -v" >&2
        exit 1
    fi

    if ! command -v brew &> /dev/null; then
        echo "Homebrew not installed. Installing it..."
        just install-brew
    fi

    # Sudo auth heads-up at the nh→sudo boundary (Touch ID or YubiKey).
    # nh resolves `sudo` via PATH (which::which in nh-core), so a shim dir
    # prepended here fires a notification at the exact moment nh elevates,
    # then execs the real sudo. The terminal password prompt is untouched.
    # See scripts/yubikey-sudo-shim.sh.
    #
    # Install the shim whenever a YubiKey is registered for sudo: with the lid
    # open, Touch ID usually wins but the YubiKey is the fallback, so a prompt
    # can still need a touch and should always notify.
    #
    # The shim only blocks for the YubiKey (YUBIKEY_SUDO_BLOCK=1) when the
    # laptop lid is closed (headless / remote via SSH): nobody is at the
    # keyboard, so the presence-wait is the only way nh's elevation can succeed.
    # With the lid open the user is at the machine and blocking on the key would
    # just get in the way. AppleClamshellState = Yes means the lid is closed.
    if [ -f "$HOME/.config/Yubico/u2f_keys" ]; then
        SHIM_DIR="$(mktemp -d)"
        trap 'rm -rf "$SHIM_DIR"' EXIT
        cp scripts/yubikey-sudo-shim.sh "$SHIM_DIR/sudo"
        chmod +x "$SHIM_DIR/sudo"
        export PATH="$SHIM_DIR:$PATH"
        if ioreg -r -k AppleClamshellState -d 4 2>/dev/null | grep -q '"AppleClamshellState" = Yes'; then
            export YUBIKEY_SUDO_BLOCK=1
        fi
    fi

    # Log the run so a failure can be handed to omp. --no-nom (in DARWIN_SWITCH)
    # keeps nix-output-monitor's TUI out of the log: its escape sequences are
    # unreadable for a model and useless after the fact.
    LOG="$(mktemp -t darwin-switch.XXXXXX)"
    STATUS=0
    {{ DARWIN_SWITCH }} 2>&1 | tee "$LOG" || STATUS=${PIPESTATUS[0]}

    if [ "$STATUS" -ne 0 ]; then
        # 130 (Ctrl-C) and signal-killed builds (e.g. 134/SIGABRT) are not
        # configuration errors, so they get no omp run.
        if [ "$STATUS" -gt 128 ]; then
            echo ""
            echo "Interrupted ($STATUS) - not calling omp. Log: $LOG"
            exit "$STATUS"
        fi
        # Elevation failures are not configuration errors: `nix build
        # --profile` only needs root, and sudo never reaches nh when the
        # credential is missing or declined. There is nothing in the repository
        # for omp to fix, so it gets no run for these.
        if grep -qE 'Failed to set Darwin system profile|sudo: a (terminal|password) is required' "$LOG"; then
            echo ""
            echo "Elevation failed - not a configuration error, so omp is not called."
            echo "Re-run 'just switch' from a terminal and approve the sudo prompt."
            exit "$STATUS"
        fi
        echo ""
        echo "Build log kept at: $LOG"
        if scripts/omp-fix.sh "$LOG" build; then
            echo ""
            echo "omp reports a fix. It is uncommitted: review 'git diff', then re-run 'just switch'."
        fi
        exit "$STATUS"
    fi

    # Send system notification on successful completion
    if command -v terminal-notifier &> /dev/null; then
        # Detach: terminal-notifier can fail to exit even with -timeout, which
        # would leave `just switch` hanging after a successful activation.
        terminal-notifier -title "✅ Nix-Darwin Switch Complete" -message "System configuration updated successfully!" -timeout 5 >/dev/null 2>&1 &
        disown
    elif command -v osascript &> /dev/null; then
        osascript -e 'display notification "System configuration updated successfully!" with title "✅ Nix-Darwin Switch Complete"'
    fi

# Show available system generations
[group('darwin')]
generations:
    {{ DARWIN_GENERATIONS }}

# Rollback to previous generation
[group('darwin')]
rollback:
    {{ DARWIN_ROLLBACK }}

# Clean up old generations older than 30 days
[group('darwin')]
clean:
    {{ CLEAN_30D }}

# Clean up all old generations and optimize the Nix store
# (nh path and fallback both collect everything old, then optimize once)
[group('darwin')]
clean-full:
    {{ CLEAN_ALL }}

# Diff current and new configuration
[group('darwin')]
diff:
    #!/usr/bin/env bash
    set -euo pipefail
    nix build .#darwinConfigurations.{{ HOST }}.system --out-link result-diff
    nvd diff /run/current-system result-diff
