# NixOS recipes (imported by ../justfile).

# Verify SSD boot layout after nixos-anywhere install
# Returns 0 if valid, 1 if invalid (prints diagnostics)
# TARGET: SSH target (e.g. root@coruscant-installer.local)
# The installer image is key-only (no root password); ensure a matching key from
# hosts/ssh-keys.nix is in your SSH agent (or set NIXOS_INIT_KEY).
[group('nixos')]
nixos-verify-boot TARGET="":
    #!/usr/bin/env bash
    set -euo pipefail
    TARGET="{{ TARGET }}"
    if [ -z "$TARGET" ]; then
        TARGET="root@{{ NHOST }}-installer.local"
    fi

    SSH_ARGS=(-o StrictHostKeyChecking=accept-new -o BatchMode=yes)
    if [ -n "${NIXOS_INIT_KEY:-}" ]; then
        SSH_ARGS+=(-o "IdentityFile=$NIXOS_INIT_KEY")
    fi
    ssh_cmd() {
        ssh "${SSH_ARGS[@]}" "$TARGET" "$@"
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
    fi
    # The secrets files are PQ-only: the staged identity must be post-quantum or
    # the host cannot decrypt them at first activation. Catch a missing or legacy
    # key here instead of after the install.
    KEY_FILE=./nixos-files/var/lib/sops-nix/key.txt
    if [ ! -f "$KEY_FILE" ] || ! grep -q '^AGE-SECRET-KEY-PQ-' "$KEY_FILE"; then
        echo "ERROR: $KEY_FILE is missing or not a post-quantum age identity." >&2
        echo "       Stage the host's PQ key first: just stage-sops-key {{ NHOST }}" >&2
        exit 1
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
    # one of the keys in hosts/ssh-keys.nix, taken from the SSH agent unless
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
    VERIFY_FILE=""
    cleanup() {
        [ -n "$TEMP_IMG" ] && rm -f "$TEMP_IMG"
        if [ -n "$VERIFY_FILE" ] && [ -e "$VERIFY_FILE" ]; then
            sudo rm -f "$VERIFY_FILE" 2>/dev/null || rm -f "$VERIFY_FILE" 2>/dev/null || true
        fi
    }
    trap cleanup EXIT
    case "$IMG" in
        *.zst) TEMP_IMG="$(mktemp -t "nixos-flash-${HOST}.XXXXXX")"; unzstd -d -f "$IMG" -o "$TEMP_IMG" ;;
        *.gz)  TEMP_IMG="$(mktemp -t "nixos-flash-${HOST}.XXXXXX")"; gzip -d -c "$IMG" > "$TEMP_IMG" ;;
        *.xz)  TEMP_IMG="$(mktemp -t "nixos-flash-${HOST}.XXXXXX")"; xz -d -c "$IMG" > "$TEMP_IMG" ;;
    esac
    IMG_FILE="${TEMP_IMG:-$IMG}"
    IMG_SIZE=$(stat -f%z "$IMG_FILE" 2>/dev/null || stat -c%s "$IMG_FILE")
    if [[ "$DEVICE_SIZE" =~ ^[0-9]+$ ]] && [ "$IMG_SIZE" -gt "$DEVICE_SIZE" ]; then
        echo "ERROR: Image is $IMG_SIZE bytes, but $DEV is only $DEVICE_SIZE bytes."
        exit 1
    fi

    echo "About to overwrite $DEV with $IMG ($(du -h "$IMG" | cut -f1)); writing $IMG_SIZE bytes"
    if ! auto; then
        read -p "Type '$DEV' to continue: " -r CONFIRM
        if [ "$CONFIRM" != "$DEV" ]; then
            echo "Aborted."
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
    VERIFY_FILE="$(mktemp -t "nixos-flash-verify.XXXXXX")"
    echo "Reading back $IMG_SIZE bytes from $RDEVICE..."
    if [ "$(uname)" = "Darwin" ]; then
        if ! mac_dd_with_progress "$RDEVICE" "$VERIFY_FILE" "$COUNT"; then
            sudo rm -f "$VERIFY_FILE"
            echo "Raw-device read-back failed; retrying once through buffered $DEV..."
            if ! mac_dd_with_progress "$DEV" "$VERIFY_FILE" "$COUNT"; then
                echo "❌ Read-back failed — the device could not be read (the card or reader may be failing/disconnected)."
                echo "Check it with: diskutil list && diskutil info $DEV"
                exit 1
            fi
        fi
    elif ! sudo dd if="$RDEVICE" bs=4m count="$COUNT" of="$VERIFY_FILE" 2>&1; then
        echo "❌ Read-back failed — the device could not be read (flaky reader or card?)."
        exit 1
    fi
    VERIFY_SIZE=$(stat -f%z "$VERIFY_FILE" 2>/dev/null || stat -c%s "$VERIFY_FILE")
    if [ "$VERIFY_SIZE" -lt "$IMG_SIZE" ]; then
        echo "❌ Read-back too short: got $VERIFY_SIZE bytes, expected $IMG_SIZE — device read is unreliable."
        exit 1
    fi
    # dd rounds up to 4M blocks; hash only the exact image size (the verify file
    # is root-owned, so no mv/rm without sudo — pipe through head instead)
    DEV_HASH=$(head -c "$IMG_SIZE" "$VERIFY_FILE" | shasum -a 256 | awk '{print $1}')
    sudo rm -f "$VERIFY_FILE"
    VERIFY_FILE=""
    echo "Image  (sha256): $IMG_HASH"
    echo "Device (sha256): $DEV_HASH"
    if [ "$IMG_HASH" = "$DEV_HASH" ]; then
        echo "✅ Flash verified successfully!"
    else
        echo "❌ Verification FAILED — device content does not match the image!"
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
    TARGET="{{ TARGET }}"
    if [ -z "$TARGET" ]; then
        TARGET="{{ NHOST }}.local"
    fi
    export NIX_SSHOPTS="${NIX_SSHOPTS:+$NIX_SSHOPTS }-4"
    read -r -a ssh_opts <<<"$NIX_SSHOPTS"

    # Preflight: every secrets file is encrypted to post-quantum (age1pq)
    # recipients only, so a host whose /var/lib/sops-nix/key.txt still holds only
    # a legacy X25519 identity cannot decrypt them and activation fails after the
    # switch. Catch that before building (threepio, 2026-12: offline with only
    # its legacy key while its files are PQ-only).
    pq_check=0
    ssh -o BatchMode=yes "${ssh_opts[@]}" root@"$TARGET" \
        'grep -q "^AGE-SECRET-KEY-PQ-" /var/lib/sops-nix/key.txt 2>/dev/null' || pq_check=$?
    if [ "$pq_check" -eq 1 ]; then
        echo "ERROR: root@$TARGET has no post-quantum SOPS identity in /var/lib/sops-nix/key.txt." >&2
        echo "       Install it first: just install-sops-key {{ NHOST }} root@$TARGET" >&2
        exit 1
    elif [ "$pq_check" -ne 0 ]; then
        echo "ERROR: cannot SSH to root@$TARGET to verify its SOPS key (ssh exited $pq_check)." >&2
        exit 1
    fi

    just nixos-remote-build "{{ TARGET }}"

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
