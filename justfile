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

# Run pre-commit hooks on all files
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

# Verify SSD boot layout after nixos-anywhere install
# Returns 0 if valid, 1 if invalid (prints diagnostics)
# TARGET: SSH target (e.g. root@coruscant-installer.local)
# PASSWORD: SSH password (default: installer)
[group('nixos')]
nixos-verify-boot TARGET="" PASSWORD="installer":
    #!/usr/bin/env bash
    set -euo pipefail
    TARGET="{{ TARGET }}"
    if [ -z "$TARGET" ]; then
        TARGET="root@{{ NHOST }}-installer.local"
    fi
    PASSWORD="{{ PASSWORD }}"

    # Build SSH command — try key auth first, fall back to sshpass
    ssh_cmd() {
        if ssh -o StrictHostKeyChecking=no -o BatchMode=yes "$TARGET" "$@" 2>/dev/null; then
            return 0
        elif command -v sshpass &>/dev/null; then
            sshpass -p "$PASSWORD" ssh -o StrictHostKeyChecking=no "$TARGET" "$@"
        else
            echo "ERROR: SSH key auth failed and sshpass not installed"
            echo "Install sshpass: brew install hudochenkov/sshpass/sshpass"
            exit 1
        fi
    }

    echo "Verifying boot layout on $TARGET..."
    FAIL=0

    # Run all checks in a single SSH call to avoid rate limiting
    CHECKS=$(ssh_cmd 'echo "PARTS:"; lsblk -ln -o NAME,SIZE,TYPE /dev/sda 2>/dev/null; echo "FW:"; ls /mnt/boot/firmware/config.txt /mnt/boot/firmware/broadcom/ /mnt/boot/firmware/nixos/default/kernel.img /mnt/boot/firmware/nixos/default/initrd /mnt/boot/firmware/nixos/default/cmdline.txt 2>/dev/null; echo "CONFIG:"; grep -E "^(kernel|os_prefix)=" /mnt/boot/firmware/config.txt 2>/dev/null; echo "STORE:"; test -d /mnt/nix/store && echo "$(ls /mnt/nix/store | wc -l) entries"' || true)
    echo "$CHECKS"

    if ! echo "$CHECKS" | grep -q "part"; then
        echo "FAIL: No partitions found on /dev/sda"
        FAIL=1
    fi
    if ! echo "$CHECKS" | grep -q "config.txt"; then
        echo "FAIL: /mnt/boot/firmware/config.txt not found"
        FAIL=1
    fi
    if ! echo "$CHECKS" | grep -q "kernel=kernel.img"; then
        echo "FAIL: config.txt does not set kernel=kernel.img"
        FAIL=1
    fi
    if ! echo "$CHECKS" | grep -q "os_prefix=nixos/default/"; then
        echo "FAIL: config.txt does not set os_prefix=nixos/default/"
        FAIL=1
    fi
    if ! echo "$CHECKS" | grep -q "kernel.img"; then
        echo "FAIL: kernel.img not found in /mnt/boot/firmware/nixos/default/"
        FAIL=1
    fi
    if ! echo "$CHECKS" | grep -q "initrd"; then
        echo "FAIL: initrd not found in /mnt/boot/firmware/nixos/default/"
        FAIL=1
    fi
    if ! echo "$CHECKS" | grep -qE "[0-9]+ entries"; then
        echo "FAIL: /mnt/nix/store is empty — NixOS not installed"
        FAIL=1
    fi

    if [ "$FAIL" -eq 0 ]; then
        echo "OK: Boot layout verified"
        exit 0
    else
        echo "BOOT LAYOUT VERIFICATION FAILED — not rebooting"
        exit 1
    fi

# One-shot NixOS install on Raspberry Pi from the minimal installer image
# Copies nixos-files/ to target root when that directory exists
# TARGET: optional hostname/IP (default: {{ NHOST }}-installer.local)
# CONFIG: NixOS configuration to install (default: {{ NINSTALL }})
# SKIP_DISK/skip_disk: set to "1" or "true" to skip drive partitioning/formatting (reuse existing layout)
[group('nixos')]
nixos-init TARGET="" CONFIG=NINSTALL:
    #!/usr/bin/env bash
    set -euo pipefail
    EXTRA_FILES_ARGS=()
    if [ -d ./nixos-files ]; then
        EXTRA_FILES_ARGS+=(--extra-files ./nixos-files)
    else
        echo "No ./nixos-files directory found; continuing without extra files."
    fi
    TARGET="{{ TARGET }}"
    if [ -z "$TARGET" ]; then
        TARGET="{{ NHOST }}-installer.local"
    fi
    SKIP_DISK="${SKIP_DISK:-${skip_disk:-0}}"
    if [ "$SKIP_DISK" = "1" ] || [ "$SKIP_DISK" = "true" ]; then
        PHASES="install"
        echo "Skipping disk partitioning (SKIP_DISK=$SKIP_DISK)..."
    else
        PHASES="disko,install"
    fi
    echo "Installing NixOS on $TARGET via nixos-anywhere..."
    echo "(kexec unsupported on Raspberry Pi — skipping)"
    # The installer image is key-only (no root password): ssh reaches root with
    # one of the keys in hosts/rpi-keys.nix, taken from the SSH agent unless
    # NIXOS_INIT_KEY names an identity file.
    #
    # Pinned rev: this tool repartitions the target's disks as root, so it runs
    # an audited commit rather than whatever the default branch is today. Bump
    # deliberately. Update the SHA when bumping.
    NIXOS_ANYWHERE_REV=58132e1d1f813b845382a2aeca4203b18d2ac807
    SSH_ARGS=()
    if [ -n "${NIXOS_INIT_KEY:-}" ]; then
        SSH_ARGS+=(--ssh-option "IdentityFile=$NIXOS_INIT_KEY")
    fi
    nix run "github:nix-community/nixos-anywhere/$NIXOS_ANYWHERE_REV" -- \
      "${EXTRA_FILES_ARGS[@]}" \
      ${SSH_ARGS[@]+"${SSH_ARGS[@]}"} \
      --flake .#{{ CONFIG }} \
      --phases "$PHASES" \
      --build-on remote \
      root@$TARGET

    echo ""
    echo "Install complete. Verifying boot layout..."
    echo ""
    just nixos-verify-boot "root@$TARGET" || {
      echo ""
      echo "Aborting — fix the issue and re-run: just nixos-init"
      exit 1
    }

    echo ""
    echo "Shutting down $TARGET..."
    ssh -o StrictHostKeyChecking=accept-new "root@$TARGET" "shutdown now" || true
    echo "Done. Remove the SD card, then power on the Pi to boot from SSD."

# Convert the dathomir OCI instance from its Oracle platform image (Ubuntu) to
# NixOS in place, then converge it onto the flake configuration.
# Always Free tenancies have custom-image-count = 0, so the built qcow2 cannot be
# imported as a custom image; the instance boots a free platform image instead.
# Safe to re-run — an instance that is already NixOS goes straight to convergence.
# TARGET: optional hostname/IP (default: dathomir)
[group('nixos')]
dathomir-convert TARGET="dathomir":
    ./scripts/dathomir-convert.sh "{{ TARGET }}"

# Build the NixOS configuration for Raspberry Pi
[group('nixos')]
nixos-build:
    #!/usr/bin/env bash
    set -euo pipefail
    nix build .#nixosConfigurations.{{ NHOST }}.config.system.build.toplevel --out-link result-nixos

# Flash a NixOS image to a device (SD card, USB stick, …)
# DEVICE: target whole device, e.g. /dev/disk5 (required; never a partition)
# IMAGE:  optional path to a pre-built image (.img/.iso/.img.zst/.img.gz/.img.xz);
#         when omitted, uses the <NHOST>-sd-image flake config — a CI-built image
#         from result-sd-ci-<host>/ if available, otherwise built locally.
# NHOST:  host whose '-sd-image' config to build/flash (default: {{ NHOST }})
# YES=1:  skip all interactive prompts (non-interactive use)
# VERIFY_ONLY=1: skip the write and just verify the device against the image
[group('nixos')]
nixos-flash DEVICE IMAGE="":
    #!/usr/bin/env bash
    set -euo pipefail
    HOST="{{ NHOST }}"
    DEV="{{ DEVICE }}"
    IMG=""

    # When YES=1, never block on prompts
    auto() { [ "${YES:-0}" = "1" ]; }

    if [ -n "{{ IMAGE }}" ]; then
        # Explicit image path — no build needed
        IMG="{{ IMAGE }}"
        [ -f "$IMG" ] || { echo "ERROR: image not found: $IMG"; exit 1; }
    fi

    if [ -z "$IMG" ]; then
        # Prefer the newest CI-built image for this host, if one exists
        # (find handles any nesting gh run download may produce)
        CI_IMG=""
        CI_IMG_MTIME=0
        while IFS= read -r f; do
            MT=$(stat -f%m "$f" 2>/dev/null || stat -c%Y "$f")
            if [ "$MT" -gt "$CI_IMG_MTIME" ]; then
                CI_IMG="$f"
                CI_IMG_MTIME="$MT"
            fi
        done < <(find "result-sd-ci-$HOST" -name '*.img.zst' -type f 2>/dev/null)
        if [ -n "$CI_IMG" ]; then
            echo "Found CI-built image: $CI_IMG"
            # Stale check: prefer rebuilding when the image predates the latest commit or flake.lock
            LAST_CHANGE=0
            [ -f flake.lock ] && LAST_CHANGE=$(stat -f%m flake.lock 2>/dev/null || stat -c%Y flake.lock)
            HEAD_TIME=$(git log -1 --format=%ct 2>/dev/null || echo 0)
            [ "$HEAD_TIME" -gt "$LAST_CHANGE" ] && LAST_CHANGE=$HEAD_TIME
            if [ "$CI_IMG_MTIME" -lt "$LAST_CHANGE" ]; then
                echo "⚠️  It is older than the latest commit/flake.lock — config may have changed since it was built."
                if auto; then
                    IMG="$CI_IMG"
                else
                    read -p "Use it anyway? [y/N] " -r
                    [[ $REPLY =~ ^[Yy]$ ]] && IMG="$CI_IMG"
                fi
            else
                if auto; then
                    IMG="$CI_IMG"
                else
                    read -p "Use this image instead of building locally? [Y/n] " -r
                    [[ $REPLY =~ ^[Nn]$ ]] || IMG="$CI_IMG"
                fi
            fi
        fi
    fi

    if [ -z "$IMG" ]; then
        echo "Building SD image for $HOST locally..."
        nix build ".#nixosConfigurations.$HOST-sd-image.config.system.build.sdImage" --out-link "result-sd-$HOST"
        IMG="$(find "result-sd-$HOST" -name '*.img.zst' -type f -print -quit)"
    fi
    if [ -z "$IMG" ] || [ ! -s "$IMG" ]; then
        echo "ERROR: no usable image found ($IMG)"
        exit 1
    fi
    if [ ! -e "$DEV" ]; then
        echo "ERROR: Device $DEV does not exist."
        exit 1
    fi

    # Refuse partitions: raw-writing a partition can leave the partition table and
    # boot metadata inconsistent. On macOS, require the canonical whole-disk path
    # (for example /dev/disk5) and use its raw counterpart (/dev/rdisk5) below.
    DEVICE_SIZE=""
    if [ "$(uname)" = "Darwin" ]; then
        if [[ ! "$DEV" =~ ^/dev/disk[0-9]+$ ]]; then
            echo "ERROR: On macOS DEVICE must be a whole disk such as /dev/disk5 (not a partition or /dev/rdisk path)."
            exit 1
        fi
        if ! DISK_INFO="$(diskutil info "$DEV" 2>/dev/null)"; then
            echo "ERROR: Could not inspect $DEV with diskutil."
            exit 1
        fi
        if ! grep -Eq '^[[:space:]]*Whole:[[:space:]]+Yes' <<<"$DISK_INFO"; then
            echo "ERROR: $DEV is not a whole disk; refusing to overwrite it."
            exit 1
        fi
        DEVICE_SIZE="$(diskutil info -plist "$DEV" 2>/dev/null | plutil -extract TotalSize raw - 2>/dev/null || true)"
    elif command -v blockdev >/dev/null 2>&1; then
        DEVICE_SIZE="$(blockdev --getsize64 "$DEV" 2>/dev/null || true)"
    fi

    # Decompress before unmounting so every failure happens while the card is still
    # mounted. The temporary file is the exact byte stream that gets written/verified.
    TEMP_IMG=""
    case "$IMG" in
        *.zst) TEMP_IMG="/tmp/nixos-flash-$HOST-$$.img"; unzstd -d -f "$IMG" -o "$TEMP_IMG" ;;
        *.gz)  TEMP_IMG="/tmp/nixos-flash-$HOST-$$.img"; gzip -d -c "$IMG" > "$TEMP_IMG" ;;
        *.xz)  TEMP_IMG="/tmp/nixos-flash-$HOST-$$.img"; xz -d -c "$IMG" > "$TEMP_IMG" ;;
    esac
    IMG_FILE="${TEMP_IMG:-$IMG}"
    IMG_SIZE=$(stat -f%z "$IMG_FILE" 2>/dev/null || stat -c%s "$IMG_FILE")
    if [[ "$DEVICE_SIZE" =~ ^[0-9]+$ ]] && [ "$IMG_SIZE" -gt "$DEVICE_SIZE" ]; then
        echo "ERROR: Image is $IMG_SIZE bytes, but $DEV is only $DEVICE_SIZE bytes."
        rm -f "$TEMP_IMG"
        exit 1
    fi

    echo "About to overwrite $DEV with $IMG ($(du -h "$IMG" | cut -f1)); writing $IMG_SIZE bytes"
    if ! auto; then
        read -p "Type '$DEV' to continue: " -r CONFIRM
        if [ "$CONFIRM" != "$DEV" ]; then
            echo "Aborted."
            rm -f "$TEMP_IMG"
            exit 1
        fi
    fi

    # macOS auto-mounts SD card volumes. Do not continue if they cannot be
    # unmounted: writing through a mounted filesystem can corrupt the card.
    if [ "$(uname)" = "Darwin" ]; then
        if ! diskutil unmountDisk "$DEV" 2>/dev/null; then
            echo "Normal unmount failed; trying a forced unmount..."
            sudo diskutil unmountDisk force "$DEV"
        fi
    fi

    # macOS's BSD dd does not support GNU's status=progress/conv=fsync flags.
    # Prefer gdd or pv when installed. With only native dd, send SIGINFO every
    # five seconds so a large SD-card write does not look stalled.
    mac_dd_with_progress() {
        local input="$1"
        local output="$2"
        local count="${3:-}"

        if command -v gdd >/dev/null 2>&1; then
            echo "Using gdd with live progress..."
            if [ -n "$count" ]; then
                sudo gdd if="$input" of="$output" bs=4M count="$count" status=progress
            else
                sudo gdd if="$input" of="$output" bs=4M status=progress conv=fsync
            fi
        elif command -v pv >/dev/null 2>&1; then
            echo "Using pv with live progress..."
            if [ -n "$count" ]; then
                sudo dd if="$input" bs=4m count="$count" | pv -s "$IMG_SIZE" | sudo tee "$output" >/dev/null
            else
                pv -s "$IMG_SIZE" "$input" | sudo dd of="$output" bs=4m
            fi
        else
            echo "Using macOS dd; progress updates will be printed every 5 seconds."
            if [ -n "$count" ]; then
                sudo dd if="$input" bs=4m count="$count" of="$output" &
            else
                sudo dd if="$input" of="$output" bs=4m &
            fi
            DD_PID=$!
            START_TIME=$(date +%s)
            while kill -0 "$DD_PID" 2>/dev/null; do
                sleep 5
                if kill -0 "$DD_PID" 2>/dev/null; then
                    kill -INFO "$DD_PID" 2>/dev/null || true
                    ELAPSED=$(( $(date +%s) - START_TIME ))
                    echo "Still writing/reading... ${ELAPSED}s elapsed"
                fi
            done
            wait "$DD_PID"
        fi
    }

    if [ "${VERIFY_ONLY:-0}" = "1" ]; then
        echo "VERIFY_ONLY=1 — skipping write; verifying existing device content against the image..."
    else
        if [ "$(uname)" = "Darwin" ]; then
            WDEVICE="${DEV/\/dev\/disk/\/dev\/rdisk}"
            echo "Writing $IMG_SIZE bytes to $WDEVICE..."
            mac_dd_with_progress "$IMG_FILE" "$WDEVICE"
        else
            echo "Writing $IMG_SIZE bytes to $DEV..."
            sudo dd if="$IMG_FILE" of="$DEV" bs=4M status=progress conv=fsync
        fi
        sync
        echo "Raw write complete; ensuring $DEV is unmounted before read-back verification..."
    fi

    # Disk Arbitration can notice the new partition table while dd is running and
    # remount the image's partitions. Unmount again before opening the device for
    # verification, otherwise macOS may report "Device not configured" mid-read.
    if [ "$(uname)" = "Darwin" ]; then
        diskutil unmountDisk "$DEV" >/dev/null 2>&1 \
            || sudo diskutil unmountDisk force "$DEV" >/dev/null 2>&1 \
            || true
        if ! diskutil info "$DEV" >/dev/null 2>&1; then
            echo "❌ macOS no longer sees $DEV after writing. The card or reader may have disconnected."
            echo "Check it with: diskutil list"
            rm -f "$TEMP_IMG"
            exit 1
        fi
    fi

    echo ""
    echo "Verifying flash (full-image checksum)..."
    sync
    RDEVICE="$DEV"
    [ "$(uname)" = "Darwin" ] && RDEVICE="${DEV/\/dev\/disk/\/dev\/rdisk}"
    IMG_HASH=$(shasum -a 256 "$IMG_FILE" | awk '{print $1}')
    BLOCK_SIZE=4194304
    COUNT=$(( (IMG_SIZE + BLOCK_SIZE - 1) / BLOCK_SIZE ))
    echo "Hashing first $IMG_SIZE bytes of $RDEVICE (reads the whole image)..."
    # Read to a temp file instead of a pipe: dd's exit status and the actual
    # byte count stay visible, so a flaky reader that errors mid-read can't
    # silently produce a truncated hash (previously hidden by 2>/dev/null with
    # pipefail off — it read ~1.5GB, hashed that, and reported a false mismatch).
    VERIFY_FILE="/tmp/nixos-flash-verify-$$.img"
    echo "Reading back $IMG_SIZE bytes from $RDEVICE..."
    if [ "$(uname)" = "Darwin" ]; then
        if ! mac_dd_with_progress "$RDEVICE" "$VERIFY_FILE" "$COUNT"; then
            sudo rm -f "$VERIFY_FILE"
            echo "Raw-device read-back failed; retrying once through buffered $DEV..."
            if ! mac_dd_with_progress "$DEV" "$VERIFY_FILE" "$COUNT"; then
                echo "❌ Read-back failed — the device could not be read (the card or reader may be failing/disconnected)."
                echo "Check it with: diskutil list && diskutil info $DEV"
                sudo rm -f "$VERIFY_FILE"
                rm -f "$TEMP_IMG"
                exit 1
            fi
        fi
    elif ! sudo dd if="$RDEVICE" bs=4m count="$COUNT" of="$VERIFY_FILE" 2>&1; then
        echo "❌ Read-back failed — the device could not be read (flaky reader or card?)."
        sudo rm -f "$VERIFY_FILE"
        rm -f "$TEMP_IMG"
        exit 1
    fi
    VERIFY_SIZE=$(stat -f%z "$VERIFY_FILE" 2>/dev/null || stat -c%s "$VERIFY_FILE")
    if [ "$VERIFY_SIZE" -lt "$IMG_SIZE" ]; then
        echo "❌ Read-back too short: got $VERIFY_SIZE bytes, expected $IMG_SIZE — device read is unreliable."
        sudo rm -f "$VERIFY_FILE"
        rm -f "$TEMP_IMG"
        exit 1
    fi
    # dd rounds up to 4M blocks; hash only the exact image size (the verify file
    # is root-owned, so no mv/rm without sudo — pipe through head instead)
    DEV_HASH=$(head -c "$IMG_SIZE" "$VERIFY_FILE" | shasum -a 256 | awk '{print $1}')
    sudo rm -f "$VERIFY_FILE"
    echo "Image  (sha256): $IMG_HASH"
    echo "Device (sha256): $DEV_HASH"
    if [ "$IMG_HASH" = "$DEV_HASH" ]; then
        echo "✅ Flash verified successfully!"
        [ -n "$TEMP_IMG" ] && rm -f "$TEMP_IMG"
    else
        echo "❌ Verification FAILED — device content does not match the image!"
        [ -n "$TEMP_IMG" ] && rm -f "$TEMP_IMG"
        exit 1
    fi

# Build SD image via GitHub Actions and download it
# NHOST: host to build (default: {{ NHOST }}; must have a '-sd-image' variant)
[group('nixos')]
nixos-build-ci:
    #!/usr/bin/env bash
    set -euo pipefail
    if ! command -v gh &> /dev/null; then
        echo "gh (GitHub CLI) is required. Install it with: brew install gh"
        exit 1
    fi
    HOST="{{ NHOST }}"
    PREVIOUS_RUN_ID=$(gh run list \
      --workflow build-sd-image.yml \
      --branch main \
      --event workflow_dispatch \
      --limit 1 \
      --json databaseId \
      --jq '.[0].databaseId // empty')
    echo "Triggering CI build for $HOST..."
    gh workflow run build-sd-image.yml --ref main --field host="$HOST"
    echo "Waiting for GitHub to create the workflow run..."
    RUN_ID=""
    for _ in {1..12}; do
        RUN_ID=$(gh run list \
          --workflow build-sd-image.yml \
          --branch main \
          --event workflow_dispatch \
          --limit 1 \
          --json databaseId \
          --jq '.[0].databaseId // empty')
        if [ -n "$RUN_ID" ] && [ "$RUN_ID" != "$PREVIOUS_RUN_ID" ]; then
            break
        fi
        sleep 5
    done
    if [ -z "$RUN_ID" ]; then
        echo "ERROR: No workflow_dispatch run found for build-sd-image.yml on main."
        exit 1
    elif [ "$RUN_ID" = "$PREVIOUS_RUN_ID" ]; then
        echo "ERROR: Timed out waiting for a new build-sd-image.yml run."
        exit 1
    fi
    echo "Run ID: $RUN_ID"
    echo "Waiting for build to complete (native arm64 runner, ~10-30 min)..."
    gh run watch "$RUN_ID" --exit-status
    # Artifact name embeds the commit SHA the image was built from
    SHA=$(gh run view "$RUN_ID" --json headSha --jq '.headSha')
    CI_DIR="result-sd-ci-$HOST"
    echo "Downloading artifact nixos-sd-image-$HOST-$SHA..."
    [ -d "$CI_DIR" ] && rm -rf "$CI_DIR"
    gh run download "$RUN_ID" --name "nixos-sd-image-$HOST-$SHA" --dir "$CI_DIR"
    echo "Image saved to $CI_DIR/"

# Build the SD image via GitHub Actions, download it, and flash it locally
# DEVICE: target whole device, e.g. /dev/disk5 (required)
# NHOST: host to build and flash (default: {{ NHOST }})
[group('nixos')]
nixos-build-ci-flash DEVICE:
    #!/usr/bin/env bash
    set -euo pipefail
    echo "Building and downloading the {{ NHOST }} SD image via GitHub Actions..."
    NHOST="{{ NHOST }}" just nixos-build-ci
    echo "Flashing the downloaded {{ NHOST }} image to {{ DEVICE }}..."
    NHOST="{{ NHOST }}" just nixos-flash "{{ DEVICE }}"

# Build the NixOS configuration without activating
# TARGET: hostname or IP (default: {{ NHOST }}.local, e.g. just nixos-remote-build 10.0.0.2)
# Builds on {{ BUILD_HOST }} by default (see BUILD_HOST above), not on the target, so the
# heavy compile never runs on the Pi's USB root. Run it ahead of a deploy at a quiet
# moment: the closure is then cached and nixos-deploy only has to copy and activate.
[group('nixos')]
nixos-remote-build TARGET="":
    #!/usr/bin/env bash
    set -euo pipefail
    TARGET="{{ TARGET }}"
    if [ -z "$TARGET" ]; then
        TARGET="{{ NHOST }}.local"
    fi
    BUILD_HOST="{{ BUILD_HOST }}"
    build_here=0
    case "$BUILD_HOST" in
        here)
            # Build on this machine (a CI runner) and copy the closure: no remote
            # builder, so the target never compiles.
            build_here=1
            BUILD_HOST="this machine"
            ;;
        local) BUILD_HOST="$TARGET" ;;
    esac
    export NIX_SSHOPTS="${NIX_SSHOPTS:+$NIX_SSHOPTS }-4"
    echo "building {{ NHOST }} on $BUILD_HOST, activating on $TARGET"
    if [ "$build_here" -eq 1 ]; then
        nix run nixpkgs#nixos-rebuild -- build --flake .#{{ NHOST }} --target-host "root@$TARGET"
    else
        nix run nixpkgs#nixos-rebuild -- build --flake .#{{ NHOST }} --target-host "root@$TARGET" --build-host "root@$BUILD_HOST"
    fi

# Build then activate on a remote NixOS host via SSH
# TARGET: hostname or IP (default: {{ NHOST }}.local, e.g. just nixos-deploy 10.0.0.2)
#
# Build and switch run as separate steps so the host is not restarting all its
# services (HA, zigbee2mqtt, esphome, ...) while still compiling. Activation
# runs detached via systemd-run as root, so an SSH drop (e.g. sshd restarting
# during switch) does not kill it; no --elevate=sudo needed since the SSH
# user is root (the sudo wrapper previously failed with a misleading
# password/exit-4 error and added fragility).
[group('nixos')]
nixos-deploy TARGET="":
    #!/usr/bin/env bash
    set -euo pipefail
    just nixos-remote-build "{{ TARGET }}"
    TARGET="{{ TARGET }}"
    if [ -z "$TARGET" ]; then
        TARGET="{{ NHOST }}.local"
    fi
    export NIX_SSHOPTS="${NIX_SSHOPTS:+$NIX_SSHOPTS }-4"
    read -r -a ssh_opts <<<"$NIX_SSHOPTS"

    BUILD_HOST="{{ BUILD_HOST }}"
    build_here=0
    case "$BUILD_HOST" in
        here) build_here=1 ;;
        local) BUILD_HOST="$TARGET" ;;
    esac

    # The switch restarts sshd, which drops this connection, so nixos-rebuild exits
    # non-zero even when the activation (run detached via systemd-run) completed.
    # A non-zero exit is therefore not by itself a failure: ask the host what it is
    # actually running instead of trusting that code.
    switch_status=0
    if [ "$build_here" -eq 1 ]; then
        nix run nixpkgs#nixos-rebuild -- switch --flake .#{{ NHOST }} --target-host "root@$TARGET" || switch_status=$?
    else
        nix run nixpkgs#nixos-rebuild -- switch --flake .#{{ NHOST }} --target-host "root@$TARGET" --build-host "root@$BUILD_HOST" || switch_status=$?
    fi

    if [ "$switch_status" -ne 0 ]; then
        echo "switch exited $switch_status — checking the host's state before calling it a failure"
        sleep 5
        running=$(ssh -o BatchMode=yes "${ssh_opts[@]}" root@"$TARGET" 'readlink -f /run/current-system')
        # Compare against the generation *this flake builds*, not against the host's
        # own profile. `/run/current-system == /nix/var/nix/profiles/system` is also
        # true when the switch never ran at all, so it reported success on a deploy
        # that changed nothing (coruscant, 2026-10-23: ssh dropped with 255, the new
        # generation was never activated, and this branch still exited 0).
        expected=$(nix eval --raw .#nixosConfigurations.{{ NHOST }}.config.system.build.toplevel)
        if [ "$running" = "$expected" ]; then
            echo "verified: the host is running the generation this flake builds ($running)"
        else
            echo "ERROR: switch did not take — host runs $running, flake builds $expected" >&2
            exit 1
        fi
    fi

# Show NixOS generations on remote host
# TARGET: hostname or IP (default: {{ NHOST }}.local, e.g. just nixos-generations dathomir-1)
[group('nixos')]
nixos-generations TARGET="":
    #!/usr/bin/env bash
    set -euo pipefail
    TARGET="{{ TARGET }}"
    if [ -z "$TARGET" ]; then
        TARGET="{{ NHOST }}.local"
    fi
    export NIX_SSHOPTS="${NIX_SSHOPTS:+$NIX_SSHOPTS }-4"
    nix run nixpkgs#nixos-rebuild -- --list-generations --flake .#{{ NHOST }} --target-host root@$TARGET

# Rollback NixOS on remote host
# TARGET: hostname or IP (default: {{ NHOST }}.local)
[group('nixos')]
nixos-rollback TARGET="":
    #!/usr/bin/env bash
    set -euo pipefail
    TARGET="{{ TARGET }}"
    if [ -z "$TARGET" ]; then
        TARGET="{{ NHOST }}.local"
    fi
    export NIX_SSHOPTS="${NIX_SSHOPTS:+$NIX_SSHOPTS }-4"
    nix run nixpkgs#nixos-rebuild -- --rollback --flake .#{{ NHOST }} --target-host root@$TARGET

# Tail Home Assistant logs on remote NixOS host via journalctl
# FILTER: optional grep pattern (e.g., "error|recorder|bluetooth")
# LINES: number of lines to show (default: 50)
[group('nixos')]
hass-logs FILTER="" LINES="50":
    #!/usr/bin/env bash
    set -euo pipefail
    CMD="journalctl -flu podman-home-assistant.service -n {{ LINES }} --no-hostname --output cat 2>&1"
    if [ -n "{{ FILTER }}" ]; then
        # Quote the filter so special characters survive the remote shell
        CMD="$CMD | grep -iE $(printf '%q' '{{ FILTER }}')"
    fi
    ssh -4 root@{{ NHOST }}.local "$CMD"

# Show available system generations
[group('darwin')]
generations:
    {{ DARWIN_GENERATIONS }}

# Rollback to previous generation
[group('darwin')]
rollback:
    {{ DARWIN_ROLLBACK }}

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

# List objects in the configured Cloudflare R2 bucket
[group('r2')]
r2-list PREFIX="":
    #!/usr/bin/env bash
    set -euo pipefail
    R2_PREFIX="{{ PREFIX }}" sops exec-env secrets/cloudflare.yaml bash <<'SCRIPT'
    set -euo pipefail
    prefix="${R2_PREFIX:-}"
    endpoint="$(printenv 'cloudflare-endpoint')"
    bucket="$(printenv 'cloudflare-bucket-name')"
    export AWS_ACCESS_KEY_ID="$(printenv 'cloudflare-access-key-id')"
    export AWS_SECRET_ACCESS_KEY="$(printenv 'cloudflare-secret-access-key')"
    export AWS_DEFAULT_REGION=auto

    args=(
      --endpoint-url "$endpoint"
      s3api list-objects-v2
      --bucket "$bucket"
      --no-cli-pager
      --output json
    )
    if [[ -n "$prefix" ]]; then
      args+=(--prefix "$prefix")
    fi
    if ! command -v jq >/dev/null 2>&1; then
      echo "ERROR: jq is required to format object sizes. Install it with: brew install jq" >&2
      exit 1
    fi
    aws "${args[@]}" | jq -r '
      ["Key", "Size (MB)", "Last Modified"],
      (.Contents[]? | [.Key, ((.Size / 1000000) * 100 | round / 100), .LastModified])
      | @tsv
    ' | column -t -s $'\t'
    SCRIPT

# Backup the sops age editing key to 1Password as a document
[group('secrets')]
backup-key:
    #!/usr/bin/env bash
    set -euo pipefail
    KEYFILE="$HOME/.config/sops/admin-keys.txt"
    if [ ! -f "$KEYFILE" ]; then
        echo "ERROR: Editing key not found at $KEYFILE. Run 'just init-sops' first."
        exit 1
    fi
    if ! command -v op &> /dev/null; then
        echo "ERROR: 1Password CLI (op) is required. Install it via: brew install 1password-cli"
        exit 1
    fi
    echo "Storing age editing key in 1Password..."
    op document create "$KEYFILE" --title "sops-nix age default key" --tags "sops-nix,age-key"
    echo "Done. The key can be restored from 1Password if needed."

# Edit sops-encrypted secrets in $EDITOR using the admin editing key
[group('secrets')]
edit-secrets FILE="secrets/endor.yaml":
    #!/usr/bin/env bash
    set -euo pipefail
    if [ ! -f "{{ FILE }}" ]; then
        echo "File not found: {{ FILE }}"
        exit 1
    fi
    # Decrypting for edits uses the admin editing key, not this machine's
    # host decryption key.
    export SOPS_AGE_KEY_FILE="$HOME/.config/sops/admin-keys.txt"
    nix shell nixpkgs#sops nixpkgs#age -c sops "{{ FILE }}"

# Generate a post-quantum age editing (admin) key for sops (idempotent — skips
# if key exists). Uses age 1.3's ML-KEM-768 + X25519 hybrid recipients.
[group('secrets')]
init-sops:
    #!/usr/bin/env bash
    set -euo pipefail
    KEYFILE=~/.config/sops/admin-keys.txt
    mkdir -p "$(dirname "$KEYFILE")"
    if [ -f "$KEYFILE" ]; then
        echo "Age editing key already exists at $KEYFILE"
        echo "Public key:"
        grep "^# public key:" "$KEYFILE"
    else
        nix shell nixpkgs#age -c age-keygen -pq -o "$KEYFILE"
        echo ""
        echo "Age editing key created at $KEYFILE"
        echo "Add this public key to every creation rule in .sops.yaml:"
        grep "^# public key:" "$KEYFILE"
    fi

# Install a host's sops age private key onto a remote NixOS host over SSH.
# Prefers the post-quantum key (1Password document "<host> (PQ)", then
# ~/.config/sops/age/pq/<host>.txt), falling back to the legacy X25519 key.
# Appends the identity instead of replacing the file, so the host keeps its old
# key for rollback generations until they are pruned.
# Example: just install-sops-key coruscant root@coruscant.local
[group('secrets')]
install-sops-key HOST TARGET:
    #!/usr/bin/env bash
    set -euo pipefail
    if [ -z "{{ TARGET }}" ]; then
        echo "ERROR: TARGET required, e.g. root@coruscant.local"
        exit 1
    fi
    if command -v op >/dev/null 2>&1 \
        && op document get "sops-nix age key - {{ HOST }} (PQ)" --out /tmp/sops-host-key.$$ 2>/dev/null \
        && [ -s /tmp/sops-host-key.$$ ]; then
        KEYFILE=/tmp/sops-host-key.$$
        trap 'rm -f /tmp/sops-host-key.$$' EXIT
        echo "Using PQ key from 1Password"
    elif [ -f "$HOME/.config/sops/age/pq/{{ HOST }}.txt" ]; then
        KEYFILE="$HOME/.config/sops/age/pq/{{ HOST }}.txt"
        echo "Using local PQ key file ($KEYFILE)"
    elif command -v op >/dev/null 2>&1 \
        && op document get "sops-nix age key - {{ HOST }}" --out /tmp/sops-host-key.$$ 2>/dev/null \
        && [ -s /tmp/sops-host-key.$$ ]; then
        KEYFILE=/tmp/sops-host-key.$$
        trap 'rm -f /tmp/sops-host-key.$$' EXIT
        echo "Using legacy key from 1Password"
    elif [ -f "$HOME/.config/sops/age/host-keys/{{ HOST }}.txt" ]; then
        KEYFILE="$HOME/.config/sops/age/host-keys/{{ HOST }}.txt"
        echo "Using legacy local key file ($KEYFILE)"
    else
        echo "ERROR: No key found for {{ HOST }} in 1Password or ~/.config/sops/age/"
        exit 1
    fi
    IDENTITY=$(grep -m1 '^AGE-SECRET-KEY' "$KEYFILE")
    if [ -z "$IDENTITY" ]; then
        echo "ERROR: $KEYFILE has no age identity"
        exit 1
    fi
    ssh "{{ TARGET }}" 'mkdir -p /var/lib/sops-nix && chmod 700 /var/lib/sops-nix'
    if printf '%s\n' "$IDENTITY" | ssh "{{ TARGET }}" 'grep -qF -f - /var/lib/sops-nix/key.txt 2>/dev/null'; then
        echo "Identity already installed on {{ TARGET }}"
    else
        { printf '\n'; printf '%s\n' "$IDENTITY"; } | ssh "{{ TARGET }}" 'cat >> /var/lib/sops-nix/key.txt && chmod 600 /var/lib/sops-nix/key.txt'
        echo "Appended identity to /var/lib/sops-nix/key.txt on {{ TARGET }}"
    fi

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
