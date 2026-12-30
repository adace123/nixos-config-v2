# Secrets recipes (imported by ../justfile).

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

# Re-encrypt the post-quantum SOPS key backup to the PQ admin recipient.
# The original backup was encrypted to the legacy X25519 admin key, which is
# deprecated (and harvest-now/decrypt-later exposed) — this writes a fresh
# archive under the admin_pq recipient, verifies it decrypts with the PQ admin
# key, and deletes the superseded backups.
[group('secrets')]
backup-sops-pq:
    #!/usr/bin/env bash
    set -euo pipefail
    ADMIN_PQ=$(awk '/&admin_pq /{print $3; exit}' .sops.yaml)
    if [ -z "$ADMIN_PQ" ]; then
        echo "ERROR: no admin_pq anchor in .sops.yaml" >&2
        exit 1
    fi
    case "$ADMIN_PQ" in
        age1pq*) ;;
        *) echo "ERROR: admin_pq is not a post-quantum recipient" >&2; exit 1 ;;
    esac
    umask 077
    OUT="$HOME/.config/sops/age/pq-backup-$(date +%Y-%m-%d).tar.age"
    tar -czf - -C "$HOME/.config/sops" age/pq admin-keys.txt age/keys.txt \
        | nix shell nixpkgs#age -c age -r "$ADMIN_PQ" > "$OUT"
    # Verify the archive decrypts with the PQ admin key before dropping the
    # superseded backups (list only — never print key material).
    nix shell nixpkgs#age -c age -d -i "$HOME/.config/sops/admin-keys.txt" "$OUT" \
        | tar -tzf - >/dev/null
    # Rotation: once the new archive verifies, the older ones (encrypted to the
    # legacy X25519 admin key) are dead weight and an exposure.
    find "$(dirname "$OUT")" -maxdepth 1 -name 'pq-backup-*.tar.age' \
        ! -name "$(basename "$OUT")" -print -delete
    echo "Wrote and verified $OUT (PQ recipient ${ADMIN_PQ:0:16}...)"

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
    umask 077
    KEYTMP=""
    cleanup() { [ -n "$KEYTMP" ] && rm -f "$KEYTMP"; }
    trap cleanup EXIT
    if command -v op >/dev/null 2>&1 \
        && KEYTMP="$(mktemp -t sops-host-key.XXXXXX)" \
        && op document get "sops-nix age key - {{ HOST }} (PQ)" --out "$KEYTMP" 2>/dev/null \
        && [ -s "$KEYTMP" ]; then
        KEYFILE="$KEYTMP"
        echo "Using PQ key from 1Password"
    elif [ -f "$HOME/.config/sops/age/pq/{{ HOST }}.txt" ]; then
        KEYFILE="$HOME/.config/sops/age/pq/{{ HOST }}.txt"
        echo "Using local PQ key file ($KEYFILE)"
    elif command -v op >/dev/null 2>&1 \
        && { [ -n "$KEYTMP" ] || KEYTMP="$(mktemp -t sops-host-key.XXXXXX)"; } \
        && op document get "sops-nix age key - {{ HOST }}" --out "$KEYTMP" 2>/dev/null \
        && [ -s "$KEYTMP" ]; then
        KEYFILE="$KEYTMP"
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
    if ! printf '%s\n' "$IDENTITY" | grep -q '^AGE-SECRET-KEY-PQ-'; then
        echo "WARNING: $(basename "$KEYFILE") is a legacy X25519 identity — the secrets files are" >&2
        echo "         PQ-only, so this key will NOT decrypt them. Install the PQ key instead." >&2
    fi
    ssh "{{ TARGET }}" 'mkdir -p /var/lib/sops-nix && chmod 700 /var/lib/sops-nix'
    if printf '%s\n' "$IDENTITY" | ssh "{{ TARGET }}" 'grep -qF -f - /var/lib/sops-nix/key.txt 2>/dev/null'; then
        echo "Identity already installed on {{ TARGET }}"
    else
        { printf '\n'; printf '%s\n' "$IDENTITY"; } | ssh "{{ TARGET }}" 'cat >> /var/lib/sops-nix/key.txt && chmod 600 /var/lib/sops-nix/key.txt'
        echo "Appended identity to /var/lib/sops-nix/key.txt on {{ TARGET }}"
    fi

# Stage a host's post-quantum SOPS age key into nixos-files/ for a fresh
# provision (nixos-init / SD image). Refuses a legacy X25519 key: the secrets
# files are PQ-only, so a legacy identity cannot decrypt them.
# Example: just stage-sops-key coruscant
[group('secrets')]
stage-sops-key HOST:
    #!/usr/bin/env bash
    set -euo pipefail
    SRC="$HOME/.config/sops/age/pq/{{ HOST }}.txt"
    if [ ! -f "$SRC" ]; then
        echo "ERROR: no PQ key for {{ HOST }} at $SRC" >&2
        exit 1
    fi
    if ! grep -q '^AGE-SECRET-KEY-PQ-' "$SRC"; then
        echo "ERROR: $SRC is not a post-quantum age identity" >&2
        exit 1
    fi
    umask 077
    mkdir -p nixos-files/var/lib/sops-nix nixos-files/var/lib/sops
    install -m 600 "$SRC" nixos-files/var/lib/sops-nix/key.txt
    install -m 600 "$SRC" nixos-files/var/lib/sops/age-key.txt
    echo "Staged the PQ identity for {{ HOST }} into nixos-files/ (public key: $(grep -m1 '^# public key:' "$SRC" | cut -c15-45)...)"
